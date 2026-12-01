package com.familia.prestamos.cliente;

import com.familia.prestamos.cliente.ClienteDtos.Cliente;
import com.familia.prestamos.cliente.ClienteDtos.ClienteRequest;
import com.familia.prestamos.common.Bitacora;
import com.familia.prestamos.common.NoEncontradoException;
import com.familia.prestamos.common.ProhibidoException;
import com.familia.prestamos.common.ReglaNegocioException;
import com.familia.prestamos.seguridad.UsuarioActual;
import org.springframework.jdbc.core.DataClassRowMapper;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.support.GeneratedKeyHolder;
import org.springframework.stereotype.Service;

import java.sql.PreparedStatement;
import java.sql.Statement;
import java.sql.Types;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/** Los clientes son de la familia (decisión F.6): todos los ven, cada préstamo tiene su titular. */
@Service
public class ClienteService {

    private static final String SELECT = """
            SELECT c.id_cliente, c.dni, c.nombres, c.apellidos, c.apodo, c.id_cliente_referente,
                   COALESCE(r.apodo, CONCAT(r.nombres, ' ', COALESCE(r.apellidos, ''))) AS referente,
                   c.telefono, c.direccion, c.observaciones, c.activo, c.id_usuario_registro,
                   u.codigo AS registrado_por, c.fecha_registro,
                   (SELECT COUNT(*) FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
                     WHERE p.id_cliente = c.id_cliente AND e.codigo = 'ACTIVO') AS prestamos_activos,
                   COALESCE((SELECT SUM(fn_capital_pendiente(p.id_prestamo)) FROM prestamo p
                              JOIN estado_prestamo e ON e.id_estado = p.id_estado
                             WHERE p.id_cliente = c.id_cliente AND e.codigo = 'ACTIVO'), 0) AS capital_pendiente_total
              FROM cliente c
              JOIN usuario u ON u.id_usuario = c.id_usuario_registro
              LEFT JOIN cliente r ON r.id_cliente = c.id_cliente_referente""";
    private static final DataClassRowMapper<Cliente> MAPPER = new DataClassRowMapper<>(Cliente.class);

    private final JdbcTemplate jdbc;
    private final Bitacora bitacora;

    public ClienteService(JdbcTemplate jdbc, Bitacora bitacora) {
        this.jdbc = jdbc;
        this.bitacora = bitacora;
    }

    public List<Cliente> buscar(String q, boolean incluirInactivos) {
        StringBuilder sql = new StringBuilder(SELECT).append(" WHERE 1 = 1");
        List<Object> args = new ArrayList<>();
        if (!incluirInactivos) sql.append(" AND c.activo");
        if (q != null && !q.isBlank()) {
            sql.append(" AND (c.nombres LIKE ? OR c.apellidos LIKE ? OR c.apodo LIKE ? OR c.dni LIKE ? OR c.telefono LIKE ?)");
            String like = "%" + q.trim() + "%";
            for (int i = 0; i < 5; i++) args.add(like);
        }
        sql.append(" ORDER BY c.nombres, c.apellidos");
        return jdbc.query(sql.toString(), MAPPER, args.toArray());
    }

    public Cliente obtener(long id) {
        return jdbc.query(SELECT + " WHERE c.id_cliente = ?", MAPPER, id).stream().findFirst()
                .orElseThrow(() -> new NoEncontradoException("Cliente no encontrado."));
    }

    public Cliente crear(ClienteRequest r, UsuarioActual yo) {
        validarReferente(r.idClienteReferente(), null);
        GeneratedKeyHolder kh = new GeneratedKeyHolder();
        jdbc.update(con -> {
            PreparedStatement ps = con.prepareStatement("""
                    INSERT INTO cliente (dni, nombres, apellidos, apodo, id_cliente_referente, telefono, direccion,
                                         observaciones, id_usuario_registro)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)""", Statement.RETURN_GENERATED_KEYS);
            llenar(ps, r);
            ps.setLong(9, yo.id());
            return ps;
        }, kh);
        long id = kh.getKey().longValue();
        bitacora.registrar(yo.id(), "CREAR_CLIENTE", "cliente", id, Map.of("nombres", r.nombres().trim()));
        return obtener(id);
    }

