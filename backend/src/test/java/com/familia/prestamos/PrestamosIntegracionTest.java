package com.familia.prestamos;

import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.MethodOrderer;
import org.junit.jupiter.api.Order;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.TestMethodOrder;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

import java.math.BigDecimal;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DriverManager;
import java.time.LocalDate;
import java.time.ZoneId;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Prueba de punta a punta contra MariaDB real. Crea una base APARTE (prestamos_familiar_it) con el
 * script ../database_v2/00_script_unico_prestamos.sql, así que nunca toca la base de trabajo.
 *
 * Se activa con la variable de entorno PRESTAMOS_IT=1 (ver README). Usa PRESTAMOS_DB_USER y
 * PRESTAMOS_DB_PASSWORD (por defecto root sin contraseña, como XAMPP).
 */
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
@EnabledIfEnvironmentVariable(named = "PRESTAMOS_IT", matches = "1")
@TestMethodOrder(MethodOrderer.OrderAnnotation.class)
class PrestamosIntegracionTest {

    static final String BASE_IT = "prestamos_familiar_it";
    static final String SERVIDOR = env("PRESTAMOS_IT_SERVIDOR", "jdbc:mariadb://localhost:3306/");
    static final String USUARIO = env("PRESTAMOS_DB_USER", "root");
    static final String CLAVE = env("PRESTAMOS_DB_PASSWORD", "");
    static final String TEMPORAL = "Cambiar.2026";
    static final LocalDate HOY = LocalDate.now(ZoneId.of("America/Lima"));

    static final JsonMapper JSON = JsonMapper.builder().build();
    static final HttpClient HTTP = HttpClient.newBuilder().proxy(HttpClient.Builder.NO_PROXY).build();

    // estado compartido entre pasos
    static String jeremy, jhon, roxana, jasmin;
    static long prestamoA, prestamoB, pagoB;

    @LocalServerPort int puerto;
    @Autowired JdbcTemplate jdbc;

    @DynamicPropertySource
    static void propiedades(DynamicPropertyRegistry r) {
        r.add("spring.datasource.url", () -> SERVIDOR + BASE_IT);
        r.add("spring.datasource.username", () -> USUARIO);
        r.add("spring.datasource.password", () -> CLAVE);
        r.add("app.devengo.al-iniciar", () -> "false");
    }

    @BeforeAll
    static void crearBase() throws Exception {
        Path script = ubicarScript();
        assertNotNull(script, "No se encontró database_v2/00_script_unico_prestamos.sql junto al backend.");
        try (Connection con = DriverManager.getConnection(SERVIDOR, USUARIO, CLAVE)) {
            ScriptSql.ejecutar(con, script, "prestamos_familiar", BASE_IT);
            // v2.2: cobro por días al cancelar antes de cumplir el mes
            Path v22 = script.resolveSibling("04_interes_por_dias.sql");
            if (Files.exists(v22)) ScriptSql.ejecutar(con, v22, "prestamos_familiar", BASE_IT);
            // v2.3: refinanciamiento
            Path v23 = script.resolveSibling("05_refinanciamiento.sql");
            if (Files.exists(v23)) ScriptSql.ejecutar(con, v23, "prestamos_familiar", BASE_IT);
            // v2.4: mejoras de la auditoría (refinanciar atómico, idempotencia, excedente, factor de mora)
            Path v24 = script.resolveSibling("06_mejoras_auditoria.sql");
            if (Files.exists(v24)) ScriptSql.ejecutar(con, v24, "prestamos_familiar", BASE_IT);
            // v2.5: el interés pendiente de los socios pasa a su capital al refinanciar
            Path v25 = script.resolveSibling("07_interes_socios_refinanciado.sql");
            if (Files.exists(v25)) ScriptSql.ejecutar(con, v25, "prestamos_familiar", BASE_IT);
        }
    }

    static Path ubicarScript() {
        for (String p : List.of("../database_v2/00_script_unico_prestamos.sql", "database_v2/00_script_unico_prestamos.sql")) {
            Path ruta = Path.of(p);
            if (Files.exists(ruta)) return ruta;
        }
        return null;
    }

    // ------------------------------------------------------------------ pasos

    @Test @Order(1)
    void loginObligaACambiarLaClaveTemporal() throws Exception {
        String temporal = token(post("/api/auth/login", null, "{\"email\":\"roxana@prestamos.local\",\"password\":\"" + TEMPORAL + "\"}"), 200);
        Respuesta r = get("/api/prestamos", temporal);
        assertEquals(403, r.estado);
        assertEquals("DEBE_CAMBIAR_PASSWORD", r.json.get("codigo").asString());

        roxana = cambiarClave(temporal, "Roxana2026x");
        jeremy = cambiarClave(token(login("jeremy@prestamos.local", TEMPORAL), 200), "Jeremy2026x");
        jhon = cambiarClave(token(login("jhon@prestamos.local", TEMPORAL), 200), "Jhon2026xx");
        jasmin = cambiarClave(token(login("jasmin@prestamos.local", TEMPORAL), 200), "Jasmin2026x");
        assertEquals(200, get("/api/prestamos", roxana).estado);
        assertEquals(401, login("roxana@prestamos.local", TEMPORAL).estado, "la clave temporal ya no sirve");
    }

