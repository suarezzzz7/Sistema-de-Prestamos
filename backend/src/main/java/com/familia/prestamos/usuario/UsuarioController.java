package com.familia.prestamos.usuario;

import com.familia.prestamos.seguridad.Sesion;
import com.familia.prestamos.usuario.UsuarioDtos.*;
import jakarta.validation.Valid;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
public class UsuarioController {

    private final UsuarioService usuarios;
    private final Sesion sesion;

    public UsuarioController(UsuarioService usuarios, Sesion sesion) {
        this.usuarios = usuarios;
        this.sesion = sesion;
    }

    /** La familia: para elegir socios y mostrar nombres y colores. */
    @GetMapping("/api/usuarios")
    public List<Usuario> listar(@RequestParam(defaultValue = "true") boolean soloActivos) {
        return usuarios.listar(soloActivos);
    }

    @PutMapping("/api/usuarios/yo")
    public Usuario actualizarPerfil(@Valid @RequestBody PerfilRequest req) {
        return usuarios.actualizarPerfil(sesion.actual(), req);
    }

    // ---- Solo administrador (/api/admin/** exige el rol en SecurityConfig) ----

    @PostMapping("/api/admin/usuarios")
    @ResponseStatus(HttpStatus.CREATED)
    public PasswordTemporal crear(@Valid @RequestBody CrearUsuarioRequest req) {
        return usuarios.crear(req, sesion.actual().id());
    }

    @PutMapping("/api/admin/usuarios/{id}")
    public Usuario actualizar(@PathVariable long id, @Valid @RequestBody ActualizarUsuarioRequest req) {
        return usuarios.actualizar(id, req, sesion.actual().id());
    }

    @PatchMapping("/api/admin/usuarios/{id}/activo")
    public Usuario activo(@PathVariable long id, @Valid @RequestBody ActivoRequest req) {
        return usuarios.cambiarActivo(id, req.activo(), sesion.actual().id());
    }

    @PostMapping("/api/admin/usuarios/{id}/restablecer-password")
    public PasswordTemporal restablecer(@PathVariable long id) {
        return usuarios.restablecerPassword(id, sesion.actual().id());
    }
}
