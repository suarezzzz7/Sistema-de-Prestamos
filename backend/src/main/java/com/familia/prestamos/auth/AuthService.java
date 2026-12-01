package com.familia.prestamos.auth;

import com.familia.prestamos.auth.AuthDtos.LoginResponse;
import com.familia.prestamos.auth.AuthDtos.UsuarioSesion;
import com.familia.prestamos.common.Bitacora;
import com.familia.prestamos.common.ReglaNegocioException;
import com.familia.prestamos.config.AppProperties;
import com.familia.prestamos.seguridad.TokenService;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

import java.sql.Timestamp;
import java.time.LocalDateTime;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

@Service
public class AuthService {

    private static final String CREDENCIALES = "Correo o contraseña incorrectos.";

    private final JdbcTemplate jdbc;
    private final PasswordEncoder encoder;
    private final TokenService tokens;
    private final AppProperties props;
    private final Bitacora bitacora;

    /** Fallos por IP en la ventana actual de 15 minutos: IP -> [inicio de la ventana (ms), fallos]. */
    private final Map<String, long[]> fallosPorIp = new ConcurrentHashMap<>();
    private static final long VENTANA_MS = 15 * 60 * 1000L;

    /**
     * v2.4: bloqueo por (usuario + IP), en memoria. Antes 5 fallos bloqueaban la cuenta desde cualquier
     * lugar, así que un extraño podía dejar sin entrar a un familiar con solo escribir mal su correo.
     * Ahora solo se bloquea ese usuario desde ESA IP, con espera progresiva: 1, 2, 4, 8 y 15 minutos.
     * Clave "usuario|ip" -> [fallos seguidos, bloqueos aplicados, bloqueado hasta (ms), último fallo (ms)].
     */
    private final Map<String, long[]> fallosPorUsuarioIp = new ConcurrentHashMap<>();
    static final long ESPERA_MAX_MS = 15 * 60 * 1000L;
    /** Si pasa este tiempo sin fallar, se olvida el historial de ese usuario+IP. */
    private static final long OLVIDO_MS = 60 * 60 * 1000L;

    public AuthService(JdbcTemplate jdbc, PasswordEncoder encoder, TokenService tokens, AppProperties props,
                       Bitacora bitacora) {
        this.jdbc = jdbc;
        this.encoder = encoder;
        this.tokens = tokens;
        this.props = props;
        this.bitacora = bitacora;
    }