    @Test @Order(2)
    void casoA_elTitularLeDebeAlSocioAunqueElClientePagueIncompleto() throws Exception {
        long cliente = crearCliente(roxana, "Rosa", "Mamá de Alessio");
        // 200 al 15 %, Roxana titular, Jhon socio con 100 (su tasa por defecto: 10 %)
        Respuesta r = post("/api/prestamos", roxana, """
                {"idCliente": %d, "capitalTotal": 200, "tasaCliente": 0.15,
                 "fechaDesembolso": "%s", "fechaPrimerCobro": "%s",
                 "socios": [{"idSocio": 2, "capitalAportado": 100}]}"""
                .formatted(cliente, HOY.minusMonths(1), HOY));
        assertEquals(201, r.estado, r.texto);
        prestamoA = r.json.get("resumen").get("idPrestamo").asLong();
        assertDecimal("0.1000", r.json.get("socios").get(0).get("tasaSocio"));
        assertEquals(1, r.json.get("periodos").size(), "el mes 1 ya empezó: se devenga al crear");
        assertDecimal("30.00", r.json.get("resumen").get("interesPendiente"));

        // El cliente paga solo 20 de los 30
        Respuesta p1 = post("/api/prestamos/" + prestamoA + "/pagos", roxana, "{\"monto\": 20}");
        assertEquals(201, p1.estado, p1.texto);
        assertDecimal("10.00", p1.json.get("prestamo").get("interesPendiente"));
        JsonNode obligaciones = get("/api/obligaciones?rol=ACREEDOR", jhon).json;
        assertEquals(1, obligaciones.size());
        assertEquals("INTERES_MENSUAL", obligaciones.get(0).get("origen").asString());
        assertDecimal("10.00", obligaciones.get(0).get("monto"));   // RS-02: Roxana le debe 10 igual

        // Paga 60: 10 al interés y 50 al capital, que van primero a Jhon (RS-04)
        Respuesta p2 = post("/api/prestamos/" + prestamoA + "/pagos", roxana, "{\"monto\": 60}");
        assertDecimal("150.00", p2.json.get("prestamo").get("capitalPendiente"));
        JsonNode detalle = get("/api/prestamos/" + prestamoA, jhon).json;
        assertDecimal("50.00", detalle.get("socios").get(0).get("capitalEnPrestamo"));
        assertEquals("SOCIO", detalle.get("resumen").get("miRol").asString());
        assertFalse(detalle.get("resumen").get("puedoOperar").asBoolean());
    }

    @Test @Order(3)
    void cadaFamiliarSoloOperaSusPropiosPrestamos() throws Exception {
        // Jhon es socio: puede ver, pero no cobrar
        Respuesta r = post("/api/prestamos/" + prestamoA + "/pagos", jhon, "{\"monto\": 5}");
        assertEquals(403, r.estado);
        // Jasmín no participa: ni siquiera lo ve
        assertEquals(404, get("/api/prestamos/" + prestamoA, jasmin).estado);
        assertEquals(0, get("/api/prestamos", jasmin).json.size());
        // Jasmín no puede registrar préstamos a nombre de otro
        Respuesta otro = post("/api/prestamos", jasmin, """
                {"idCliente": 1, "idTitular": 3, "capitalTotal": 100, "fechaDesembolso": "%s"}""".formatted(HOY));
        assertEquals(403, otro.estado);
        // Jeremy (administrador) ve todo
        assertEquals(200, get("/api/prestamos/" + prestamoA, jeremy).estado);
        assertEquals(403, get("/api/admin/dashboard", roxana).estado);
        assertEquals(200, get("/api/admin/dashboard", jeremy).estado);
    }

    @Test @Order(4)
    void reglasDeLaBaseLleganComoMensajes() throws Exception {
        long cliente = crearCliente(jasmin, "Carla", null);
        // RS-06: tasa del socio mayor que la del cliente
        Respuesta r = post("/api/prestamos", jasmin, """
                {"idCliente": %d, "capitalTotal": 100, "tasaCliente": 0.10, "fechaDesembolso": "%s",
                 "socios": [{"idSocio": 3, "capitalAportado": 50, "tasaSocio": 0.12}]}""".formatted(cliente, HOY));
        assertEquals(422, r.estado);
        assertTrue(r.json.get("mensaje").asString().startsWith("RS-06"), r.texto);
        // RS-01: el titular no puede ser su propio socio
        r = post("/api/prestamos", jasmin, """
                {"idCliente": %d, "capitalTotal": 100, "fechaDesembolso": "%s",
                 "socios": [{"idSocio": 4, "capitalAportado": 50}]}""".formatted(cliente, HOY));
        assertEquals(422, r.estado);
        assertTrue(r.json.get("mensaje").asString().startsWith("RS-01"), r.texto);
        // rollback: no quedó un préstamo a medias
        assertEquals(0, jdbc.queryForObject("SELECT COUNT(*) FROM prestamo WHERE id_titular = 4", Integer.class));
    }

