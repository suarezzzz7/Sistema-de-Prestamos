package com.familia.prestamos.historial;

import com.familia.prestamos.prestamo.PrestamoDtos.Cambio;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.sql.Date;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.text.DecimalFormat;
import java.text.DecimalFormatSymbols;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * Historial de cambios: lee log_auditoria (la bitácora inmutable que ya escriben el backend y los
 * procedimientos) y lo explica en palabras: quién registró, anuló o cambió cada pago y préstamo.
 * Los inicios de sesión, los PDF generados y los procesos internos no se muestran.
 */
@Repository
public class HistorialCambios {

    /** Acciones que no son "cambios" (ruido para el historial). */
    private static final String EXCLUIDAS = "'LOGIN','LOGIN_FALLIDO','GENERAR_PDF','EXPORTAR_EXCEL','DEVENGO_ERROR','REFINANCIAR_SOCIOS'";

    private static final String BASE = """
            SELECT l.id_log, l.fecha_hora, l.accion, l.entidad, l.id_entidad, l.detalle_json, l.ip_origen,
                   u.codigo AS usuario_codigo, CONCAT(u.nombres, ' ', u.apellidos) AS usuario_nombre,
                   CASE WHEN l.entidad = 'prestamo' THEN l.id_entidad
                        WHEN l.entidad = 'pago' THEN pg.id_prestamo END AS id_prestamo,
                   COALESCE(c.apodo, CONCAT(c.nombres, ' ', COALESCE(c.apellidos, ''))) AS cliente,
                   pg.monto_recibido, pg.fecha_pago,
                   cl.nombres AS cliente_editado
              FROM log_auditoria l
              LEFT JOIN usuario u ON u.id_usuario = l.id_usuario
              LEFT JOIN pago pg ON l.entidad = 'pago' AND pg.id_pago = l.id_entidad
              LEFT JOIN prestamo p ON p.id_prestamo = CASE WHEN l.entidad = 'prestamo' THEN l.id_entidad
                                                           WHEN l.entidad = 'pago' THEN pg.id_prestamo END
              LEFT JOIN cliente c ON c.id_cliente = p.id_cliente
              LEFT JOIN cliente cl ON l.entidad = 'cliente' AND cl.id_cliente = l.id_entidad
             WHERE l.accion NOT IN (""" + EXCLUIDAS + ")";

    private static final JsonMapper JSON = JsonMapper.builder().build();
    private static final DateTimeFormatter DIA = DateTimeFormatter.ofPattern("dd/MM/yyyy");

    private final JdbcTemplate jdbc;