    public LoginResponse login(String email, String password) {
        String ip = Bitacora.ipActual();
        if (ipBloqueada(ip)) {
            throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS,
                    "Demasiados intentos fallidos desde este equipo. Espere 15 minutos.");
        }
        String correo = email.trim().toLowerCase();
        String clave = correo + "|" + ip;
        long espera = esperaRestante(clave);
        if (espera > 0) {
            long min = Math.max(1, (espera + 59_999) / 60_000);
            throw new ResponseStatusException(HttpStatus.TOO_MANY_REQUESTS,
                    "Demasiados intentos fallidos con este usuario desde este equipo. Espere "
                            + (min == 1 ? "1 minuto." : min + " minutos."));
        }
        try {
            LoginResponse r = validarCredenciales(email, password);
            fallosPorUsuarioIp.remove(clave);
            bitacora.registrar(r.usuario().idUsuario(), "LOGIN", "usuario", r.usuario().idUsuario(), null);
            return r;
        } catch (ResponseStatusException e) {
            if (e.getStatusCode().value() == 401) {
                sumarFallo(ip);
                Long bloqueo = sumarFalloUsuario(clave);
                bitacora.registrar(null, "LOGIN_FALLIDO", "usuario", null, Map.of("email", correo));
                if (bloqueo != null) {
                    Long id = jdbc.queryForList("SELECT id_usuario FROM usuario WHERE email = ?", Long.class, correo)
                            .stream().findFirst().orElse(null);
                    if (id != null) {
                        bitacora.registrar(id, "USUARIO_BLOQUEADO", "usuario", id,
                                Map.of("minutos", bloqueo / 60_000, "ip", String.valueOf(ip)));
                    }
                }
            }
            throw e;
        }
    }

    /** Milisegundos que faltan para que ese usuario pueda volver a intentar desde esa IP (0 = puede). */
    long esperaRestante(String clave) {
        long[] v = fallosPorUsuarioIp.get(clave);
        return v == null ? 0 : Math.max(0, v[2] - System.currentTimeMillis());
    }

    /** Suma un fallo; si llega al máximo, bloquea (1, 2, 4, 8, 15 min) y devuelve la espera en ms. */
    Long sumarFalloUsuario(String clave) {
        long ahora = System.currentTimeMillis();
        int max = Math.max(1, props.seguridad().maxIntentosFallidos());
        long[] nuevo = fallosPorUsuarioIp.compute(clave, (k, v) -> {
            long[] x = v == null || ahora - v[3] > OLVIDO_MS ? new long[]{0, 0, 0, 0} : v.clone();
            x[0]++;
            x[3] = ahora;
            if (x[0] >= max) {
                long espera = Math.min(ESPERA_MAX_MS, 60_000L << Math.min(x[1], 10));
                x[1]++;
                x[0] = 0;
                x[2] = ahora + espera;
            }
            return x;
        });
        if (fallosPorUsuarioIp.size() > 10_000) {   // tope de memoria: se quitan los ya vencidos
            fallosPorUsuarioIp.entrySet().removeIf(en -> en.getValue()[2] < ahora && ahora - en.getValue()[3] > VENTANA_MS);
        }
        return nuevo[0] == 0 && nuevo[2] > ahora ? nuevo[2] - ahora : null;
    }

    private boolean ipBloqueada(String ip) {
        if (ip == null) return false;
        long[] v = fallosPorIp.get(ip);
        return v != null && System.currentTimeMillis() - v[0] < VENTANA_MS && v[1] >= props.seguridad().maxFallosPorIp();
    }

    private void sumarFallo(String ip) {
        if (ip == null) return;
        long ahora = System.currentTimeMillis();
        fallosPorIp.compute(ip, (k, v) -> v == null || ahora - v[0] >= VENTANA_MS ? new long[]{ahora, 1} : new long[]{v[0], v[1] + 1});
        if (fallosPorIp.size() > 10_000) fallosPorIp.clear();   // tope de memoria
    }

    private LoginResponse validarCredenciales(String email, String password) {
        List<Map<String, Object>> filas = jdbc.queryForList("""
                SELECT u.id_usuario, u.password_hash, u.activo, u.intentos_fallidos, u.bloqueado_hasta
                  FROM usuario u WHERE u.email = ?""", email.trim().toLowerCase());
        if (filas.isEmpty()) {
            encoder.matches(password, "$2a$10$7EqJtq98hPqEX7fNZaFWoOhi5BWX4Z1j3r0nRZ0n1Hc5uY2FfGZ8K"); // tiempo constante
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, CREDENCIALES);
        }
        Map<String, Object> u = filas.getFirst();
        long id = ((Number) u.get("id_usuario")).longValue();
        if (!Boolean.TRUE.equals(u.get("activo"))) {
            encoder.matches(password, (String) u.get("password_hash"));
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, CREDENCIALES);   // mismo mensaje: no revela si existe
        }
        // v2.4: el bloqueo ya no se guarda en la cuenta (usuario.bloqueado_hasta) sino por usuario+IP en memoria.
        if (!encoder.matches(password, (String) u.get("password_hash"))) {
            jdbc.update("UPDATE usuario SET intentos_fallidos = LEAST(intentos_fallidos + 1, 255) WHERE id_usuario = ?", id);
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, CREDENCIALES);
        }
        jdbc.update("UPDATE usuario SET intentos_fallidos = 0, bloqueado_hasta = NULL, ultimo_acceso = NOW() WHERE id_usuario = ?", id);
        return emitirPara(id);
    }

    /** Cambia la contraseña, invalida los tokens anteriores y devuelve uno nuevo. */
    public LoginResponse cambiarPassword(long idUsuario, String actual, String nueva) {
        String hash = jdbc.queryForObject("SELECT password_hash FROM usuario WHERE id_usuario = ?", String.class, idUsuario);
        if (!encoder.matches(actual, hash)) {
            throw new ReglaNegocioException("La contraseña actual no es correcta.");
        }
        validarFortaleza(nueva);
        if (encoder.matches(nueva, hash)) {
            throw new ReglaNegocioException("La nueva contraseña debe ser distinta de la actual.");
        }
        jdbc.update("""
                UPDATE usuario SET password_hash = ?, debe_cambiar_password = FALSE, token_valido_desde = ?
                 WHERE id_usuario = ?""", encoder.encode(nueva), Timestamp.from(java.time.Instant.now()), idUsuario);
        bitacora.registrar(idUsuario, "CAMBIAR_PASSWORD", "usuario", idUsuario, null);
        return emitirPara(idUsuario);
    }

    /** Cierra la sesión en todos los dispositivos: los tokens emitidos hasta ahora dejan de valer. */
    public void cerrarSesiones(long idUsuario) {
        jdbc.update("UPDATE usuario SET token_valido_desde = ? WHERE id_usuario = ?",
                Timestamp.from(java.time.Instant.now()), idUsuario);
        bitacora.registrar(idUsuario, "CERRAR_SESIONES", "usuario", idUsuario, null);
    }

    public UsuarioSesion perfil(long idUsuario) {
        return jdbc.queryForObject("""
                SELECT u.id_usuario, u.codigo, u.nombres, u.apellidos, u.email, r.codigo AS rol, u.color,
                       u.tasa_default, u.debe_cambiar_password
                  FROM usuario u JOIN rol r ON r.id_rol = u.id_rol WHERE u.id_usuario = ?""",
                (rs, i) -> new UsuarioSesion(rs.getLong("id_usuario"), rs.getString("codigo"), rs.getString("nombres"),
                        rs.getString("apellidos"), rs.getString("email"), rs.getString("rol"), rs.getString("color"),
                        rs.getBigDecimal("tasa_default"), rs.getBoolean("debe_cambiar_password")),
                idUsuario);
    }

    public static void validarFortaleza(String password) {
        if (password == null || password.length() < 8 || !password.matches(".*[A-Za-zÁÉÍÓÚáéíóúÑñ].*")
                || !password.matches(".*\\d.*")) {
            throw new ReglaNegocioException("La contraseña debe tener al menos 8 caracteres, con letras y números.");
        }
    }

    private LoginResponse emitirPara(long idUsuario) {
        UsuarioSesion u = perfil(idUsuario);
        TokenService.TokenEmitido t = tokens.emitir(u.idUsuario(), u.codigo(), u.rol(), u.debeCambiarPassword());
        return new LoginResponse(t.token(), "Bearer", t.expira(), u);
    }

    private static LocalDateTime aFecha(Object v) {
        if (v == null) return null;
        if (v instanceof LocalDateTime l) return l;
        if (v instanceof Timestamp t) return t.toLocalDateTime();
        return LocalDateTime.parse(v.toString().replace(' ', 'T'));
    }
}