    @Test @Order(5)
    void moraPorDiasAlMismoPorcentajeSoloParaElTitular() throws Exception {
        long cliente = crearCliente(jasmin, "Mónica", null);
        // 100 al 15 %, primer cobro hace un mes: el mes 1 está vencido
        Respuesta r = post("/api/prestamos", jasmin, """
                {"idCliente": %d, "capitalTotal": 100, "tasaCliente": 0.15,
                 "fechaDesembolso": "%s", "fechaPrimerCobro": "%s"}"""
                .formatted(cliente, HOY.minusMonths(2), HOY.minusMonths(1)));
        assertEquals(201, r.estado, r.texto);
        prestamoB = r.json.get("resumen").get("idPrestamo").asLong();
        long dias = ChronoUnit.DAYS.between(HOY.minusMonths(1), HOY);
        BigDecimal moraEsperada = new BigDecimal("100").multiply(new BigDecimal("0.15"))
                .multiply(BigDecimal.valueOf(dias)).divide(new BigDecimal("30"), 2, java.math.RoundingMode.HALF_UP);

        JsonNode cot = get("/api/prestamos/" + prestamoB + "/cotizacion", jasmin).json;
        assertDecimal(moraEsperada.toPlainString(), cot.get("moraProyectada"));   // capital × tasa ÷ 30 × días

        Respuesta pago = post("/api/prestamos/" + prestamoB + "/pagos", jasmin, "{\"monto\": 10}");
        assertEquals(201, pago.estado, pago.texto);
        pagoB = pago.json.get("pago").get("idPago").asLong();
        Integer moras = jdbc.queryForObject("""
                SELECT COUNT(*) FROM cargo_interes c JOIN periodo_cobro pc USING (id_periodo)
                 WHERE pc.id_prestamo = ? AND c.tipo = 'MORA' AND c.monto = ?""", Integer.class, prestamoB, moraEsperada);
        assertEquals(1, moras);

        // Anular el último pago deshace la mora cobrada con él
        Respuesta anulado = post("/api/pagos/" + pagoB + "/anular", jasmin, "{\"motivo\": \"Prueba\"}");
        assertEquals(200, anulado.estado, anulado.texto);
        assertDecimal("30.00", anulado.json.get("interesPendiente"));
        assertDecimal(moraEsperada.toPlainString(), anulado.json.get("moraProyectada"));
    }

    @Test @Order(6)
    void elDevengoNoDuplicaCobrosMensuales() throws Exception {
        int periodos = jdbc.queryForObject("SELECT COUNT(*) FROM periodo_cobro", Integer.class);
        ExecutorService pool = Executors.newFixedThreadPool(4);
        List<Callable<Respuesta>> tareas = new ArrayList<>();
        for (int i = 0; i < 6; i++) tareas.add(() -> post("/api/admin/devengo", jeremy, ""));
        for (Future<Respuesta> f : pool.invokeAll(tareas)) assertEquals(200, f.get().estado, f.get().texto);
        pool.shutdown();
        assertEquals(periodos, jdbc.queryForObject("SELECT COUNT(*) FROM periodo_cobro", Integer.class));
        assertEquals(0, jdbc.queryForObject("""
                SELECT COUNT(*) FROM (SELECT id_periodo FROM cargo_interes WHERE tipo = 'MENSUAL' AND estado = 'VIGENTE'
                                       GROUP BY id_periodo HAVING COUNT(*) > 1) x""", Integer.class));
        assertEquals(0, jdbc.queryForObject("""
                SELECT COUNT(*) FROM (SELECT id_fondeo, id_periodo FROM obligacion_socio
                                       WHERE origen = 'INTERES_MENSUAL' AND estado <> 'ANULADA'
                                       GROUP BY id_fondeo, id_periodo HAVING COUNT(*) > 1) x""", Integer.class));
        assertEquals(403, post("/api/admin/devengo", roxana, "").estado);
    }

    @Test @Order(7)
    void cambiarFechaCobraDiasExtraSoloParaElTitular() throws Exception {
        // Al mover la fecha se abre el mes 2 (empieza hoy): 150 × 15 % = 22.50 para el cliente y 50 × 10 % = 5 para Jhon.
        LocalDate venc2 = jdbc.queryForObject("SELECT fn_siguiente_vencimiento(?, ?)", LocalDate.class,
                java.sql.Date.valueOf(HOY), HOY.getDayOfMonth());
        LocalDate nueva = venc2.plusDays(5);
        Respuesta r = post("/api/prestamos/" + prestamoA + "/cambiar-fecha", roxana,
                "{\"nuevaFecha\": \"%s\", \"motivo\": \"Ahora cobra 5 días después\"}".formatted(nueva));
        assertEquals(200, r.estado, r.texto);
        JsonNode mes2 = r.json.get("periodos").get(1);
        assertEquals(nueva.toString(), mes2.get("fechaVencimiento").asString());
        JsonNode extra = null;
        for (JsonNode c : mes2.get("cargos")) if ("CAMBIO_FECHA".equals(c.get("tipo").asString())) extra = c;
        assertNotNull(extra);
        assertDecimal("3.75", extra.get("monto"));   // 150 × 15 % ÷ 30 × 5 días
        JsonNode deJhon = get("/api/obligaciones?rol=ACREEDOR&estado=PENDIENTE", jhon).json;
        BigDecimal interesJhon = BigDecimal.ZERO;
        for (JsonNode o : deJhon) {
            if ("INTERES_MENSUAL".equals(o.get("origen").asString())) interesJhon = interesJhon.add(o.get("monto").decimalValue());
        }
        assertDecimal("15.00", JSON.valueToTree(interesJhon));   // 10 + 5: los días extra no son del socio (RS-03)
    }

