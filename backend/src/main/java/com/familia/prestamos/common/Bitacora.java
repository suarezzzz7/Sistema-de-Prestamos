package com.familia.prestamos.common;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;
import org.springframework.web.context.request.RequestContextHolder;
import org.springframework.web.context.request.ServletRequestAttributes;
import tools.jackson.databind.json.JsonMapper;

import java.util.Map;

/**
 * Registra en log_auditoria lo que hace el backend fuera de los procedimientos (inicios de sesión,
 * altas, ediciones, documentos generados...). Los procedimientos sp_* ya escriben su propia bitácora.
 * Si falla, solo se anota en el log del servidor: nunca bloquea la operación del usuario.
 */
@Component
public class Bitacora {

    private static final Logger log = LoggerFactory.getLogger(Bitacora.class);
    private static final JsonMapper JSON = JsonMapper.builder().build();

    private final JdbcTemplate jdbc;

    public Bitacora(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public void registrar(Long idUsuario, String accion, String entidad, Long idEntidad, Map<String, ?> detalle) {
        try {
            String json = detalle == null || detalle.isEmpty() ? null : JSON.writeValueAsString(detalle);
            jdbc.update("""
                    INSERT INTO log_auditoria (id_usuario, accion, entidad, id_entidad, detalle_json, ip_origen)
                    VALUES (?, ?, ?, ?, ?, ?)""", idUsuario, accion, entidad, idEntidad, json, ipActual());
        } catch (RuntimeException e) {
            log.warn("No se pudo registrar en la bitácora {} {} {}: {}", accion, entidad, idEntidad, e.getMessage());
        }
    }

    /**
     * IP del cliente. X-Forwarded-For solo se acepta si la conexión llega desde la misma PC
     * (un proxy local como Tailscale o Caddy); si no, cualquiera podría inventarla.
     * En el servidor (Docker) Caddy llega desde la red interna 172.x: con
     * PRESTAMOS_PROXY_CONFIABLE=red-privada también se acepta desde direcciones privadas.
     * Solo es seguro si el puerto 8080 del backend no está publicado a internet (docker-compose no lo publica).
     */
    public static String ipActual() {
        if (RequestContextHolder.getRequestAttributes() instanceof ServletRequestAttributes attrs) {
            var req = attrs.getRequest();
            String remota = req.getRemoteAddr();
            String ip = remota;
            String fwd = req.getHeader("X-Forwarded-For");
            if (fwd != null && !fwd.isBlank() && esLocal(remota)) {
                ip = fwd.split(",")[0].trim();
            }
            return ip != null && ip.length() > 45 ? ip.substring(0, 45) : ip;
        }
        return null;
    }

    private static final boolean CONFIAR_RED_PRIVADA =
            "red-privada".equalsIgnoreCase(System.getenv().getOrDefault("PRESTAMOS_PROXY_CONFIABLE", "").trim());

    private static boolean esLocal(String ip) {
        if (ip == null) return false;
        if (ip.startsWith("127.") || ip.equals("0:0:0:0:0:0:0:1") || ip.equals("::1")) return true;
        return CONFIAR_RED_PRIVADA && esPrivada(ip);
    }

    /** 10.x, 172.16-31.x y 192.168.x (solo direcciones IPv4 literales, sin consultar DNS). */
    private static boolean esPrivada(String ip) {
        String[] p = ip.split("\\.");
        if (p.length != 4) return false;
        try {
            int a = Integer.parseInt(p[0]), b = Integer.parseInt(p[1]);
            return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
        } catch (NumberFormatException e) {
            return false;
        }
    }
}
