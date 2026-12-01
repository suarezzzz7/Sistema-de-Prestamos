package com.familia.prestamos.reporte;

import com.familia.prestamos.cliente.ClienteService;
import com.familia.prestamos.common.Bitacora;
import com.familia.prestamos.common.ReglaNegocioException;
import com.familia.prestamos.common.Reloj;
import com.familia.prestamos.config.AppProperties;
import com.familia.prestamos.dashboard.DashboardController.DashboardUsuario;
import com.familia.prestamos.obligacion.ObligacionController.CuentaFamiliar;
import com.familia.prestamos.prestamo.PrestamoDtos.PrestamoDetalle;
import com.familia.prestamos.prestamo.PrestamoDtos.PrestamoResumen;
import com.familia.prestamos.prestamo.PrestamoRepository;
import com.familia.prestamos.prestamo.PrestamoService;
import com.familia.prestamos.seguridad.Sesion;
import com.familia.prestamos.seguridad.UsuarioActual;
import org.springframework.http.ContentDisposition;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.DataClassRowMapper;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.sql.Date;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.YearMonth;
import java.time.format.DateTimeParseException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Documentos y reportes:
 *  - Hoja resumen del préstamo (PDF para el cliente): GET /api/prestamos/{id}/documento.pdf
 *  - Reporte de cartera con los cobros de un mes (PDF): GET /api/reportes/cartera.pdf?mes=AAAA-MM
 *  - Exportación a Excel de préstamos, pagos y cuentas: GET /api/reportes/cartera.xlsx
 * Cada uno respeta lo que el usuario puede ver.
 */
@RestController
public class ReporteController {

    private static final MediaType XLSX =
            MediaType.parseMediaType("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet");

    private final JdbcTemplate jdbc;
    private final PrestamoService prestamos;
    private final PrestamoRepository repo;
    private final ClienteService clientes;
    private final Sesion sesion;
    private final Reloj reloj;
    private final AppProperties props;
    private final Bitacora bitacora;

    public ReporteController(JdbcTemplate jdbc, PrestamoService prestamos, PrestamoRepository repo,
                             ClienteService clientes, Sesion sesion, Reloj reloj, AppProperties props, Bitacora bitacora) {
        this.jdbc = jdbc;
        this.prestamos = prestamos;
        this.repo = repo;
        this.clientes = clientes;
        this.sesion = sesion;
        this.reloj = reloj;
        this.props = props;
        this.bitacora = bitacora;
    }

    // ------------------------------------------------------------------ hoja del préstamo

    @GetMapping("/api/prestamos/{id}/documento.pdf")
    public ResponseEntity<byte[]> hojaPrestamo(@PathVariable long id,
                                               @RequestParam(defaultValue = "false") boolean descargar) {
        UsuarioActual yo = sesion.actual();
        PrestamoDetalle d = prestamos.detalle(id, yo);
        PrestamoResumen p = d.resumen();
        var cliente = clientes.obtener(p.idCliente());
        Map<String, Object> t = jdbc.queryForMap(
                "SELECT CONCAT(nombres, ' ', apellidos) AS nombre, telefono FROM usuario WHERE id_usuario = ?", p.idTitular());
        String numero = HojaPrestamoPdf.numero(id);
        byte[] pdf = HojaPrestamoPdf.generar(encabezado("Hoja resumen de préstamo", numero), d, cliente,
                new HojaPrestamoPdf.Titular((String) t.get("nombre"), (String) t.get("telefono")), reloj.hoy(),
                jdbc.queryForObject("SELECT COALESCE(fn_param_decimal('TASA_MORA_FACTOR'), 1)", BigDecimal.class));
        bitacora.registrar(yo.id(), "GENERAR_PDF", "prestamo", id, Map.of("documento", "hoja_resumen"));
        String archivo = "Prestamo-" + numero + "-" + limpio(p.cliente()) + ".pdf";
        return archivo(pdf, MediaType.APPLICATION_PDF, archivo, descargar);
    }

