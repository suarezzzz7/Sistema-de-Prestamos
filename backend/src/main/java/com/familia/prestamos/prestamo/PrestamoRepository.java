package com.familia.prestamos.prestamo;

import com.familia.prestamos.prestamo.PrestamoDtos.*;
import com.familia.prestamos.seguridad.UsuarioActual;
import org.springframework.jdbc.core.DataClassRowMapper;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

import java.math.BigDecimal;
import java.sql.Date;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;

/**
 * Lecturas de préstamos desde las vistas de la base. Los saldos NO se calculan aquí:
 * vienen de v_prestamo_resumen, v_fondeo_saldo, etc., que son la única fuente de verdad.
 *
 * Visibilidad (v_participante_prestamo): cada familiar ve los préstamos donde es titular o socio;
 * el administrador ve todos.
 */
@Repository
public class PrestamoRepository {

    private static final String RESUMEN = """
            SELECT r.*, p.fecha_primer_cobro, p.dia_cobro, p.observaciones,
                   CASE WHEN p.id_titular = ? THEN 'TITULAR'
                        WHEN EXISTS (SELECT 1 FROM fondeo_socio f WHERE f.id_prestamo = p.id_prestamo AND f.id_socio = ?) THEN 'SOCIO'
                        ELSE 'ADMINISTRADOR' END AS mi_rol,
                   (p.id_titular = ? OR ?) AS puedo_operar
              FROM v_prestamo_resumen r
              JOIN prestamo p ON p.id_prestamo = r.id_prestamo
             WHERE 1 = 1""";

    private static final String VISIBLE = " " + """
             AND (? OR p.id_titular = ?
                  OR EXISTS (SELECT 1 FROM fondeo_socio f WHERE f.id_prestamo = p.id_prestamo AND f.id_socio = ?))""";

    private static final DataClassRowMapper<PrestamoResumen> RESUMEN_MAPPER = new DataClassRowMapper<>(PrestamoResumen.class);
    private static final DataClassRowMapper<Fondeo> FONDEO_MAPPER = new DataClassRowMapper<>(Fondeo.class);
    private static final DataClassRowMapper<Cargo> CARGO_MAPPER = new DataClassRowMapper<>(Cargo.class);
    private static final DataClassRowMapper<PagoHistorial> PAGO_MAPPER = new DataClassRowMapper<>(PagoHistorial.class);
    private static final DataClassRowMapper<Obligacion> OBLIGACION_MAPPER = new DataClassRowMapper<>(Obligacion.class);
    private static final DataClassRowMapper<HistorialEstado> HISTORIAL_MAPPER = new DataClassRowMapper<>(HistorialEstado.class);
    private static final DataClassRowMapper<AgendaItem> AGENDA_MAPPER = new DataClassRowMapper<>(AgendaItem.class);

    private final JdbcTemplate jdbc;

