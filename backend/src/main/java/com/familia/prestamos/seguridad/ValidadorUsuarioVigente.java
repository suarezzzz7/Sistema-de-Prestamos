package com.familia.prestamos.seguridad;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.oauth2.core.OAuth2Error;
import org.springframework.security.oauth2.core.OAuth2TokenValidator;
import org.springframework.security.oauth2.core.OAuth2TokenValidatorResult;
import org.springframework.security.oauth2.jwt.Jwt;

import java.sql.Timestamp;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Map;

/**
 * Rechaza el token si el usuario ya no está activo o si se emitió antes de usuario.token_valido_desde
 * (la base lo mueve al cambiar la contraseña o al desactivar al usuario: así se "cierra sesión" en todos lados).
 */
public class ValidadorUsuarioVigente implements OAuth2TokenValidator<Jwt> {

    private final JdbcTemplate jdbc;

    public ValidadorUsuarioVigente(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @Override
    public OAuth2TokenValidatorResult validate(Jwt jwt) {
        long id;
        try {
            id = Long.parseLong(jwt.getSubject());
        } catch (RuntimeException e) {
            return fallo("Token sin usuario.");
        }
        List<Map<String, Object>> filas = jdbc.queryForList(
                "SELECT activo, token_valido_desde FROM usuario WHERE id_usuario = ?", id);
        if (filas.isEmpty() || !Boolean.TRUE.equals(filas.getFirst().get("activo"))) {
            return fallo("El usuario no existe o está desactivado.");
        }
        Object desde = filas.getFirst().get("token_valido_desde");
        Instant emitido = jwt.getIssuedAt();
        if (desde != null && emitido != null) {
            Instant limite = toInstant(desde).truncatedTo(ChronoUnit.SECONDS);
            if (emitido.isBefore(limite)) {
                return fallo("La sesión se cerró (cambio de contraseña o de permisos). Ingrese de nuevo.");
            }
        }
        return OAuth2TokenValidatorResult.success();
    }

    private static Instant toInstant(Object valor) {
        if (valor instanceof Timestamp ts) return ts.toInstant();
        if (valor instanceof java.time.LocalDateTime ldt) return Timestamp.valueOf(ldt).toInstant();
        return Instant.parse(valor.toString());
    }

    private static OAuth2TokenValidatorResult fallo(String mensaje) {
        return OAuth2TokenValidatorResult.failure(new OAuth2Error("invalid_token", mensaje, null));
    }
}