    // ------------------------------------------------------------------ comprobante de pago

    @GetMapping("/api/pagos/{idPago}/comprobante.pdf")
    public ResponseEntity<byte[]> comprobante(@PathVariable long idPago,
                                              @RequestParam(defaultValue = "false") boolean descargar) {
        UsuarioActual yo = sesion.actual();
        var pg = repo.pago(idPago)
                .orElseThrow(() -> new com.familia.prestamos.common.NoEncontradoException("Pago no encontrado."));
        PrestamoDetalle d = prestamos.detalle(pg.idPrestamo(), yo);   // valida que el usuario vea ese préstamo
        PrestamoResumen p = d.resumen();
        var cliente = clientes.obtener(p.idCliente());
        String prestamista = jdbc.queryForObject(
                "SELECT CONCAT(nombres, ' ', apellidos) FROM usuario WHERE id_usuario = ?", String.class, p.idTitular());
        // Saldos acumulados hasta este pago (pagos vigentes con id menor o igual)
        Map<String, Object> s = jdbc.queryForMap("""
                SELECT COALESCE(SUM(aplicado_capital), 0) AS capital, COALESCE(SUM(aplicado_interes), 0) AS interes
                  FROM v_historial_pagos WHERE id_prestamo = ? AND estado = 'VIGENTE' AND id_pago <= ?""",
                pg.idPrestamo(), idPago);
        BigDecimal devuelto = (BigDecimal) s.get("capital");
        var despues = new ComprobantePagoPdf.Despues(p.capitalTotal().subtract(devuelto), devuelto, (BigDecimal) s.get("interes"));
        boolean esUltimo = d.pagos().stream().filter(x -> "VIGENTE".equals(x.estado()))
                .mapToLong(x -> x.idPago()).max().orElse(-1) == idPago;
        String numero = ComprobantePagoPdf.numero(idPago);
        byte[] pdf = ComprobantePagoPdf.generar(encabezado("Comprobante de pago", numero), pg, p, cliente,
                prestamista, despues, esUltimo);
        bitacora.registrar(yo.id(), "GENERAR_PDF", "pago", idPago, Map.of("documento", "comprobante"));
        return archivo(pdf, MediaType.APPLICATION_PDF, "Comprobante-" + numero + "-" + limpio(p.cliente()) + ".pdf", descargar);
    }

    // ------------------------------------------------------------------ cartera

    @GetMapping("/api/reportes/cartera.pdf")
    public ResponseEntity<byte[]> cartera(@RequestParam(required = false) String mes,
                                          @RequestParam(required = false) Long idTitular,
                                          @RequestParam(defaultValue = "false") boolean descargar) {
        UsuarioActual yo = sesion.actual();
        YearMonth ym = mes(mes);
        Long titular = titularDelReporte(yo, idTitular);
        String paraQuien;
        DashboardUsuario dash = null;
        if (titular == null) {
            paraQuien = "Toda la familia";
        } else {
            paraQuien = jdbc.queryForObject("SELECT CONCAT(nombres, ' ', apellidos, ' (', codigo, ')') FROM usuario WHERE id_usuario = ?",
                    String.class, titular);
            dash = jdbc.query("SELECT * FROM v_dashboard_usuario WHERE id_usuario = ?",
                    new DataClassRowMapper<>(DashboardUsuario.class), titular).stream().findFirst().orElse(null);
        }
        List<PrestamoResumen> lista = repo.listar(yo, new PrestamoRepository.Filtro(null, null, null, titular, null), true);
        String numero = "CA-" + ym.toString().replace("-", "") + (titular == null ? "-TODOS" : "-" + titular);
        byte[] pdf = CarteraPdf.generar(encabezado("Reporte de cartera", numero), paraQuien, ym, reloj.hoy(), dash, lista,
                cobros(ym, titular), cuentas(titular));
        bitacora.registrar(yo.id(), "GENERAR_PDF", "reporte", null, Map.of("documento", "cartera", "mes", ym.toString(),
                "titular", titular == null ? "todos" : titular));
        return archivo(pdf, MediaType.APPLICATION_PDF, "Cartera-" + ym + ".pdf", descargar);
    }

