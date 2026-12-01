package com.familia.prestamos.usuario;

import com.familia.prestamos.auth.AuthService;
import com.familia.prestamos.common.Bitacora;
import com.familia.prestamos.common.NoEncontradoException;
import com.familia.prestamos.common.ReglaNegocioException;
import com.familia.prestamos.seguridad.UsuarioActual;
import com.familia.prestamos.usuario.UsuarioDtos.*;
import org.springframework.jdbc.core.DataClassRowMapper;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.support.GeneratedKeyHolder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.security.SecureRandom;
import java.sql.PreparedStatement;
import java.sql.Statement;
import java.sql.Timestamp;
import java.time.Instant;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

@Service
public class UsuarioService {

    private static final String SELECT = """
            SELECT u.id_usuario, u.codigo, u.nombres, u.apellidos, u.email, u.telefono, r.codigo AS rol,
                   u.tasa_default, u.color, u.activo, u.debe_cambiar_password, u.ultimo_acceso
              FROM usuario u JOIN rol r ON r.id_rol = u.id_rol""";
    private static final DataClassRowMapper<Usuario> MAPPER = new DataClassRowMapper<>(Usuario.class);

    private final JdbcTemplate jdbc;
    private final PasswordEncoder encoder;
    private final Bitacora bitacora;
    private final SecureRandom random = new SecureRandom();

    public UsuarioService(JdbcTemplate jdbc, PasswordEncoder encoder, Bitacora bitacora) {
        this.jdbc = jdbc;
        this.encoder = encoder;
        this.bitacora = bitacora;
    }

    public List<Usuario> listar(boolean soloActivos) {
        return jdbc.query(SELECT + (soloActivos ? " WHERE u.activo" : "") + " ORDER BY u.id_usuario", MAPPER);
    }

    public Usuario obtener(long id) {
        return jdbc.query(SELECT + " WHERE u.id_usuario = ?", MAPPER, id).stream().findFirst()
                .orElseThrow(() -> new NoEncontradoException("Usuario no encontrado."));
    }

    @Transactional
    public PasswordTemporal crear(CrearUsuarioRequest r, long idAdmin) {
        String temporal = generarTemporal();
        GeneratedKeyHolder kh = new GeneratedKeyHolder();
        jdbc.update(con -> {
            PreparedStatement ps = con.prepareStatement("""
                    INSERT INTO usuario (id_rol, codigo, nombres, apellidos, email, password_hash, telefono, tasa_default, color)
                    VALUES ((SELECT id_rol FROM rol WHERE codigo = ?), ?, ?, ?, ?, ?, ?, ?, ?)""",
                    Statement.RETURN_GENERATED_KEYS);
            ps.setString(1, r.rol());
            ps.setString(2, r.codigo().trim().toUpperCase());
            ps.setString(3, r.nombres().trim());
            ps.setString(4, r.apellidos().trim());
            ps.setString(5, r.email().trim().toLowerCase());
            ps.setString(6, encoder.encode(temporal));
            ps.setString(7, vacioANull(r.telefono()));
            ps.setBigDecimal(8, r.tasaDefault());
            ps.setString(9, vacioANull(r.color()));
            return ps;
        }, kh);
        long id = kh.getKey().longValue();
        bitacora.registrar(idAdmin, "CREAR_USUARIO", "usuario", id, Map.of("codigo", r.codigo(), "rol", r.rol()));
        return new PasswordTemporal(id, temporal);
    }

    @Transactional
    public Usuario actualizar(long id, ActualizarUsuarioRequest r, long idAdmin) {
        Usuario actual = obtener(id);
        if (id == idAdmin && !"ADMINISTRADOR".equals(r.rol())) {
            throw new ReglaNegocioException("No puede quitarse a sí mismo el rol de administrador.");
        }
        jdbc.update("""
                UPDATE usuario SET nombres = ?, apellidos = ?, telefono = ?, id_rol = (SELECT id_rol FROM rol WHERE codigo = ?),
                       tasa_default = ?, color = ? WHERE id_usuario = ?""",
                r.nombres().trim(), r.apellidos().trim(), vacioANull(r.telefono()), r.rol(), r.tasaDefault(),
                vacioANull(r.color()), id);
        if (!actual.rol().equals(r.rol())) {
            invalidarTokens(id);   // el rol viaja en el token
        }
        bitacora.registrar(idAdmin, "EDITAR_USUARIO", "usuario", id, Map.of(
                "rol_anterior", actual.rol(), "rol", r.rol(),
                "tasa_anterior", actual.tasaDefault(), "tasa", r.tasaDefault()));
        return obtener(id);
    }

