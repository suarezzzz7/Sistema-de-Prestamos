package com.familia.prestamos.auth;

import com.familia.prestamos.auth.AuthDtos.CambioPasswordRequest;
import com.familia.prestamos.auth.AuthDtos.LoginRequest;
import com.familia.prestamos.auth.AuthDtos.LoginResponse;
import com.familia.prestamos.auth.AuthDtos.UsuarioSesion;
import com.familia.prestamos.seguridad.Sesion;
import jakarta.validation.Valid;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/auth")
public class AuthController {

    private final AuthService auth;
    private final Sesion sesion;

    public AuthController(AuthService auth, Sesion sesion) {
        this.auth = auth;
        this.sesion = sesion;
    }

    @PostMapping("/login")
    public LoginResponse login(@Valid @RequestBody LoginRequest req) {
        return auth.login(req.email(), req.password());
    }

    @GetMapping("/yo")
    public UsuarioSesion yo() {
        return auth.perfil(sesion.actual().id());
    }

    /** "Cerrar sesión en todos mis dispositivos" (v2.4): ningún token emitido hasta ahora sigue valiendo. */
    @PostMapping("/cerrar-sesiones")
    @org.springframework.web.bind.annotation.ResponseStatus(org.springframework.http.HttpStatus.NO_CONTENT)
    public void cerrarSesiones() {
        auth.cerrarSesiones(sesion.actual().id());
    }

    /** Devuelve un token nuevo: los anteriores dejan de valer. */
    @PostMapping("/cambiar-password")
    public LoginResponse cambiarPassword(@Valid @RequestBody CambioPasswordRequest req) {
        return auth.cambiarPassword(sesion.actual().id(), req.passwordActual(), req.passwordNueva());
    }
}
