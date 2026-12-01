package com.familia.prestamos.devengo;

import com.familia.prestamos.common.Procedimientos;
import com.familia.prestamos.common.Reloj;
import com.familia.prestamos.config.AppProperties;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.context.event.ApplicationReadyEvent;
import org.springframework.context.event.EventListener;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;

import java.time.Duration;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;

/**
 * Devengo diario de intereses (RN-01, RS-02): abre los meses que empezaron, genera el interés del
 * cliente y la deuda del titular con cada socio.
 *
 * Sin duplicados: (1) un candado GET_LOCK impide dos ejecuciones a la vez; (2) el procedimiento solo
 * crea los meses que faltan, así que correrlo dos veces el mismo día no hace nada la segunda vez;
 * (3) la base tiene índices únicos por (préstamo, mes) y por interés MENSUAL vigente de cada mes.
 */
@Service
public class DevengoService {

    private static final Logger log = LoggerFactory.getLogger(DevengoService.class);

    private final Procedimientos sp;
    private final JdbcTemplate jdbc;
    private final Reloj reloj;
    private final AppProperties props;

    public DevengoService(Procedimientos sp, JdbcTemplate jdbc, Reloj reloj, AppProperties props) {
        this.sp = sp;
        this.jdbc = jdbc;
        this.reloj = reloj;
        this.props = props;
    }

    public record ResultadoDevengo(LocalDate fechaCorte, boolean ejecutado, long periodosNuevos, String mensaje) {}

    /** Última vez que el devengo automático falló por completo (null si no falló desde que arrancó el servidor). */
    private volatile LocalDateTime ultimoFallo;

    public LocalDateTime ultimoFallo() {
        return ultimoFallo;
    }

    /** Horas sin devengo a partir de las cuales se considera atrasado (corre cada día a las 00:05). */
    public static final long HORAS_ATRASO = 26;

    /**
     * ¿El devengo está atrasado? ultimaEjecucion es el parámetro DEVENGO_ULTIMA_EJECUCION ("AAAA-MM-DD HH:MM:SS").
     * Sin valor o ilegible cuenta como atrasado.
     */
    public static boolean atrasado(String ultimaEjecucion, ZoneId zona) {
        if (ultimaEjecucion == null || ultimaEjecucion.isBlank()) return true;
        try {
            LocalDateTime t = LocalDateTime.parse(ultimaEjecucion.trim().replace(' ', 'T'));
            return Duration.between(t, LocalDateTime.now(zona)).toHours() >= HORAS_ATRASO;
        } catch (RuntimeException e) {
            return true;
        }
    }

    @Scheduled(cron = "${app.devengo.cron}", zone = "${app.zona-horaria}")
    public void diario() {
        ejecutarSeguro("programado");
    }

    @EventListener(ApplicationReadyEvent.class)
    public void alIniciar() {
        if (props.devengo().alIniciar()) {
            ejecutarSeguro("al iniciar");
        }
    }

    public ResultadoDevengo ejecutar(LocalDate fechaCorte, long idUsuario) {
        long antes = contarPeriodos();
        boolean ok = sp.devengarIntereses(fechaCorte, idUsuario);
        long nuevos = contarPeriodos() - antes;
        String msg = ok ? (nuevos == 0 ? "Todo estaba al día: no había meses nuevos." : "Se generaron " + nuevos + " meses nuevos.")
                : "Otra ejecución del devengo estaba en curso; no se hizo nada.";
        return new ResultadoDevengo(fechaCorte, ok, nuevos, msg);
    }

    private void ejecutarSeguro(String origen) {
        try {
            Long admin = jdbc.queryForObject("""
                    SELECT MIN(u.id_usuario) FROM usuario u JOIN rol r ON r.id_rol = u.id_rol
                     WHERE r.codigo = 'ADMINISTRADOR' AND u.activo""", Long.class);
            if (admin == null) {
                log.warn("Devengo {}: no hay un administrador activo.", origen);
                return;
            }
            ResultadoDevengo r = ejecutar(reloj.hoy(), admin);
            log.info("Devengo {} ({}): {}", origen, r.fechaCorte(), r.mensaje());
        } catch (RuntimeException e) {
            ultimoFallo = LocalDateTime.now(props.zona());
            log.error("Falló el devengo {}", origen, e);
        }
    }

    private long contarPeriodos() {
        Long n = jdbc.queryForObject("SELECT COUNT(*) FROM periodo_cobro", Long.class);
        return n == null ? 0 : n;
    }
}