    @Test @Order(8)
    void incobrable_elSocioDejaDeGanarYEmpiezaLaDevolucionDeSuCapital() throws Exception {
        assertEquals(403, post("/api/prestamos/" + prestamoA + "/incobrable", jhon, "{\"motivo\": \"x\"}").estado);
        Respuesta r = post("/api/prestamos/" + prestamoA + "/incobrable", roxana, "{\"motivo\": \"Se mudó\"}");
        assertEquals(200, r.estado, r.texto);
        assertEquals("INCOBRABLE", r.json.get("resumen").get("estado").asString());
        assertDecimal("0.00", r.json.get("socios").get(0).get("capitalEnPrestamo"));

        // El préstamo incobrable ya no genera meses nuevos aunque se corra el devengo
        int periodos = jdbc.queryForObject("SELECT COUNT(*) FROM periodo_cobro WHERE id_prestamo = ?", Integer.class, prestamoA);
        post("/api/admin/devengo", jeremy, "");
        assertEquals(periodos, jdbc.queryForObject("SELECT COUNT(*) FROM periodo_cobro WHERE id_prestamo = ?", Integer.class, prestamoA));

        JsonNode cuentas = get("/api/obligaciones/cuentas", jhon).json;
        assertEquals(1, cuentas.size());
        assertEquals("MA", cuentas.get(0).get("deudorCodigo").asString());
        assertDecimal("15.00", cuentas.get(0).get("interesPendiente"));
        assertDecimal("100.00", cuentas.get(0).get("capitalPendiente"));   // 50 devueltos + 50 incobrables

        // v2.1: quien debe no puede marcar su propia deuda como pagada; la marca quien recibe el dinero
        assertEquals(403, post("/api/obligaciones/cuentas/liquidar", roxana, "{\"idDeudor\": 3, \"idAcreedor\": 2}").estado);
        // "Roxana me pagó lo de hoy": el interés del mes 2 vence más adelante y queda pendiente
        Respuesta liq = post("/api/obligaciones/cuentas/liquidar", jhon, "{\"idDeudor\": 3, \"idAcreedor\": 2}");
        assertEquals(200, liq.estado, liq.texto);
        assertEquals(3, liq.json.get("cantidad").asInt());
        assertDecimal("110.00", liq.json.get("total"));
        assertDecimal("5.00", get("/api/obligaciones/cuentas", jhon).json.get(0).get("totalPendiente"));
    }