    @GetMapping("/api/reportes/cartera.xlsx")
    public ResponseEntity<byte[]> excel(@RequestParam(required = false) Long idTitular) {
        UsuarioActual yo = sesion.actual();
        Long titular = titularDelReporte(yo, idTitular);
        // El Excel incluye también los préstamos donde el usuario es socio (los que ve en la app).
        List<PrestamoResumen> lista = repo.listar(yo, new PrestamoRepository.Filtro(null, null, null,
                yo.esAdmin() ? titular : null, null), true);
        List<List<Object>> filasP = new ArrayList<>();
        for (PrestamoResumen p : lista) {
            filasP.add(List.of(HojaPrestamoPdf.numero(p.idPrestamo()), p.cliente(), p.titularCodigo(), p.miRol(),
                    HojaPrestamoPdf.estado(p.estado()), p.capitalTotal(), p.tasaCliente(), p.fechaDesembolso(),
                    p.capitalSocios(), p.capitalPendiente(), p.interesPendiente(), p.moraProyectada(),
                    p.totalParaPonerseAlDia(), p.totalParaCancelar(), p.interesPagado(),
                    p.fechaProximoCobro() == null ? "" : p.fechaProximoCobro(), p.diasAtraso()));
        }
        List<List<Object>> filasPg = new ArrayList<>();
        for (PrestamoResumen p : lista) {
            for (var pg : repo.pagos(p.idPrestamo())) {
                filasPg.add(List.of(pg.fechaPago(), HojaPrestamoPdf.numero(p.idPrestamo()), p.cliente(), p.titularCodigo(),
                        pg.montoRecibido(), pg.aplicadoInteres(), pg.aplicadoCapital(), pg.excedente(),
                        "ANULADO".equals(pg.estado()) ? "Anulado" : "Válido", pg.registradoPor()));
            }
        }
        filasPg.sort((a, b) -> ((LocalDate) a.get(0)).compareTo((LocalDate) b.get(0)));
        List<List<Object>> filasC = new ArrayList<>();
        for (CuentaFamiliar c : cuentas(yo.esAdmin() ? titular : Long.valueOf(yo.id()))) {
            filasC.add(List.of(c.deudorCodigo(), c.acreedorCodigo(), c.interesPendiente(), c.capitalPendiente(),
                    c.totalPendiente(), c.deudaMasAntigua()));
        }
        byte[] xlsx = Excel.libro(List.of(
                new Excel.Hoja("Préstamos", List.of("Préstamo", "Cliente", "Titular", "Mi papel", "Estado", "Capital",
                        "Tasa mensual", "Desembolso", "Capital de socios", "Capital pendiente", "Interés pendiente",
                        "Mora a hoy", "Para ponerse al día", "Para cancelar", "Interés cobrado", "Próximo cobro",
                        "Días de atraso"), filasP),
                new Excel.Hoja("Pagos", List.of("Fecha", "Préstamo", "Cliente", "Titular", "Recibido", "A interés",
                        "A capital", "Excedente", "Estado", "Registrado por"), filasPg),
                new Excel.Hoja("Cuentas familiares", List.of("Debe", "A", "Interés", "Capital", "Total", "Desde"), filasC)));
        bitacora.registrar(yo.id(), "EXPORTAR_EXCEL", "reporte", null, null);
        return archivo(xlsx, XLSX, "Prestamos-" + reloj.hoy() + ".xlsx", true);
    }

    // ------------------------------------------------------------------ ayudas

    private Long titularDelReporte(UsuarioActual yo, Long idTitular) {
        if (yo.esAdmin()) return idTitular;   // null = toda la familia
        if (idTitular != null && idTitular != yo.id()) {
            throw new com.familia.prestamos.common.ProhibidoException("Solo puede ver el reporte de su propia cartera.");
        }
        return yo.id();
    }