    public PrestamoRepository(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public record Filtro(String estado, String rol, Long idCliente, Long idTitular, String q) {}

    public List<PrestamoResumen> listar(UsuarioActual yo, Filtro f) {
        return listar(yo, f, false);
    }

    /** Con familiaCompleta (solo reportes del administrador) incluye los préstamos de toda la familia. */
    public List<PrestamoResumen> listar(UsuarioActual yo, Filtro f, boolean familiaCompleta) {
        StringBuilder sql = new StringBuilder(RESUMEN).append(VISIBLE);
        List<Object> args = new ArrayList<>(baseArgs(yo));
        // Confidencialidad: en las listas cada uno (también el administrador) ve solo donde es titular o socio.
        args.addAll(List.of(familiaCompleta && yo.esAdmin(), yo.id(), yo.id()));
        if (f.estado() != null && !f.estado().isBlank()) {
            sql.append(" AND r.estado = ?");
            args.add(f.estado().trim().toUpperCase());
        }
        if ("TITULAR".equalsIgnoreCase(f.rol())) {
            sql.append(" AND p.id_titular = ?");
            args.add(yo.id());
        } else if ("SOCIO".equalsIgnoreCase(f.rol())) {
            sql.append(" AND EXISTS (SELECT 1 FROM fondeo_socio f WHERE f.id_prestamo = p.id_prestamo AND f.id_socio = ?)");
            args.add(yo.id());
        }
        if (f.idCliente() != null) {
            sql.append(" AND p.id_cliente = ?");
            args.add(f.idCliente());
        }
        if (f.idTitular() != null) {
            sql.append(" AND p.id_titular = ?");
            args.add(f.idTitular());
        }
        if (f.q() != null && !f.q().isBlank()) {
            sql.append(" AND r.cliente LIKE ?");
            args.add("%" + f.q().trim() + "%");
        }
        sql.append(" ORDER BY FIELD(r.estado, 'ACTIVO', 'INCOBRABLE', 'TERMINADO', 'ANULADO'), r.fecha_proximo_cobro, r.id_prestamo DESC");
        return jdbc.query(sql.toString(), RESUMEN_MAPPER, args.toArray());
    }

    /** Vacío si no existe o si el usuario no participa (para no revelar préstamos ajenos). */
    public Optional<PrestamoResumen> resumenVisible(long idPrestamo, UsuarioActual yo) {
        List<Object> args = new ArrayList<>(baseArgs(yo));
        args.add(idPrestamo);
        args.addAll(List.of(yo.esAdmin(), yo.id(), yo.id()));
        return jdbc.query(RESUMEN + " AND r.id_prestamo = ?" + VISIBLE, RESUMEN_MAPPER, args.toArray())
                .stream().findFirst();
    }

    public List<Fondeo> socios(long idPrestamo) {
        return jdbc.query("SELECT * FROM v_fondeo_saldo WHERE id_prestamo = ? ORDER BY id_fondeo", FONDEO_MAPPER, idPrestamo);
    }

    public List<Periodo> periodos(long idPrestamo) {
        Map<Long, List<Cargo>> cargos = new LinkedHashMap<>();
        jdbc.query("""
                SELECT c.id_cargo, c.id_periodo, c.tipo, c.capital_base, c.tasa_mensual, c.fecha_desde, c.fecha_hasta,
                       c.dias, c.monto, fn_saldo_cargo(c.id_cargo) AS saldo, c.id_pago_origen, c.estado, c.motivo_anulacion
                  FROM cargo_interes c JOIN periodo_cobro pc ON pc.id_periodo = c.id_periodo
                 WHERE pc.id_prestamo = ?
                 ORDER BY pc.numero, FIELD(c.tipo, 'MENSUAL', 'CAMBIO_FECHA', 'MORA'), c.id_cargo""",
                CARGO_MAPPER, idPrestamo).forEach(c -> cargos.computeIfAbsent(c.idPeriodo(), k -> new ArrayList<>()).add(c));
        return jdbc.query("""
                SELECT id_periodo, numero, fecha_inicio, fecha_vencimiento FROM periodo_cobro
                 WHERE id_prestamo = ? ORDER BY numero""",
                (rs, i) -> new Periodo(rs.getLong(1), rs.getInt(2), rs.getObject(3, LocalDate.class),
                        rs.getObject(4, LocalDate.class), cargos.getOrDefault(rs.getLong(1), List.of())),
                idPrestamo);
    }

    public List<PagoHistorial> pagos(long idPrestamo) {
        return jdbc.query("SELECT * FROM v_historial_pagos WHERE id_prestamo = ? ORDER BY fecha_pago, id_pago",
                PAGO_MAPPER, idPrestamo);
    }

    public Optional<PagoHistorial> pago(long idPago) {
        return jdbc.query("SELECT * FROM v_historial_pagos WHERE id_pago = ?", PAGO_MAPPER, idPago).stream().findFirst();
    }

    public Optional<Long> prestamoDePago(long idPago) {
        return jdbc.queryForList("SELECT id_prestamo FROM pago WHERE id_pago = ?", Long.class, idPago).stream().findFirst();
    }

    public List<Obligacion> obligaciones(long idPrestamo) {
        return jdbc.query("SELECT * FROM v_obligacion_detalle WHERE id_prestamo = ? ORDER BY fecha_generacion, id_obligacion",
                OBLIGACION_MAPPER, idPrestamo);
    }

    public List<HistorialEstado> historial(long idPrestamo) {
        return jdbc.query("""
                SELECT h.id_historial, ea.codigo AS estado_anterior, en.codigo AS estado_nuevo, h.motivo,
                       u.codigo AS usuario, h.fecha_cambio
                  FROM historial_estado_prestamo h
                  LEFT JOIN estado_prestamo ea ON ea.id_estado = h.id_estado_anterior
                  JOIN estado_prestamo en ON en.id_estado = h.id_estado_nuevo
                  JOIN usuario u ON u.id_usuario = h.id_usuario
                 WHERE h.id_prestamo = ? ORDER BY h.id_historial""", HISTORIAL_MAPPER, idPrestamo);
    }

    private static final String REFI = """
            SELECT r.id_refinanciamiento, r.id_prestamo_original, r.id_prestamo_nuevo, r.id_pago_cierre, r.fecha,
                   r.capital_anterior, r.interes_capitalizado, r.monto_adicional, r.interes_socios_capitalizado,
                   r.tasa_anterior, r.tasa_nueva,
                   r.motivo, u.codigo AS usuario, r.fecha_registro
              FROM refinanciamiento r JOIN usuario u ON u.id_usuario = r.id_usuario""";
    private static final DataClassRowMapper<Refinanciamiento> REFI_MAPPER = new DataClassRowMapper<>(Refinanciamiento.class);

    /** El refinanciamiento que cerró este préstamo (si lo hubo). */
    public Optional<Refinanciamiento> refinanciadoA(long idPrestamo) {
        return jdbc.query(REFI + " WHERE r.id_prestamo_original = ?", REFI_MAPPER, idPrestamo).stream().findFirst();
    }

    /** El refinanciamiento del que nació este préstamo (si lo hubo). */
    public Optional<Refinanciamiento> vieneDe(long idPrestamo) {
        return jdbc.query(REFI + " WHERE r.id_prestamo_nuevo = ?", REFI_MAPPER, idPrestamo).stream().findFirst();
    }

    /** v2.5: interés de socios capitalizado en ese refinanciamiento, por socio. */
    public List<InteresSocioCapitalizado> interesSociosCapitalizado(long idRefinanciamiento) {
        return jdbc.query("""
                SELECT u.codigo AS socio_codigo, CONCAT(u.nombres, ' ', u.apellidos) AS socio_nombre, SUM(o.monto) AS monto
                  FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
                  JOIN usuario u ON u.id_usuario = f.id_socio
                 WHERE o.id_refinanciamiento_capitaliza = ?
                 GROUP BY u.codigo, u.nombres, u.apellidos ORDER BY u.codigo""",
                new DataClassRowMapper<>(InteresSocioCapitalizado.class), idRefinanciamiento);
    }

    /** v2.5: interés que el titular aún debe a cada socio del préstamo (deudas INTERES_MENSUAL pendientes), por id_fondeo. */
    public Map<Long, BigDecimal> interesPendienteSocios(long idPrestamo) {
        Map<Long, BigDecimal> m = new LinkedHashMap<>();
        jdbc.query("""
                SELECT o.id_fondeo, SUM(o.monto) FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
                 WHERE f.id_prestamo = ? AND o.origen = 'INTERES_MENSUAL' AND o.estado = 'PENDIENTE'
                 GROUP BY o.id_fondeo""", rs -> { m.put(rs.getLong(1), rs.getBigDecimal(2)); }, idPrestamo);
        return m;
    }

    public boolean esPagoDeRefinanciamiento(long idPago) {
        Integer n = jdbc.queryForObject("SELECT COUNT(*) FROM refinanciamiento WHERE id_pago_cierre = ?", Integer.class, idPago);
        return n != null && n > 0;
    }

    /** v2.4: lo pagado de más (aplicaciones EXCEDENTE de pagos vigentes) y lo ya devuelto al cliente. */
    public Excedente excedente(long idPrestamo) {
        BigDecimal total = jdbc.queryForObject("""
                SELECT COALESCE(SUM(a.monto), 0) FROM pago pg JOIN pago_aplicacion a ON a.id_pago = pg.id_pago
                 WHERE pg.id_prestamo = ? AND pg.estado = 'VIGENTE' AND a.concepto = 'EXCEDENTE'""", BigDecimal.class, idPrestamo);
        List<DevolucionExcedente> devs = jdbc.query("""
                SELECT d.id_devolucion, d.monto, d.fecha, d.motivo, u.codigo AS usuario, d.fecha_registro
                  FROM devolucion_excedente d JOIN usuario u ON u.id_usuario = d.id_usuario
                 WHERE d.id_prestamo = ? ORDER BY d.fecha, d.id_devolucion""",
                new DataClassRowMapper<>(DevolucionExcedente.class), idPrestamo);
        BigDecimal devuelto = devs.stream().map(DevolucionExcedente::monto).reduce(BigDecimal.ZERO, BigDecimal::add);
        return new Excedente(total, devuelto, total.subtract(devuelto).max(BigDecimal.ZERO), devs);
    }

    /** Pago ya registrado con esa clave de idempotencia (v2.4). */
    public Optional<Long> pagoPorClave(String clave) {
        return jdbc.queryForList("SELECT id_pago FROM pago WHERE clave_idempotencia = ?", Long.class, clave).stream().findFirst();
    }

    public Cotizacion cotizar(long idPrestamo, LocalDate fecha) {
        return jdbc.queryForObject("""
                SELECT fn_capital_pendiente(?) AS capital, fn_interes_pendiente(?) AS interes, fn_mora_proyectada(?, ?) AS mora,
                       fn_descuento_por_dias(?, ?) AS descuento,
                       COALESCE(DATEDIFF(?, (SELECT fecha_inicio FROM periodo_cobro
                                              WHERE id_periodo = fn_periodo_en_curso(?, ?))), 0) AS dias""",
                (rs, i) -> {
                    BigDecimal cap = rs.getBigDecimal("capital");
                    BigDecimal intr = rs.getBigDecimal("interes");
                    BigDecimal mora = rs.getBigDecimal("mora");
                    BigDecimal desc = rs.getBigDecimal("descuento");
                    // Al cancelar todo antes de cumplir el mes, ese mes se cobra solo por los días transcurridos (v2.2).
                    return new Cotizacion(idPrestamo, fecha, cap, intr, mora, intr.add(mora),
                            cap.add(intr).add(mora).subtract(desc), desc, rs.getInt("dias"));
                }, idPrestamo, idPrestamo, idPrestamo, Date.valueOf(fecha), idPrestamo, Date.valueOf(fecha),
                Date.valueOf(fecha), idPrestamo, Date.valueOf(fecha));
    }

    /** Agenda de cobros (préstamos ACTIVOS). Un familiar ve los suyos como titular; el admin, todos o los de un titular. */
    public List<AgendaItem> agenda(UsuarioActual yo, Long idTitular, boolean soloMorosos) {
        StringBuilder sql = new StringBuilder("SELECT * FROM ")
                .append(soloMorosos ? "v_cartera_morosa" : "v_agenda_cobros").append(" WHERE 1 = 1");
        List<Object> args = new ArrayList<>();
        // Confidencialidad: cada uno ve sus cobros; el administrador solo ve los de otro si lo pide (idTitular).
        Long titular = yo.esAdmin() && idTitular != null ? idTitular : Long.valueOf(yo.id());
        if (titular != null) {
            sql.append(" AND id_titular = ?");
            args.add(titular);
        }
        sql.append(" ORDER BY dias_atraso DESC, fecha_proximo_cobro, id_prestamo");
        return jdbc.query(sql.toString(), AGENDA_MAPPER, args.toArray());
    }

    private static List<Object> baseArgs(UsuarioActual yo) {
        return List.of(yo.id(), yo.id(), yo.id(), yo.esAdmin());
    }
}