    public Cliente actualizar(long id, ClienteRequest r, UsuarioActual yo) {
        Cliente antes = obtener(id);
        exigirEditar(antes, yo);
        validarReferente(r.idClienteReferente(), id);
        jdbc.update(con -> {
            PreparedStatement ps = con.prepareStatement("""
                    UPDATE cliente SET dni = ?, nombres = ?, apellidos = ?, apodo = ?, id_cliente_referente = ?,
                           telefono = ?, direccion = ?, observaciones = ? WHERE id_cliente = ?""");
            llenar(ps, r);
            ps.setLong(9, id);
            return ps;
        });
        Cliente despues = obtener(id);
        bitacora.registrar(yo.id(), "EDITAR_CLIENTE", "cliente", id, cambios(antes, despues));
        return despues;
    }

    public Cliente cambiarActivo(long id, boolean activo, UsuarioActual yo) {
        Cliente c = obtener(id);
        exigirEditar(c, yo);
        if (!activo && c.prestamosActivos() > 0) {
            throw new ReglaNegocioException("El cliente tiene préstamos activos: no se puede desactivar.");
        }
        jdbc.update("UPDATE cliente SET activo = ? WHERE id_cliente = ?", activo, id);
        bitacora.registrar(yo.id(), activo ? "ACTIVAR_CLIENTE" : "DESACTIVAR_CLIENTE", "cliente", id, null);
        return obtener(id);
    }

    /** Puede editar un cliente quien lo registró, quien le prestó (es titular de un préstamo suyo) o el administrador. */
    public boolean puedeEditar(Cliente c, UsuarioActual yo) {
        if (yo.esAdmin() || c.idUsuarioRegistro() == yo.id()) return true;
        Integer n = jdbc.queryForObject("SELECT COUNT(*) FROM prestamo WHERE id_cliente = ? AND id_titular = ?",
                Integer.class, c.idCliente(), yo.id());
        return n != null && n > 0;
    }

    private void exigirEditar(Cliente c, UsuarioActual yo) {
        if (!puedeEditar(c, yo)) {
            throw new ProhibidoException("Solo quien registró al cliente, quien le prestó o el administrador pueden cambiar sus datos.");
        }
    }

    private static Map<String, Object> cambios(Cliente a, Cliente b) {
        Map<String, Object> m = new java.util.LinkedHashMap<>();
        comparar(m, "dni", a.dni(), b.dni());
        comparar(m, "nombres", a.nombres(), b.nombres());
        comparar(m, "apellidos", a.apellidos(), b.apellidos());
        comparar(m, "apodo", a.apodo(), b.apodo());
        comparar(m, "telefono", a.telefono(), b.telefono());
        comparar(m, "direccion", a.direccion(), b.direccion());
        comparar(m, "referente", a.idClienteReferente(), b.idClienteReferente());
        return m;
    }

    private static void comparar(Map<String, Object> m, String campo, Object antes, Object despues) {
        if (!java.util.Objects.equals(antes, despues)) {
            m.put(campo, java.util.Map.of("antes", String.valueOf(antes), "despues", String.valueOf(despues)));
        }
    }

    private void validarReferente(Long idReferente, Long idPropio) {
        if (idReferente == null) return;
        if (idReferente.equals(idPropio)) {
            throw new ReglaNegocioException("Un cliente no puede recomendarse a sí mismo.");
        }
        obtener(idReferente);
    }

    private static void llenar(PreparedStatement ps, ClienteRequest r) throws java.sql.SQLException {
        ps.setString(1, nulo(r.dni()));
        ps.setString(2, r.nombres().trim());
        ps.setString(3, nulo(r.apellidos()));
        ps.setString(4, nulo(r.apodo()));
        if (r.idClienteReferente() == null) ps.setNull(5, Types.INTEGER); else ps.setLong(5, r.idClienteReferente());
        ps.setString(6, nulo(r.telefono()));
        ps.setString(7, nulo(r.direccion()));
        ps.setString(8, nulo(r.observaciones()));
    }

    private static String nulo(String s) {
        return s == null || s.isBlank() ? null : s.trim();
    }
}