    public HistorialCambios(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    /** Filtros: tipo = PAGOS | PRESTAMOS | OTROS | null (todo); fechas inclusive; idUsuario = quién lo hizo. */
    public record Filtro(String tipo, LocalDate desde, LocalDate hasta, Long idUsuario, Long idPrestamo, int limite) {}

    public List<Cambio> buscar(Filtro f) {
        StringBuilder sql = new StringBuilder(BASE);
        List<Object> args = new ArrayList<>();
        if (f.tipo() != null) {
            switch (f.tipo().trim().toUpperCase()) {
                case "PAGOS" -> sql.append(" AND l.entidad = 'pago'");
                case "PRESTAMOS" -> sql.append(" AND l.entidad = 'prestamo'");
                case "OTROS" -> sql.append(" AND l.entidad NOT IN ('pago', 'prestamo')");
                default -> { }
            }
        }
        if (f.desde() != null) {
            sql.append(" AND l.fecha_hora >= ?");
            args.add(Date.valueOf(f.desde()));
        }
        if (f.hasta() != null) {
            sql.append(" AND l.fecha_hora < ?");
            args.add(Date.valueOf(f.hasta().plusDays(1)));
        }
        if (f.idUsuario() != null) {
            sql.append(" AND l.id_usuario = ?");
            args.add(f.idUsuario());
        }
        if (f.idPrestamo() != null) {
            sql.append(" AND ((l.entidad = 'prestamo' AND l.id_entidad = ?) OR (l.entidad = 'pago' AND pg.id_prestamo = ?))");
            args.add(f.idPrestamo());
            args.add(f.idPrestamo());
        }
        sql.append(" ORDER BY l.id_log DESC LIMIT ?");
        args.add(Math.max(1, Math.min(f.limite() <= 0 ? 200 : f.limite(), 1000)));
        return jdbc.query(sql.toString(), (rs, i) -> fila(rs), args.toArray());
    }

    public List<Cambio> dePrestamo(long idPrestamo) {
        return buscar(new Filtro(null, null, null, null, idPrestamo, 300));
    }

    private Cambio fila(ResultSet rs) throws SQLException {
        String accion = rs.getString("accion");
        String entidad = rs.getString("entidad");
        Long idEntidad = (Long) rs.getObject("id_entidad", Long.class);
        Long idPrestamo = (Long) rs.getObject("id_prestamo", Long.class);
        JsonNode d = leer(rs.getString("detalle_json"));
        BigDecimal montoPago = rs.getBigDecimal("monto_recibido");
        LocalDate fechaPago = rs.getObject("fecha_pago", LocalDate.class);
        String tipo = switch (entidad) {
            case "pago" -> "PAGO";
            case "prestamo" -> "PRESTAMO";
            default -> "OTRO";
        };
        String desc = describir(accion, idEntidad, d, montoPago, fechaPago, rs.getString("cliente_editado"));
        return new Cambio(rs.getLong("id_log"), rs.getObject("fecha_hora", LocalDateTime.class),
                rs.getString("usuario_codigo"), rs.getString("usuario_nombre"), accion, tipo, desc,
                idPrestamo, rs.getString("cliente"), rs.getString("ip_origen"));
    }

    static String describir(String accion, Long id, JsonNode d, BigDecimal montoPago, LocalDate fechaPago, String clienteEditado) {
        String pago = montoPago != null ? dinero(montoPago) + (fechaPago != null ? " del " + DIA.format(fechaPago) : "")
                : dinero(num(d, "monto"));
        return switch (accion) {
            case "REGISTRAR_PAGO" -> "Registró un pago de " + pago;
            case "ANULAR_PAGO" -> "Anuló el pago de " + pago + motivo(d);
            case "CREAR_PRESTAMO" -> "Registró el préstamo de " + dinero(num(d, "capital")) + " al " + tasa(num(d, "tasa"))
                    + (num(d, "socios") != null && num(d, "socios").signum() > 0 ? ", con " + num(d, "socios").intValue()
                    + (num(d, "socios").intValue() == 1 ? " socio" : " socios") : "");
            case "CORREGIR_PRESTAMO" -> "Corrigió el préstamo: este reemplaza al #" + texto(d, "reemplaza_a");
            case "CAMBIAR_FECHA_COBRO" -> "Reprogramó el cobro del " + diaTexto(d, "anterior") + " al " + diaTexto(d, "nueva") + motivo(d);
            case "DECLARAR_INCOBRABLE" -> "Declaró el préstamo incobrable" + motivo(d);
            case "ANULAR_PRESTAMO" -> "Anuló el préstamo" + motivo(d);
            case "EDITAR_NOTAS" -> texto(d, "despues") != null || texto(d, "antes") != null
                    ? "Cambió las notas: «" + recortar(nn(texto(d, "antes"))) + "» → «" + recortar(nn(texto(d, "despues"))) + "»"
                    : "Editó las notas del préstamo";
            case "REFINANCIAR_PRESTAMO" -> texto(d, "id_prestamo_nuevo") != null
                    ? "Refinanció el préstamo: pasa al #" + texto(d, "id_prestamo_nuevo") + " por " + dinero(num(d, "capital_nuevo"))
                      + " al " + tasa(num(d, "tasa_nueva")) + motivo(d)
                    : "Préstamo nuevo por refinanciamiento del #" + texto(d, "id_prestamo_original") + motivo(d);
            case "DEVOLVER_EXCEDENTE" -> "Devolvió al cliente " + dinero(num(d, "monto")) + " que pagó de más" + motivo(d);
            case "CAPITALIZAR_INTERES_SOCIO" -> nn(texto(d, "socio")) + ": " + dinero(num(d, "monto"))
                    + " de interés pendiente pasó a su capital (refinanciamiento del #" + texto(d, "id_prestamo_original") + ")";
            case "CERRAR_SESIONES" -> "Cerró la sesión en todos sus dispositivos";
            case "CREAR_CLIENTE" -> "Registró al cliente " + nn(texto(d, "nombres"));
            case "EDITAR_CLIENTE" -> "Editó los datos del cliente " + nn(clienteEditado);
            case "LIQUIDAR_OBLIGACION" -> "Marcó como pagada una deuda entre familiares";
            case "LIQUIDAR_CUENTA" -> "Saldó la cuenta entre familiares"
                    + (num(d, "total") != null ? " por " + dinero(num(d, "total")) : "");
            case "CREAR_USUARIO" -> "Creó un usuario de la familia";
            case "EDITAR_USUARIO" -> "Editó un usuario de la familia";
            case "EDITAR_PERFIL" -> "Editó su perfil";
            case "CAMBIAR_PASSWORD" -> "Cambió su contraseña";
            case "RESTABLECER_PASSWORD" -> "Restableció la contraseña de un familiar";
            case "USUARIO_BLOQUEADO" -> "Usuario bloqueado por intentos fallidos";
            case "CAMBIAR_PARAMETRO" -> "Cambió el ajuste " + nn(texto(d, "clave")) + " de «" + nn(texto(d, "anterior"))
                    + "» a «" + nn(texto(d, "nuevo")) + "»";
            case "BORRAR_DATOS_PRUEBA" -> "Se borraron los préstamos de prueba " + nn(texto(d, "prestamos"));
            default -> accion.replace('_', ' ').toLowerCase(Locale.ROOT);
        };
    }

    // ------------------------------------------------------------------ ayudas

    private static JsonNode leer(String json) {
        if (json == null || json.isBlank()) return null;
        try {
            return JSON.readTree(json);
        } catch (RuntimeException e) {
            return null;
        }
    }

    private static String texto(JsonNode d, String k) {
        if (d == null) return null;
        JsonNode n = d.get(k);
        if (n == null || n.isNull()) return null;
        String s = n.isValueNode() ? n.asString() : n.toString();
        return s == null || s.isBlank() || "null".equals(s) ? null : s;
    }

    private static BigDecimal num(JsonNode d, String k) {
        String s = texto(d, k);
        if (s == null) return null;
        try {
            return new BigDecimal(s.trim());
        } catch (NumberFormatException e) {
            return null;
        }
    }

    private static String motivo(JsonNode d) {
        String m = texto(d, "motivo");
        return m == null ? "" : ": " + m;
    }

    private static String diaTexto(JsonNode d, String k) {
        String s = texto(d, k);
        if (s == null) return "?";
        try {
            return DIA.format(LocalDate.parse(s.length() > 10 ? s.substring(0, 10) : s));
        } catch (RuntimeException e) {
            return s;
        }
    }

    static String dinero(BigDecimal v) {
        if (v == null) return "S/ ?";
        DecimalFormat f = new DecimalFormat("#,##0.00", DecimalFormatSymbols.getInstance(Locale.US));
        return "S/ " + f.format(v.setScale(2, RoundingMode.HALF_UP));
    }

    private static String tasa(BigDecimal t) {
        if (t == null) return "?";
        BigDecimal p = t.multiply(BigDecimal.valueOf(100)).stripTrailingZeros();
        return p.toPlainString() + " %";
    }

    private static String nn(String s) {
        return s == null ? "" : s;
    }

    private static String recortar(String s) {
        return s.length() > 60 ? s.substring(0, 57) + "..." : s;
    }
}
