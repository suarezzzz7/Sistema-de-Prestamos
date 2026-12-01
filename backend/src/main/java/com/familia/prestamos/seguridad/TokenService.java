package com.familia.prestamos.seguridad;

import com.familia.prestamos.config.AppProperties;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.oauth2.jose.jws.MacAlgorithm;
import org.springframework.security.oauth2.jwt.JwsHeader;
import org.springframework.security.oauth2.jwt.JwtClaimsSet;
import org.springframework.security.oauth2.jwt.JwtEncoder;
import org.springframework.security.oauth2.jwt.JwtEncoderParameters;
import org.springframework.stereotype.Service;

import java.time.Instant;
import java.time.temporal.ChronoUnit;

/** Emite los JWT (HS256). La duración sale del parámetro JWT_EXPIRACION_HORAS de la base. */
@Service
public class TokenService {

    public static final String EMISOR = "prestamos-familiar";
    public static final String CLAIM_CODIGO = "codigo";
    public static final String CLAIM_ROL = "rol";
    public static final String CLAIM_CAMBIAR_PASSWORD = "cambiarPassword";

    private final JwtEncoder encoder;
    private final JdbcTemplate jdbc;

    public TokenService(JwtEncoder encoder, JdbcTemplate jdbc, AppProperties props) {
        this.encoder = encoder;
        this.jdbc = jdbc;
    }

    public record TokenEmitido(String token, Instant expira) {}

    public TokenEmitido emitir(long idUsuario, String codigo, String rol, boolean debeCambiarPassword) {
        Instant ahora = Instant.now().truncatedTo(ChronoUnit.SECONDS);
        Instant expira = ahora.plus(horasExpiracion(), ChronoUnit.HOURS);
        JwtClaimsSet claims = JwtClaimsSet.builder()
                .issuer(EMISOR)
                .subject(String.valueOf(idUsuario))
                .issuedAt(ahora)
                .expiresAt(expira)
                .claim(CLAIM_CODIGO, codigo)
                .claim(CLAIM_ROL, rol)
                .claim(CLAIM_CAMBIAR_PASSWORD, debeCambiarPassword)
                .build();
        JwsHeader header = JwsHeader.with(MacAlgorithm.HS256).build();
        String token = encoder.encode(JwtEncoderParameters.from(header, claims)).getTokenValue();
        return new TokenEmitido(token, expira);
    }

    private long horasExpiracion() {
        try {
            String valor = jdbc.queryForObject(
                    "SELECT valor FROM parametro_sistema WHERE clave = 'JWT_EXPIRACION_HORAS'", String.class);
            long horas = Long.parseLong(valor.trim());
            return horas > 0 ? horas : 24;
        } catch (RuntimeException e) {
            return 24;
        }
    }
}
