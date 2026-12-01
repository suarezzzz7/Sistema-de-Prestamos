package com.familia.prestamos.dashboard;

import com.familia.prestamos.common.NoEncontradoException;
import com.familia.prestamos.seguridad.Sesion;
import org.springframework.jdbc.core.DataClassRowMapper;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.YearMonth;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

@RestController
public class DashboardController {

    /** Fila de v_dashboard_usuario. */
    public record DashboardUsuario(long idUsuario, String codigo, String nombre, long prestamosActivosTitular,
                                   long prestamosActivosSocio, BigDecimal capitalPropioEnCalle,
                                   BigDecimal capitalEnPrestamosDeOtros, BigDecimal interesCobradoAClientes,
                                   BigDecimal interesQuePagaASocios, BigDecimal interesGanadoComoSocio,
                                   BigDecimal porCobrarAFamilia, BigDecimal porPagarAFamilia,
                                   BigDecimal gananciaNeta, long prestamosAtrasados) {}

    /** Fila de v_dashboard_global. */
    public record DashboardGlobal(long prestamosActivos, long prestamosTerminados, long prestamosIncobrables,
                                  BigDecimal capitalEnCalle, BigDecimal interesPorCobrar, BigDecimal moraPorCobrar,
                                  BigDecimal capitalPerdido, BigDecimal interesCobradoTotal, long prestamosAtrasados) {}

    public record PanelAdministrador(DashboardGlobal global, List<DashboardUsuario> familiares) {}

    public record Auditoria(long idLog, String usuario, String accion, String entidad, Long idEntidad,
                            String detalleJson, String ipOrigen, LocalDateTime fechaHora) {}

    /** Lo cobrado a clientes en un mes (pagos vigentes): interés y mora por un lado, capital devuelto por otro. */
    public record CobroMensual(String mes, BigDecimal interes, BigDecimal capital) {}

    private static final DataClassRowMapper<DashboardUsuario> USUARIO = new DataClassRowMapper<>(DashboardUsuario.class);

    private final JdbcTemplate jdbc;
    private final Sesion sesion;

    public DashboardController(JdbcTemplate jdbc, Sesion sesion) {
        this.jdbc = jdbc;
        this.sesion = sesion;
    }

    /** Mi resumen: lo que tengo prestado, lo que gané y lo que me deben / debo a la familia. */
    @GetMapping("/api/dashboard")
    public DashboardUsuario mio() {
        long id = sesion.actual().id();
        return jdbc.query("SELECT * FROM v_dashboard_usuario WHERE id_usuario = ?", USUARIO, id).stream().findFirst()
                .orElseThrow(() -> new NoEncontradoException("Usuario no encontrado."));
    }

    /**
     * Cobros de los últimos meses, para el gráfico. El familiar ve sus préstamos como titular; el administrador
     * ve toda la familia o, con idTitular, la de una persona. Los meses sin cobros salen en cero.
     */
    @GetMapping("/api/dashboard/cobros-por-mes")
    public List<CobroMensual> cobrosPorMes(@RequestParam(defaultValue = "6") int meses,
                                           @RequestParam(required = false) Long idTitular,
                                           @RequestParam(defaultValue = "false") boolean familia) {
        var yo = sesion.actual();
        int n = Math.max(1, Math.min(meses, 24));
        YearMonth hasta = YearMonth.now(java.time.ZoneId.of("America/Lima"));
        YearMonth desde = hasta.minusMonths(n - 1L);
        Long titular = yo.esAdmin() ? (familia ? idTitular : (idTitular != null ? idTitular : yo.id())) : yo.id();
        List<Object> args = new ArrayList<>(List.of(java.sql.Date.valueOf(desde.atDay(1)), java.sql.Date.valueOf(hasta.atEndOfMonth())));
        String filtro = "";
        if (titular != null) {
            filtro = " AND p.id_titular = ?";
            args.add(titular);
        }
        Map<String, CobroMensual> porMes = new LinkedHashMap<>();
        for (YearMonth m = desde; !m.isAfter(hasta); m = m.plusMonths(1)) {
            porMes.put(m.toString(), new CobroMensual(m.toString(), BigDecimal.ZERO, BigDecimal.ZERO));
        }
        jdbc.query("""
                SELECT DATE_FORMAT(h.fecha_pago, '%Y-%m') AS mes, SUM(h.aplicado_interes), SUM(h.aplicado_capital)
                  FROM v_historial_pagos h JOIN prestamo p ON p.id_prestamo = h.id_prestamo
                 WHERE h.estado = 'VIGENTE' AND h.fecha_pago BETWEEN ? AND ?""" + filtro + " GROUP BY mes",
                rs -> {
                    String m = rs.getString(1);
                    porMes.put(m, new CobroMensual(m, cero(rs.getBigDecimal(2)), cero(rs.getBigDecimal(3))));
                }, args.toArray());
        return new ArrayList<>(porMes.values());
    }

    @GetMapping("/api/admin/dashboard")
    public PanelAdministrador global() {
        DashboardGlobal g = jdbc.query("SELECT * FROM v_dashboard_global", rs -> {
            rs.next();
            return new DashboardGlobal(rs.getLong("prestamos_activos"), rs.getLong("prestamos_terminados"),
                    rs.getLong("prestamos_incobrables"), cero(rs.getBigDecimal("capital_en_calle")),
                    cero(rs.getBigDecimal("interes_por_cobrar")), cero(rs.getBigDecimal("mora_por_cobrar")),
                    cero(rs.getBigDecimal("capital_perdido")), cero(rs.getBigDecimal("interes_cobrado_total")),
                    rs.getLong("prestamos_atrasados"));
        });
        return new PanelAdministrador(g, jdbc.query("SELECT * FROM v_dashboard_usuario ORDER BY id_usuario", USUARIO));
    }

    @GetMapping("/api/admin/auditoria")
    public List<Auditoria> auditoria(@RequestParam(defaultValue = "100") int limite,
                                     @RequestParam(required = false) String entidad,
                                     @RequestParam(required = false) Long idEntidad) {
        int n = Math.max(1, Math.min(limite, 1000));
        StringBuilder sql = new StringBuilder("""
                SELECT l.id_log, u.codigo AS usuario, l.accion, l.entidad, l.id_entidad, l.detalle_json, l.ip_origen, l.fecha_hora
                  FROM log_auditoria l LEFT JOIN usuario u ON u.id_usuario = l.id_usuario WHERE 1 = 1""");
        java.util.List<Object> args = new java.util.ArrayList<>();
        if (entidad != null && !entidad.isBlank()) { sql.append(" AND l.entidad = ?"); args.add(entidad); }
        if (idEntidad != null) { sql.append(" AND l.id_entidad = ?"); args.add(idEntidad); }
        sql.append(" ORDER BY l.id_log DESC LIMIT ").append(n);
        return jdbc.query(sql.toString(), new DataClassRowMapper<>(Auditoria.class), args.toArray());
    }

    /** Parámetros del sistema (DIAS_MES, TASA_CLIENTE_DEFAULT, ...), de solo lectura. */
    @GetMapping("/api/parametros")
    public List<Map<String, Object>> parametros() {
        return jdbc.queryForList("SELECT clave, valor, descripcion FROM parametro_sistema ORDER BY clave");
    }

    private static BigDecimal cero(BigDecimal v) {
        return v == null ? BigDecimal.ZERO : v;
    }
}
