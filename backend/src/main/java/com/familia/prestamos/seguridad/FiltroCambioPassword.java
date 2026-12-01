package com.familia.prestamos.seguridad;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;

/** Mientras el usuario tenga la contraseña temporal, solo puede usar /api/auth/** (cambiarla). */
public class FiltroCambioPassword extends OncePerRequestFilter {

    @Override
    protected void doFilterInternal(HttpServletRequest req, HttpServletResponse res, FilterChain chain)
            throws ServletException, IOException {
        Authentication auth = SecurityContextHolder.getContext().getAuthentication();
        if (auth != null && auth.getPrincipal() instanceof Jwt jwt
                && Sesion.desdeJwt(jwt).debeCambiarPassword()
                && !req.getRequestURI().startsWith("/api/auth/")) {
            res.setStatus(HttpServletResponse.SC_FORBIDDEN);
            res.setContentType("application/json;charset=UTF-8");
            res.getWriter().write("{\"estado\":403,\"error\":\"Forbidden\",\"codigo\":\"DEBE_CAMBIAR_PASSWORD\","
                    + "\"mensaje\":\"Debe cambiar su contraseña temporal antes de continuar.\"}");
            return;
        }
        chain.doFilter(req, res);
    }
}
