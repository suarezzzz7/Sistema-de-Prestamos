package com.familia.prestamos.admin;

import com.familia.prestamos.common.Bitacora;
import com.familia.prestamos.common.NoEncontradoException;
import com.familia.prestamos.common.ReglaNegocioException;
import com.familia.prestamos.config.AppProperties;
import com.familia.prestamos.devengo.DevengoService;
import com.familia.prestamos.seguridad.Sesion;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.*;

import java.io.IOException;
import java.math.BigDecimal;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;
import java.time.LocalDateTime;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.stream.Stream;

/** Salud del sistema y parámetros editables. Solo administrador (/api/admin/** en SecurityConfig). */
@RestController
@RequestMapping("/api/admin")
public class AdminController {

    /** Parámetros que el administrador puede cambiar desde la app (los demás son internos). */
    static final Set<String> EDITABLES = Set.of("EMPRESA_NOMBRE", "EMPRESA_DOCUMENTO", "EMPRESA_TELEFONO",
            "EMPRESA_DIRECCION", "TASA_CLIENTE_DEFAULT", "MAX_DIAS_PRIMER_COBRO", "JWT_EXPIRACION_HORAS", "TASA_MORA_FACTOR");

    public record EstadoSistema(String versionEsquema, String ultimoDevengo, int erroresUltimoDevengo,
                                LocalDateTime ultimoRespaldo, String archivoUltimoRespaldo, Long diasSinRespaldo,
                                long respaldosGuardados, String carpetaRespaldos,
                                /** v2.4: más de un día sin calcular intereses (el servidor estuvo apagado o el devengo falla). */
                                boolean devengoAtrasado,
                                /** v2.4: última vez que el devengo automático falló por completo (null si no falló). */
                                LocalDateTime ultimoFalloDevengo) {}

    public record ParametroRequest(@NotNull @Size(max = 255) String valor) {}

    private final JdbcTemplate jdbc;
    private final AppProperties props;
    private final Sesion sesion;
    private final Bitacora bitacora;

    private final DevengoService devengo;

    public AdminController(JdbcTemplate jdbc, AppProperties props, Sesion sesion, Bitacora bitacora, DevengoService devengo) {
        this.jdbc = jdbc;
        this.props = props;
        this.sesion = sesion;
        this.bitacora = bitacora;
        this.devengo = devengo;
    }

    @GetMapping("/estado")
    public EstadoSistema estado() {
        Map<String, String> p = new java.util.HashMap<>();
        jdbc.query("SELECT clave, valor FROM parametro_sistema", rs -> { p.put(rs.getString(1), rs.getString(2)); });
        Path dir = Path.of(props.respaldosDir() == null ? "../respaldos" : props.respaldosDir()).toAbsolutePath().normalize();
        LocalDateTime ultimo = null;
        String archivo = null;
        long cantidad = 0;
        if (Files.isDirectory(dir)) {
            try (Stream<Path> s = Files.list(dir)) {
                List<Path> sql = s.filter(f -> f.getFileName().toString().endsWith(".sql")
                        || f.getFileName().toString().endsWith(".sql.gz")).toList();
                cantidad = sql.size();
                Path max = null;
                Instant t = null;
                for (Path f : sql) {
                    Instant m = Files.getLastModifiedTime(f).toInstant();
                    if (t == null || m.isAfter(t)) { t = m; max = f; }
                }
                if (max != null) {
                    ultimo = LocalDateTime.ofInstant(t, props.zona());
                    archivo = max.getFileName().toString();
                }
            } catch (IOException ignored) {
                // sin acceso a la carpeta: se informa como sin respaldo
            }
        }
        Long dias = ultimo == null ? null
                : java.time.temporal.ChronoUnit.DAYS.between(ultimo.toLocalDate(), LocalDateTime.now(props.zona()).toLocalDate());
        return new EstadoSistema(p.getOrDefault("VERSION_ESQUEMA", "2.0"), p.get("DEVENGO_ULTIMA_EJECUCION"),
                parseInt(p.get("DEVENGO_ULTIMOS_ERRORES")), ultimo, archivo, dias, cantidad, dir.toString(),
                DevengoService.atrasado(p.get("DEVENGO_ULTIMA_EJECUCION"), props.zona()), devengo.ultimoFallo());
    }

    @PutMapping("/parametros/{clave}")
    public Map<String, Object> cambiarParametro(@PathVariable String clave, @Valid @RequestBody ParametroRequest req) {
        String k = clave.trim().toUpperCase();
        if (!EDITABLES.contains(k)) {
            throw new NoEncontradoException("Ese parámetro no se puede cambiar desde la app.");
        }
        String valor = req.valor().trim();
        validar(k, valor);
        String anterior = jdbc.queryForList("SELECT valor FROM parametro_sistema WHERE clave = ?", String.class, k)
                .stream().findFirst().orElse(null);
        jdbc.update("""
                INSERT INTO parametro_sistema (clave, valor) VALUES (?, ?)
                ON DUPLICATE KEY UPDATE valor = VALUES(valor)""", k, valor);
        bitacora.registrar(sesion.actual().id(), "CAMBIAR_PARAMETRO", "parametro_sistema", null,
                Map.of("clave", k, "anterior", String.valueOf(anterior), "nuevo", valor));
        return jdbc.queryForMap("SELECT clave, valor, descripcion FROM parametro_sistema WHERE clave = ?", k);
    }

    private static void validar(String clave, String valor) {
        try {
            switch (clave) {
                case "TASA_CLIENTE_DEFAULT" -> {
                    BigDecimal t = new BigDecimal(valor);
                    if (t.signum() <= 0 || t.compareTo(BigDecimal.ONE) >= 0)
                        throw new ReglaNegocioException("La tasa debe estar entre 0 y 1 (0.15 = 15 %).");
                }
                case "MAX_DIAS_PRIMER_COBRO" -> {
                    int d = Integer.parseInt(valor);
                    if (d < 28 || d > 90) throw new ReglaNegocioException("Use entre 28 y 90 días.");
                }
                case "JWT_EXPIRACION_HORAS" -> {
                    int h = Integer.parseInt(valor);
                    if (h < 1 || h > 720) throw new ReglaNegocioException("Use entre 1 y 720 horas.");
                }
                case "TASA_MORA_FACTOR" -> {
                    BigDecimal f = new BigDecimal(valor);
                    if (f.signum() < 0 || f.compareTo(BigDecimal.valueOf(3)) > 0 || f.scale() > 4)
                        throw new ReglaNegocioException("Use un factor entre 0 y 3, con hasta 4 decimales (1 = mora igual a la tasa).");
                }
                case "EMPRESA_NOMBRE" -> {
                    if (valor.isBlank()) throw new ReglaNegocioException("El nombre no puede quedar vacío.");
                }
                default -> { }
            }
        } catch (NumberFormatException e) {
            throw new ReglaNegocioException("El valor debe ser un número.");
        }
    }

    private static int parseInt(String s) {
        try {
            return s == null ? 0 : Integer.parseInt(s.trim());
        } catch (NumberFormatException e) {
            return 0;
        }
    }
}