    private List<CarteraPdf.CobroMes> cobros(YearMonth ym, Long titular) {
        List<Object> args = new ArrayList<>(List.of(Date.valueOf(ym.atDay(1)), Date.valueOf(ym.atEndOfMonth())));
        String filtro = "";
        if (titular != null) {
            filtro = " AND r.id_titular = ?";
            args.add(titular);
        }
        return jdbc.query("""
                SELECT h.fecha_pago, h.id_prestamo, r.cliente, r.titular_codigo, h.monto_recibido,
                       h.aplicado_interes, h.aplicado_capital
                  FROM v_historial_pagos h JOIN v_prestamo_resumen r ON r.id_prestamo = h.id_prestamo
                 WHERE h.estado = 'VIGENTE' AND h.fecha_pago BETWEEN ? AND ?""" + filtro + " ORDER BY h.fecha_pago, h.id_pago",
                (rs, i) -> new CarteraPdf.CobroMes(rs.getObject(1, LocalDate.class), rs.getLong(2), rs.getString(3),
                        rs.getString(4), rs.getBigDecimal(5), rs.getBigDecimal(6), rs.getBigDecimal(7)),
                args.toArray());
    }

    private List<CuentaFamiliar> cuentas(Long usuario) {
        DataClassRowMapper<CuentaFamiliar> m = new DataClassRowMapper<>(CuentaFamiliar.class);
        if (usuario == null) {
            return jdbc.query("SELECT * FROM v_cuenta_entre_familiares ORDER BY deudor_codigo, acreedor_codigo", m);
        }
        return jdbc.query("""
                SELECT * FROM v_cuenta_entre_familiares WHERE id_deudor = ? OR id_acreedor = ?
                 ORDER BY deudor_codigo, acreedor_codigo""", m, usuario, usuario);
    }

    private Pdf.Encabezado encabezado(String titulo, String numero) {
        Map<String, String> p = new HashMap<>();
        jdbc.query("SELECT clave, valor FROM parametro_sistema WHERE clave LIKE 'EMPRESA\\_%'",
                rs -> { p.put(rs.getString(1), rs.getString(2)); });
        String negocio = p.getOrDefault("EMPRESA_NOMBRE", "Préstamos de la familia");
        return new Pdf.Encabezado(negocio.isBlank() ? "Préstamos de la familia" : negocio, p.get("EMPRESA_DOCUMENTO"),
                p.get("EMPRESA_TELEFONO"), p.get("EMPRESA_DIRECCION"), titulo, numero, LocalDateTime.now(props.zona()));
    }

    private YearMonth mes(String mes) {
        if (mes == null || mes.isBlank()) return YearMonth.from(reloj.hoy());
        try {
            return YearMonth.parse(mes.trim());
        } catch (DateTimeParseException e) {
            throw new ReglaNegocioException("El mes debe tener el formato AAAA-MM.");
        }
    }

    private static ResponseEntity<byte[]> archivo(byte[] datos, MediaType tipo, String nombre, boolean descargar) {
        ContentDisposition cd = (descargar ? ContentDisposition.attachment() : ContentDisposition.inline())
                .filename(nombre, StandardCharsets.UTF_8).build();
        return ResponseEntity.ok()
                .contentType(tipo)
                .header(HttpHeaders.CONTENT_DISPOSITION, cd.toString())
                .header(HttpHeaders.CACHE_CONTROL, "no-store")
                .body(datos);
    }

    private static String limpio(String s) {
        String n = java.text.Normalizer.normalize(s == null ? "" : s, java.text.Normalizer.Form.NFD)
                .replaceAll("\\p{M}", "").replaceAll("[^A-Za-z0-9]+", "-").replaceAll("(^-|-$)", "");
        return n.length() > 40 ? n.substring(0, 40) : n;
    }
}