    public Usuario actualizarPerfil(UsuarioActual yo, PerfilRequest r) {
        long id = yo.id();
        if (r.nombres() != null && r.nombres().isBlank()) {
            throw new ReglaNegocioException("El nombre no puede quedar vacío.");
        }
        Usuario antes = obtener(id);
        // La tasa por defecto es la que se propone cuando entra como socio: si cada uno pudiera subírsela,
        // los préstamos nuevos de los demás le pagarían más sin que lo noten. Solo la cambia el administrador.
        if (r.tasaDefault() != null && r.tasaDefault().compareTo(antes.tasaDefault()) != 0 && !yo.esAdmin()) {
            throw new ReglaNegocioException("Su tasa por defecto la cambia el administrador.");
        }
        jdbc.update("""
                UPDATE usuario SET nombres = COALESCE(?, nombres), apellidos = COALESCE(?, apellidos),
                       telefono = ?, color = COALESCE(?, color), tasa_default = COALESCE(?, tasa_default)
                 WHERE id_usuario = ?""",
                vacioANull(r.nombres()), vacioANull(r.apellidos()), vacioANull(r.telefono()), vacioANull(r.color()),
                r.tasaDefault(), id);
        Map<String, Object> d = new HashMap<>();
        if (r.tasaDefault() != null && r.tasaDefault().compareTo(antes.tasaDefault()) != 0) {
            d.put("tasa_anterior", antes.tasaDefault());
            d.put("tasa", r.tasaDefault());
        }
        bitacora.registrar(id, "EDITAR_PERFIL", "usuario", id, d);
        return obtener(id);
    }

    @Transactional
    public Usuario cambiarActivo(long id, boolean activo, long idAdmin) {
        obtener(id);
        if (id == idAdmin && !activo) {
            throw new ReglaNegocioException("No puede desactivarse a sí mismo.");
        }
        jdbc.update("UPDATE usuario SET activo = ? WHERE id_usuario = ?", activo, id);
        if (!activo) invalidarTokens(id);
        bitacora.registrar(idAdmin, activo ? "ACTIVAR_USUARIO" : "DESACTIVAR_USUARIO", "usuario", id, null);
        return obtener(id);
    }

    @Transactional
    public PasswordTemporal restablecerPassword(long id, long idAdmin) {
        obtener(id);
        String temporal = generarTemporal();
        jdbc.update("""
                UPDATE usuario SET password_hash = ?, debe_cambiar_password = TRUE, intentos_fallidos = 0,
                       bloqueado_hasta = NULL, token_valido_desde = ? WHERE id_usuario = ?""",
                encoder.encode(temporal), Timestamp.from(Instant.now()), id);
        bitacora.registrar(idAdmin, "RESTABLECER_PASSWORD", "usuario", id, null);
        return new PasswordTemporal(id, temporal);
    }

    private void invalidarTokens(long id) {
        jdbc.update("UPDATE usuario SET token_valido_desde = ? WHERE id_usuario = ?", Timestamp.from(Instant.now()), id);
    }

    private String generarTemporal() {
        String letras = "abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ";
        StringBuilder sb = new StringBuilder("Tmp.");
        for (int i = 0; i < 6; i++) sb.append(letras.charAt(random.nextInt(letras.length())));
        sb.append(100 + random.nextInt(900));
        String s = sb.toString();
        AuthService.validarFortaleza(s);
        return s;
    }

    private static String vacioANull(String s) {
        return s == null || s.isBlank() ? null : s.trim();
    }
}