    @Test @Order(9)
    void documentosPdfYExcelRespetanLoQueCadaUnoVe() throws Exception {
        HttpResponse<byte[]> pdf = binario("/api/prestamos/" + prestamoA + "/documento.pdf", roxana);
        assertEquals(200, pdf.statusCode());
        assertEquals("application/pdf", pdf.headers().firstValue("Content-Type").orElse(""));
        assertTrue(new String(pdf.body(), 0, 5).startsWith("%PDF-"));
        assertEquals(404, binario("/api/prestamos/" + prestamoA + "/documento.pdf", jasmin).statusCode());
        Files.createDirectories(Path.of("target", "it-pdfs"));
        Files.write(Path.of("target", "it-pdfs", "hoja.pdf"), pdf.body());
        HttpResponse<byte[]> comp = binario("/api/pagos/" + pagoB + "/comprobante.pdf", jeremy);
        assertEquals(200, comp.statusCode());
        assertTrue(new String(comp.body(), 0, 5).startsWith("%PDF-"));
        Files.write(Path.of("target", "it-pdfs", "comprobante.pdf"), comp.body());
        assertEquals(404, binario("/api/pagos/" + pagoB + "/comprobante.pdf", roxana).statusCode());
        HttpResponse<byte[]> cartera = binario("/api/reportes/cartera.pdf", roxana);
        assertEquals(200, cartera.statusCode());
        assertEquals(403, binario("/api/reportes/cartera.pdf?idTitular=3", jasmin).statusCode());
        HttpResponse<byte[]> xlsx = binario("/api/reportes/cartera.xlsx", jeremy);
        assertEquals(200, xlsx.statusCode());
        assertEquals('P', (char) xlsx.body()[0]);   // zip
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) > 0 FROM log_auditoria WHERE accion = 'GENERAR_PDF'", Integer.class));
    }

    @Test @Order(10)
    void avisaSiUnPagoParecerRepetido() throws Exception {
        long cliente = crearCliente(jasmin, "Teresa", null);
        Respuesta r = post("/api/prestamos", jasmin, """
                {"idCliente": %d, "capitalTotal": 300, "tasaCliente": 0.15,
                 "fechaDesembolso": "%s", "fechaPrimerCobro": "%s"}""".formatted(cliente, HOY.minusMonths(1), HOY));
        assertEquals(201, r.estado, r.texto);
        long id = r.json.get("resumen").get("idPrestamo").asLong();
        assertEquals(201, post("/api/prestamos/" + id + "/pagos", jasmin, "{\"monto\": 20}").estado);
        Respuesta otra = post("/api/prestamos/" + id + "/pagos", jasmin, "{\"monto\": 20}");
        assertEquals(409, otra.estado, otra.texto);
        assertEquals("POSIBLE_DUPLICADO", otra.json.get("codigo").asString());
        assertEquals(201, post("/api/prestamos/" + id + "/pagos", jasmin, "{\"monto\": 20, \"confirmarDuplicado\": true}").estado);
        // El primer cobro no puede quedar a más de 45 días del desembolso
        Respuesta lejos = post("/api/prestamos", jasmin, """
                {"idCliente": %d, "capitalTotal": 100, "fechaDesembolso": "%s", "fechaPrimerCobro": "%s"}"""
                .formatted(cliente, HOY, HOY.plusDays(60)));
        assertEquals(422, lejos.estado, lejos.texto);
    }

    @Test @Order(11)
    void bloqueaTrasCincoIntentosFallidos() throws Exception {
        for (int i = 0; i < 5; i++) assertEquals(401, login("jasmin@prestamos.local", "mal" + i).estado);
        assertEquals(429, login("jasmin@prestamos.local", "Jasmin2026x").estado);
    }

    @Test @Order(12)
    void refinanciarCierraElOriginalYAbreUnoNuevoConLosSocios() throws Exception {
        long cliente = crearCliente(roxana, "Rebeca", null);
        Respuesta r = post("/api/prestamos", roxana, """
                {"idCliente": %d, "capitalTotal": 1000, "tasaCliente": 0.15,
                 "fechaDesembolso": "%s", "fechaPrimerCobro": "%s",
                 "socios": [{"idSocio": 2, "capitalAportado": 300}]}"""
                .formatted(cliente, HOY.minusMonths(1), HOY));
        assertEquals(201, r.estado, r.texto);
        long original = r.json.get("resumen").get("idPrestamo").asLong();
        assertDecimal("150.00", r.json.get("resumen").get("interesPendiente"));

        // Jhon es socio: no puede refinanciar
        assertEquals(403, post("/api/prestamos/" + original + "/refinanciar", jhon,
                "{\"motivo\": \"x\"}").estado);
        // RS-06 se valida antes de tocar nada: la tasa nueva no puede ser menor que la del socio (10 %)
        Respuesta mal = post("/api/prestamos/" + original + "/refinanciar", roxana,
                "{\"tasaCliente\": 0.08, \"motivo\": \"prueba\"}");
        assertEquals(422, mal.estado, mal.texto);
        assertEquals("ACTIVO", get("/api/prestamos/" + original, roxana).json.get("resumen").get("estado").asString());

        Respuesta refi = post("/api/prestamos/" + original + "/refinanciar", roxana,
                "{\"montoAdicional\": 200, \"tasaCliente\": 0.12, \"motivo\": \"Pidió más plazo\"}");
        assertEquals(201, refi.estado, refi.texto);
        JsonNode nuevo = refi.json;
        long idNuevo = nuevo.get("resumen").get("idPrestamo").asLong();
        assertDecimal("1350.00", nuevo.get("resumen").get("capitalTotal"));   // 1000 + 150 de interés + 200 nuevos
        assertDecimal("0.1200", nuevo.get("resumen").get("tasaCliente"));
        assertEquals(original, nuevo.get("vieneDe").get("idPrestamoOriginal").asLong());
        assertDecimal("150.00", nuevo.get("vieneDe").get("interesCapitalizado"));
        assertEquals(1, nuevo.get("socios").size());
        // v2.5: sus 300 de capital + los 30 de interés del mes 1 que Roxana aún le debía (300 × 10 %)
        assertDecimal("330.00", nuevo.get("socios").get(0).get("capitalAportado"));
        assertDecimal("30.00", nuevo.get("vieneDe").get("interesSociosCapitalizado"));

        JsonNode viejo = get("/api/prestamos/" + original, roxana).json;
        assertEquals("TERMINADO", viejo.get("resumen").get("estado").asString());
        assertEquals(idNuevo, viejo.get("refinanciadoA").get("idPrestamoNuevo").asLong());
        assertDecimal("0.00", viejo.get("socios").get(0).get("capitalEnPrestamo"));
        assertEquals(0, viejo.get("cambios").size(), "el historial de cambios es solo para el administrador");
        // La devolución de capital a Jhon no queda como deuda: su capital sigue prestado en el nuevo
        assertEquals(0, jdbc.queryForObject("""
                SELECT COUNT(*) FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
                 WHERE f.id_prestamo = ? AND o.origen = 'DEVOLUCION_CAPITAL' AND o.estado = 'PENDIENTE'""", Integer.class, original));

        // No se deshace por las malas
        long idCierre = viejo.get("refinanciadoA").get("idPagoCierre").asLong();
        assertEquals(422, post("/api/pagos/" + idCierre + "/anular", roxana, "{\"motivo\": \"x\"}").estado);
        assertEquals(422, post("/api/prestamos/" + idNuevo + "/anular", roxana, "{\"motivo\": \"x\"}").estado);

        // Reporte mensual: el cierre no cuenta como dinero cobrado
        JsonNode mes = get("/api/reportes/mensual", roxana).json;
        assertTrue(mes.get("refinanciamientos").asInt() >= 1, mes.toString());
        for (JsonNode f : mes.get("porPrestamo")) assertNotEquals(original, f.get("idPrestamo").asLong());
        assertEquals(6, mes.get("ultimosMeses").size());
        assertEquals(403, get("/api/reportes/mensual?idTitular=1", roxana).estado);
        assertEquals(200, get("/api/reportes/mensual?idTitular=3", jeremy).estado);

        // Historial de cambios: solo el administrador, en palabras
        assertEquals(403, get("/api/admin/cambios", roxana).estado);
        JsonNode cambios = get("/api/admin/cambios?tipo=PRESTAMOS", jeremy).json;
        boolean hay = false;
        for (JsonNode c : cambios) hay |= c.get("descripcion").asString().startsWith("Refinanció el préstamo");
        assertTrue(hay, cambios.toString());
        assertTrue(get("/api/prestamos/" + original, jeremy).json.get("cambios").size() >= 2);
    }

    @Test @Order(13)
    void unPagoEnviadoDosVecesConLaMismaClaveSeRegistraUnaSolaVez() throws Exception {
        long cliente = crearCliente(roxana, "Sonia", null);
        Respuesta r = post("/api/prestamos", roxana, """
                {"idCliente": %d, "capitalTotal": 100, "tasaCliente": 0.15,
                 "fechaDesembolso": "%s", "fechaPrimerCobro": "%s"}""".formatted(cliente, HOY.minusMonths(1), HOY));
        assertEquals(201, r.estado, r.texto);
        long id = r.json.get("resumen").get("idPrestamo").asLong();
        String clave = java.util.UUID.randomUUID().toString();
        String cuerpo = "{\"monto\": 15, \"claveIdempotencia\": \"" + clave + "\"}";

        // Doble toque: dos envíos a la vez con la misma clave
        ExecutorService pool = Executors.newFixedThreadPool(2);
        List<Future<Respuesta>> envios = pool.invokeAll(List.of(
                () -> post("/api/prestamos/" + id + "/pagos", roxana, cuerpo),
                () -> post("/api/prestamos/" + id + "/pagos", roxana, cuerpo)));
        pool.shutdown();
        long idPago = -1;
        for (Future<Respuesta> f : envios) {
            assertEquals(201, f.get().estado, f.get().texto);
            long este = f.get().json.get("pago").get("idPago").asLong();
            if (idPago < 0) idPago = este;
            assertEquals(idPago, este, "los dos envíos devuelven el mismo pago");
        }
        // Reintento más tarde (sin señal): tampoco duplica ni pide confirmar
        Respuesta otra = post("/api/prestamos/" + id + "/pagos", roxana, cuerpo);
        assertEquals(201, otra.estado, otra.texto);
        assertEquals(idPago, otra.json.get("pago").get("idPago").asLong());
        assertEquals(1, jdbc.queryForObject("SELECT COUNT(*) FROM pago WHERE id_prestamo = ?", Integer.class, id));
        // La misma clave en otro préstamo es un error, no el pago de este
        assertEquals(409, post("/api/prestamos/" + prestamoA + "/pagos", roxana, cuerpo).estado);

        // Excedente: paga de más, se devuelve como máximo lo que sobró
        Respuesta todo = post("/api/prestamos/" + id + "/pagos", roxana, "{\"monto\": 150}");
        assertEquals(201, todo.estado, todo.texto);
        assertEquals("TERMINADO", todo.json.get("prestamo").get("estado").asString());
        BigDecimal sobra = todo.json.get("pago").get("excedente").decimalValue();
        assertTrue(sobra.signum() > 0, todo.texto);
        Respuesta mucho = post("/api/prestamos/" + id + "/devolver-excedente", roxana,
                "{\"monto\": " + sobra.add(BigDecimal.ONE) + ", \"motivo\": \"Se le devolvió\"}");
        assertEquals(422, mucho.estado, mucho.texto);
        assertEquals(404, post("/api/prestamos/" + id + "/devolver-excedente", jhon,   // Jhon no participa: ni lo ve
                "{\"monto\": 1, \"motivo\": \"x\"}").estado);
        Respuesta dev = post("/api/prestamos/" + id + "/devolver-excedente", roxana,
                "{\"monto\": " + sobra + ", \"motivo\": \"Se le devolvió por Yape\"}");
        assertEquals(200, dev.estado, dev.texto);
        assertDecimal("0", dev.json.get("excedente").get("disponible"));
        assertDecimal(sobra.toPlainString(), dev.json.get("excedente").get("devuelto"));
        assertTrue(get("/api/reportes/mensual", roxana).json.get("excedenteDevuelto").decimalValue().compareTo(sobra) >= 0);
    }

    @Test @Order(14)
    void unExtranoNoBloqueaAUnFamiliar_elBloqueoEsPorUsuarioEIp() throws Exception {
        String extrano = "10.20.30.40";
        for (int i = 0; i < 5; i++) {
            assertEquals(401, loginDesde("roxana@prestamos.local", "adivinando" + i, extrano).estado);
        }
        // Desde la IP del extraño queda bloqueado un rato (1 minuto la primera vez)...
        Respuesta bloqueado = loginDesde("roxana@prestamos.local", "Roxana2026x", extrano);
        assertEquals(429, bloqueado.estado, bloqueado.texto);
        assertTrue(bloqueado.json.get("mensaje").asString().contains("1 minuto"), bloqueado.texto);
        // ...pero Roxana entra sin problema desde su propio equipo
        assertEquals(200, loginDesde("roxana@prestamos.local", "Roxana2026x", "10.20.30.41").estado);
        // y otro familiar tampoco queda afectado desde la IP del extraño
        assertEquals(200, loginDesde("jeremy@prestamos.local", "Jeremy2026x", extrano).estado);
    }

    @Test @Order(15)
    void salud_esPublicaYNoMuestraDatos() throws Exception {
        Respuesta s = get("/api/salud", null);
        assertEquals("ok", s.json.get("base").asString(), s.texto);
        assertNull(s.json.get("prestamos"));
        assertEquals(1, jdbc.queryForObject(
                "SELECT COUNT(*) FROM parametro_sistema WHERE clave = 'TASA_MORA_FACTOR' AND valor = '1'", Integer.class));
        assertEquals("2.5", jdbc.queryForObject("SELECT valor FROM parametro_sistema WHERE clave = 'VERSION_ESQUEMA'", String.class));
    }

    @Test @Order(16)
    void refinanciarEsAtomico_siFallaUnPasoNoQuedaNadaAMedias() throws Exception {
        long cliente = crearCliente(roxana, "Patricia", null);
        Respuesta r = post("/api/prestamos", roxana, """
                {"idCliente": %d, "capitalTotal": 500, "tasaCliente": 0.15,
                 "fechaDesembolso": "%s", "fechaPrimerCobro": "%s",
                 "socios": [{"idSocio": 4, "capitalAportado": 200}]}"""
                .formatted(cliente, HOY.minusMonths(1), HOY));
        assertEquals(201, r.estado, r.texto);
        long original = r.json.get("resumen").get("idPrestamo").asLong();
        int prestamos = jdbc.queryForObject("SELECT COUNT(*) FROM prestamo", Integer.class);
        int pagos = jdbc.queryForObject("SELECT COUNT(*) FROM pago", Integer.class);
        int refis = jdbc.queryForObject("SELECT COUNT(*) FROM refinanciamiento", Integer.class);

        // El socio queda inactivo: la base rechaza pasarlo al préstamo nuevo DESPUÉS del pago de cierre
        jdbc.update("UPDATE usuario SET activo = FALSE WHERE id_usuario = 4");
        try {
            Respuesta mal = post("/api/prestamos/" + original + "/refinanciar", roxana, "{\"motivo\": \"prueba de atomicidad\"}");
            assertEquals(422, mal.estado, mal.texto);
        } finally {
            jdbc.update("UPDATE usuario SET activo = TRUE WHERE id_usuario = 4");
        }
        assertEquals("ACTIVO", get("/api/prestamos/" + original, roxana).json.get("resumen").get("estado").asString());
        assertEquals(prestamos, jdbc.queryForObject("SELECT COUNT(*) FROM prestamo", Integer.class));
        assertEquals(pagos, jdbc.queryForObject("SELECT COUNT(*) FROM pago", Integer.class), "el pago de cierre se deshizo");
        assertEquals(refis, jdbc.queryForObject("SELECT COUNT(*) FROM refinanciamiento", Integer.class));

        // Con el socio activo, el mismo refinanciamiento sale completo en un solo paso
        Respuesta ok = post("/api/prestamos/" + original + "/refinanciar", roxana, "{\"motivo\": \"Pidió más plazo\"}");
        assertEquals(201, ok.estado, ok.texto);
        assertDecimal("575.00", ok.json.get("resumen").get("capitalTotal"));   // 500 + 75 de interés
        assertDecimal("230.00", ok.json.get("socios").get(0).get("capitalAportado"));   // 200 + 30 de interés que se le debía (v2.5)
        assertEquals("TERMINADO", get("/api/prestamos/" + original, roxana).json.get("resumen").get("estado").asString());
        assertEquals(refis + 1, jdbc.queryForObject("SELECT COUNT(*) FROM refinanciamiento", Integer.class));
    }

    @Test @Order(17)
    void cerrarSesionEnTodosLosDispositivos() throws Exception {
        String otro = token(login("jhon@prestamos.local", "Jhon2026xx"), 200);
        Thread.sleep(1100);   // los tokens se comparan por segundo
        assertEquals(204, post("/api/auth/cerrar-sesiones", jhon, "").estado);
        assertEquals(401, get("/api/prestamos", jhon).estado);
        assertEquals(401, get("/api/prestamos", otro).estado);
        assertEquals(200, login("jhon@prestamos.local", "Jhon2026xx").estado);
    }

    @Test @Order(18)
    void alRefinanciarElInteresPendienteDelSocioPasaASuCapital() throws Exception {
        long cliente = crearCliente(roxana, "Gloria", null);
        Respuesta r = post("/api/prestamos", roxana, """
                {"idCliente": %d, "capitalTotal": 1000, "tasaCliente": 0.15,
                 "fechaDesembolso": "%s", "fechaPrimerCobro": "%s",
                 "socios": [{"idSocio": 4, "capitalAportado": 400}]}"""
                .formatted(cliente, HOY.minusMonths(1), HOY));
        assertEquals(201, r.estado, r.texto);
        long original = r.json.get("resumen").get("idPrestamo").asLong();
        // El cliente paga el interés del mes (150), pero Roxana todavía no le paga a Jasmín sus 60 (400 × 15 %)
        assertEquals(201, post("/api/prestamos/" + original + "/pagos", roxana, "{\"monto\": 150}").estado);
        BigDecimal pagadoAntes = get("/api/reportes/mensual", roxana).json.get("interesPagadoASocios").decimalValue();

        Respuesta refi = post("/api/prestamos/" + original + "/refinanciar", roxana, "{\"motivo\": \"Más plazo\"}");
        assertEquals(201, refi.estado, refi.texto);
        JsonNode nuevo = refi.json;
        long idNuevo = nuevo.get("resumen").get("idPrestamo").asLong();
        // El capital del nuevo no cambia (solo el capital pendiente, 1000): baja la parte propia de Roxana
        assertDecimal("1000.00", nuevo.get("resumen").get("capitalTotal"));
        assertDecimal("460.00", nuevo.get("socios").get(0).get("capitalAportado"));   // 400 + 60
        assertDecimal("540.00", nuevo.get("resumen").get("capitalPropioTitular"));
        assertDecimal("60.00", nuevo.get("vieneDe").get("interesSociosCapitalizado"));
        JsonNode linea = nuevo.get("interesSociosCapitalizado").get(0);
        assertEquals("JA", linea.get("socioCodigo").asString());
        assertDecimal("60.00", linea.get("monto"));

        // En el original esa deuda queda saldada como "pasó a capital", no como dinero cobrado por Jasmín
        JsonNode viejo = get("/api/prestamos/" + original, roxana).json;
        boolean marcada = false;
        for (JsonNode o : viejo.get("obligaciones")) {
            if ("INTERES_MENSUAL".equals(o.get("origen").asString()) && "LIQUIDADA".equals(o.get("estado").asString())) {
                assertEquals(idNuevo, o.get("capitalizadoEnPrestamo").asLong());
                marcada = true;
            }
            assertNotEquals("PENDIENTE", o.get("estado").asString(), o.toString());
        }
        assertTrue(marcada, viejo.get("obligaciones").toString());
        assertDecimal("400.00", viejo.get("socios").get(0).get("cobradoAlTitular"));   // solo el capital, sin los 60
        // "Ganancia en caja": esos 60 no son interés pagado al socio en el mes
        assertDecimal(pagadoAntes.toPlainString(), get("/api/reportes/mensual", roxana).json.get("interesPagadoASocios"));
        assertEquals(1, jdbc.queryForObject(
                "SELECT COUNT(*) FROM log_auditoria WHERE accion = 'CAPITALIZAR_INTERES_SOCIO' AND id_entidad = ?", Integer.class, idNuevo));
    }

    // ------------------------------------------------------------------ ayudas

    /** Login como si viniera de otra IP (el backend acepta X-Forwarded-For solo desde la misma PC). */
    Respuesta loginDesde(String email, String clave, String ip) throws Exception {
        return enviar(HttpRequest.newBuilder(uri("/api/auth/login"))
                .POST(HttpRequest.BodyPublishers.ofString("{\"email\":\"" + email + "\",\"password\":\"" + clave + "\"}"))
                .header("Content-Type", "application/json").header("X-Forwarded-For", ip), null);
    }

    record Respuesta(int estado, String texto, JsonNode json) {}

    Respuesta get(String ruta, String token) throws Exception {
        return enviar(HttpRequest.newBuilder(uri(ruta)).GET(), token);
    }

    Respuesta post(String ruta, String token, String cuerpo) throws Exception {
        return enviar(HttpRequest.newBuilder(uri(ruta)).POST(HttpRequest.BodyPublishers.ofString(cuerpo))
                .header("Content-Type", "application/json"), token);
    }

    HttpResponse<byte[]> binario(String ruta, String token) throws Exception {
        return HTTP.send(HttpRequest.newBuilder(uri(ruta)).header("Authorization", "Bearer " + token).GET().build(),
                HttpResponse.BodyHandlers.ofByteArray());
    }

    Respuesta login(String email, String clave) throws Exception {
        return post("/api/auth/login", null, "{\"email\":\"" + email + "\",\"password\":\"" + clave + "\"}");
    }

    String cambiarClave(String token, String nueva) throws Exception {
        return token(post("/api/auth/cambiar-password", token,
                "{\"passwordActual\":\"" + TEMPORAL + "\",\"passwordNueva\":\"" + nueva + "\"}"), 200);
    }

    long crearCliente(String token, String nombre, String apodo) throws Exception {
        Respuesta r = post("/api/clientes", token, "{\"nombres\":\"" + nombre + "\""
                + (apodo == null ? "" : ",\"apodo\":\"" + apodo + "\"") + "}");
        assertEquals(201, r.estado, r.texto);
        return r.json.get("idCliente").asLong();
    }

    static String token(Respuesta r, int esperado) {
        assertEquals(esperado, r.estado, r.texto);
        return r.json.get("token").asString();
    }

    static void assertDecimal(String esperado, JsonNode valor) {
        assertNotNull(valor, "falta el campo");
        assertEquals(0, new BigDecimal(esperado).compareTo(valor.decimalValue()),
                "esperado " + esperado + " pero fue " + valor);
    }

    private URI uri(String ruta) {
        return URI.create("http://localhost:" + puerto + ruta);
    }

    private Respuesta enviar(HttpRequest.Builder b, String token) throws Exception {
        if (token != null) b.header("Authorization", "Bearer " + token);
        HttpResponse<String> res = HTTP.send(b.build(), HttpResponse.BodyHandlers.ofString());
        JsonNode json = res.body() == null || res.body().isBlank() ? null : JSON.readTree(res.body());
        return new Respuesta(res.statusCode(), res.body(), json);
    }

    private static String env(String nombre, String defecto) {
        String v = System.getenv(nombre);
        return v == null || v.isBlank() ? defecto : v;
    }
}
