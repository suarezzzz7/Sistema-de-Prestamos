package com.familia.prestamos.reporte;

import com.familia.prestamos.common.ProhibidoException;
import com.familia.prestamos.common.ReglaNegocioException;
import com.familia.prestamos.common.Reloj;
import com.familia.prestamos.seguridad.Sesion;
import com.familia.prestamos.seguridad.UsuarioActual;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.math.BigDecimal;
import java.sql.Date;
import java.time.YearMonth;
import java.time.format.DateTimeParseException;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * Reporte mensual: interés ganado y capital devuelto en un mes (por fecha de pago).
 * El pago con que se cierra un préstamo al refinanciarlo no es dinero cobrado: se informa aparte.
 * Cada familiar ve su cartera (préstamos a su nombre y su parte como socio); el administrador puede ver
 * la de toda la familia o la de una persona.
 */
@RestController
public class ReporteMensualController {

    public record FilaPrestamo(long idPrestamo, String cliente, String titularCodigo, int pagos,
                               BigDecimal interes, BigDecimal capital) {}

    public record Tendencia(String mes, BigDecimal interes, BigDecimal capital) {}

    public record ReporteMensual(String mes, String paraQuien,
                                 BigDecimal interesCobrado, BigDecimal moraCobrada, BigDecimal capitalDevuelto,
                                 BigDecimal excedente, int pagos,
                                 /** Interés GENERADO en el mes para los socios / como socio (se debe aunque no se haya pagado). */
                                 BigDecimal interesParaSocios, BigDecimal interesComoSocio,
                                 /** Ganancia con el interés generado para socios: cobrado − generado para socios + generado como socio. */
                                 BigDecimal ganancia,
                                 BigDecimal capitalPrestado, int prestamosNuevos,
                                 int refinanciamientos, BigDecimal interesCapitalizado,
                                 List<FilaPrestamo> porPrestamo, List<Tendencia> ultimosMeses,
                                 /** v2.4: interés que el titular PAGÓ a sus socios en el mes / que recibió como socio (por fecha de pago). */
                                 BigDecimal interesPagadoASocios, BigDecimal interesRecibidoComoSocio,
                                 /** v2.4: ganancia en caja = interés cobrado − pagado a socios + recibido como socio (dinero que entró y salió). */
                                 BigDecimal gananciaEnCaja,
                                 /** v2.4: lo que se devolvió a clientes por haber pagado de más. */
                                 BigDecimal excedenteDevuelto) {}

    /** Pagos vigentes que son dinero recibido (sin el cierre por refinanciamiento). */
    private static final String PAGOS_REALES = """
              FROM pago pg
              JOIN prestamo p ON p.id_prestamo = pg.id_prestamo
              JOIN pago_aplicacion a ON a.id_pago = pg.id_pago
              LEFT JOIN cargo_interes ci ON ci.id_cargo = a.id_cargo
             WHERE pg.estado = 'VIGENTE' AND pg.fecha_pago BETWEEN ? AND ?
               AND NOT EXISTS (SELECT 1 FROM refinanciamiento r WHERE r.id_pago_cierre = pg.id_pago)""";

    private final JdbcTemplate jdbc;
    private final Sesion sesion;
    private final Reloj reloj;

    public ReporteMensualController(JdbcTemplate jdbc, Sesion sesion, Reloj reloj) {
        this.jdbc = jdbc;
        this.sesion = sesion;
        this.reloj = reloj;
    }

