package com.familia.prestamos.salud;

import com.familia.prestamos.config.AppProperties;
import com.familia.prestamos.devengo.DevengoService;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.HashMap;
import java.util.Map;

/**
 * Chequeo de salud PÚBLICO (sin token) para un monitor externo como UptimeRobot (v2.4).
 * No devuelve datos de préstamos ni de personas: solo si la base responde y si el cálculo diario de
 * intereses (devengo) corrió en el último día. Responde 200 si todo está bien y 503 si algo falla,
 * para que el monitor avise.
 */
@RestController
public class SaludController {

    public record Salud(String estado, String base, String devengo, String ultimoDevengo) {}

    private final JdbcTemplate jdbc;
    private final AppProperties props;

    public SaludController(JdbcTemplate jdbc, AppProperties props) {
        this.jdbc = jdbc;
        this.props = props;
    }

    @GetMapping("/api/salud")
    public ResponseEntity<Salud> salud() {
        String base = "ok";
        String devengo = "sin datos";
        String ultimo = null;
        try {
            Map<String, String> p = new HashMap<>();
            jdbc.query("""
                    SELECT clave, valor FROM parametro_sistema
                     WHERE clave IN ('DEVENGO_ULTIMA_EJECUCION', 'DEVENGO_ULTIMOS_ERRORES')""",
                    rs -> { p.put(rs.getString(1), rs.getString(2)); });
            ultimo = p.get("DEVENGO_ULTIMA_EJECUCION");
            boolean errores = p.get("DEVENGO_ULTIMOS_ERRORES") != null && !"0".equals(p.get("DEVENGO_ULTIMOS_ERRORES").trim());
            devengo = DevengoService.atrasado(ultimo, props.zona()) ? "atrasado" : errores ? "con errores" : "ok";
        } catch (RuntimeException e) {
            base = "error";
        }
        boolean ok = "ok".equals(base) && "ok".equals(devengo);
        return ResponseEntity.status(ok ? HttpStatus.OK : HttpStatus.SERVICE_UNAVAILABLE)
                .cacheControl(CacheControl.noStore())
                .body(new Salud(ok ? "ok" : "error", base, devengo, ultimo));
    }
}
