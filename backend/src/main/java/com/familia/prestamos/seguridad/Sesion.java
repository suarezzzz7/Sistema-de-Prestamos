package com.familia.prestamos.seguridad;

import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.stereotype.Component;

/** Acceso al usuario autenticado de la solicitud actual. */
@Component
public class Sesion {

    public UsuarioActual actual() {
        Authentication auth = SecurityContextHolder.getContext().getAuthentication();
        if (auth == null || !(auth.getPrincipal() instanceof Jwt jwt)) {
            throw new IllegalStateException("No hay un usuario autenticado.");
        }
        return desdeJwt(jwt);
    }

    public static UsuarioActual desdeJwt(Jwt jwt) {
        Boolean cambiar = jwt.getClaim(TokenService.CLAIM_CAMBIAR_PASSWORD);
        return new UsuarioActual(Long.parseLong(jwt.getSubject()),
                jwt.getClaimAsString(TokenService.CLAIM_CODIGO),
                jwt.getClaimAsString(TokenService.CLAIM_ROL),
                Boolean.TRUE.equals(cambiar));
    }
}
