package com.familia.prestamos.auth;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

import java.time.Instant;

public final class AuthDtos {
    private AuthDtos() {}

    public record LoginRequest(@NotBlank @Email String email, @NotBlank String password) {}

    public record CambioPasswordRequest(
            @NotBlank String passwordActual,
            @NotBlank @Size(min = 8, max = 72, message = "Debe tener entre 8 y 72 caracteres.") String passwordNueva) {}

    public record UsuarioSesion(long idUsuario, String codigo, String nombres, String apellidos, String email,
                                String rol, String color, java.math.BigDecimal tasaDefault,
                                boolean debeCambiarPassword) {}

    public record LoginResponse(String token, String tipo, Instant expira, UsuarioSesion usuario) {}
}