    @GetMapping("/api/reportes/mensual")
    public ReporteMensual mensual(@RequestParam(required = false) String mes,
                                  @RequestParam(required = false) Long idTitular) {
        UsuarioActual yo = sesion.actual();
        Long t = titular(yo, idTitular);
        YearMonth ym = mes(mes);
        Object[] rango = {Date.valueOf(ym.atDay(1)), Date.valueOf(ym.atEndOfMonth())};
        String filtroT = t == null ? "" : " AND p.id_titular = ?";

        Map<String, Object> caja = jdbc.queryForMap("""
                SELECT COALESCE(SUM(CASE WHEN a.concepto = 'INTERES' THEN a.monto END), 0) AS interes,
                       COALESCE(SUM(CASE WHEN a.concepto = 'INTERES' AND ci.tipo = 'MORA' THEN a.monto END), 0) AS mora,
                       COALESCE(SUM(CASE WHEN a.concepto = 'CAPITAL' THEN a.monto END), 0) AS capital,
                       COALESCE(SUM(CASE WHEN a.concepto = 'EXCEDENTE' THEN a.monto END), 0) AS excedente,
                       COUNT(DISTINCT pg.id_pago) AS pagos""" + PAGOS_REALES + filtroT, args(rango, t));

        List<FilaPrestamo> porPrestamo = jdbc.query("""
                SELECT p.id_prestamo,
                       COALESCE(c.apodo, CONCAT(c.nombres, ' ', COALESCE(c.apellidos, ''))) AS cliente,
                       u.codigo AS titular_codigo, COUNT(DISTINCT pg.id_pago) AS pagos,
                       COALESCE(SUM(CASE WHEN a.concepto = 'INTERES' THEN a.monto END), 0) AS interes,
                       COALESCE(SUM(CASE WHEN a.concepto = 'CAPITAL' THEN a.monto END), 0) AS capital""" + PAGOS_REALES.replace(
                        "JOIN pago_aplicacion a", "JOIN cliente c ON c.id_cliente = p.id_cliente\n  JOIN usuario u ON u.id_usuario = p.id_titular\n  JOIN pago_aplicacion a")
                        + filtroT + " GROUP BY p.id_prestamo, cliente, u.codigo ORDER BY interes DESC, capital DESC",
                (rs, i) -> new FilaPrestamo(rs.getLong(1), rs.getString(2), rs.getString(3), rs.getInt(4),
                        rs.getBigDecimal(5), rs.getBigDecimal(6)), args(rango, t));

        BigDecimal paraSocios = jdbc.queryForObject("""
                SELECT COALESCE(SUM(o.monto), 0) FROM obligacion_socio o
                  JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo JOIN prestamo p ON p.id_prestamo = f.id_prestamo
                 WHERE o.origen = 'INTERES_MENSUAL' AND o.estado <> 'ANULADA' AND o.fecha_generacion BETWEEN ? AND ?"""
                + filtroT, BigDecimal.class, args(rango, t));
        BigDecimal comoSocio = t == null ? BigDecimal.ZERO : jdbc.queryForObject("""
                SELECT COALESCE(SUM(o.monto), 0) FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
                 WHERE o.origen = 'INTERES_MENSUAL' AND o.estado <> 'ANULADA' AND o.fecha_generacion BETWEEN ? AND ?
                   AND f.id_socio = ?""", BigDecimal.class, rango[0], rango[1], t);

        Map<String, Object> nuevos = jdbc.queryForMap("""
                SELECT COUNT(*) AS cantidad, COALESCE(SUM(p.capital_total), 0) AS capital
                  FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
                 WHERE e.codigo <> 'ANULADO' AND p.fecha_desembolso BETWEEN ? AND ?
                   AND NOT EXISTS (SELECT 1 FROM refinanciamiento r WHERE r.id_prestamo_nuevo = p.id_prestamo)""" + filtroT,
                args(rango, t));
        Map<String, Object> refi = jdbc.queryForMap("""
                SELECT COUNT(*) AS cantidad, COALESCE(SUM(r.interes_capitalizado), 0) AS interes,
                       COALESCE(SUM(r.monto_adicional), 0) AS adicional
                  FROM refinanciamiento r JOIN prestamo p ON p.id_prestamo = r.id_prestamo_original
                 WHERE r.fecha BETWEEN ? AND ?""" + filtroT, args(rango, t));

        // v2.4: lo que de verdad pasó de mano en el mes (deudas de interés marcadas como pagadas en el mes).
        // v2.5: sin el interés que pasó a capital del socio al refinanciar (no hubo dinero de por medio).
        BigDecimal pagadoASocios = jdbc.queryForObject("""
                SELECT COALESCE(SUM(o.monto), 0) FROM obligacion_socio o
                  JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo JOIN prestamo p ON p.id_prestamo = f.id_prestamo
                 WHERE o.origen = 'INTERES_MENSUAL' AND o.estado = 'LIQUIDADA' AND o.fecha_liquidacion BETWEEN ? AND ?
                   AND o.id_refinanciamiento_capitaliza IS NULL"""
                + filtroT, BigDecimal.class, args(rango, t));
        BigDecimal recibidoComoSocio = t == null ? BigDecimal.ZERO : jdbc.queryForObject("""
                SELECT COALESCE(SUM(o.monto), 0) FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
                 WHERE o.origen = 'INTERES_MENSUAL' AND o.estado = 'LIQUIDADA' AND o.fecha_liquidacion BETWEEN ? AND ?
                   AND o.id_refinanciamiento_capitaliza IS NULL
                   AND f.id_socio = ?""", BigDecimal.class, rango[0], rango[1], t);
        BigDecimal excedenteDevuelto = jdbc.queryForObject("""
                SELECT COALESCE(SUM(d.monto), 0) FROM devolucion_excedente d JOIN prestamo p ON p.id_prestamo = d.id_prestamo
                 WHERE d.fecha BETWEEN ? AND ?""" + filtroT, BigDecimal.class, args(rango, t));

        BigDecimal interes = (BigDecimal) caja.get("interes");
        // Toda la familia: el interés de los socios queda dentro de la familia, la ganancia es lo cobrado.
        BigDecimal ganancia = t == null ? interes : interes.subtract(paraSocios).add(comoSocio);
        BigDecimal gananciaEnCaja = t == null ? interes : interes.subtract(pagadoASocios).add(recibidoComoSocio);

        List<Tendencia> tendencia = new ArrayList<>();
        for (int k = 5; k >= 0; k--) {
            YearMonth m = ym.minusMonths(k);
            Object[] r = {Date.valueOf(m.atDay(1)), Date.valueOf(m.atEndOfMonth())};
            Map<String, Object> x = jdbc.queryForMap("""
                    SELECT COALESCE(SUM(CASE WHEN a.concepto = 'INTERES' THEN a.monto END), 0) AS interes,
                           COALESCE(SUM(CASE WHEN a.concepto = 'CAPITAL' THEN a.monto END), 0) AS capital""" + PAGOS_REALES + filtroT,
                    args(r, t));
            tendencia.add(new Tendencia(m.toString(), (BigDecimal) x.get("interes"), (BigDecimal) x.get("capital")));
        }

        String paraQuien = t == null ? "Toda la familia" : jdbc.queryForObject(
                "SELECT CONCAT(nombres, ' ', apellidos) FROM usuario WHERE id_usuario = ?", String.class, t);
        return new ReporteMensual(ym.toString(), paraQuien, interes, (BigDecimal) caja.get("mora"),
                (BigDecimal) caja.get("capital"), (BigDecimal) caja.get("excedente"), ((Number) caja.get("pagos")).intValue(),
                paraSocios, comoSocio, ganancia,
                ((BigDecimal) nuevos.get("capital")).add((BigDecimal) refi.get("adicional")),
                ((Number) nuevos.get("cantidad")).intValue(),
                ((Number) refi.get("cantidad")).intValue(), (BigDecimal) refi.get("interes"),
                porPrestamo, tendencia, pagadoASocios, recibidoComoSocio, gananciaEnCaja, excedenteDevuelto);
    }

    private static Object[] args(Object[] rango, Long t) {
        return t == null ? rango : new Object[]{rango[0], rango[1], t};
    }

    private static Long titular(UsuarioActual yo, Long idTitular) {
        if (yo.esAdmin()) return idTitular;   // null = toda la familia
        if (idTitular != null && idTitular != yo.id()) {
            throw new ProhibidoException("Solo puede ver el reporte de su propia cartera.");
        }
        return yo.id();
    }

    private YearMonth mes(String mes) {
        if (mes == null || mes.isBlank()) return YearMonth.from(reloj.hoy());
        try {
            return YearMonth.parse(mes.trim());
        } catch (DateTimeParseException e) {
            throw new ReglaNegocioException("El mes debe tener el formato AAAA-MM.");
        }
    }
}
