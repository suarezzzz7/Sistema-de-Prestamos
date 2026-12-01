package com.familia.prestamos.usuario;

import jakarta.validation.constraints.DecimalMax;
import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.math.BigDecimal;
import java.time.LocalDateTime;

public final class UsuarioDtos {
    private UsuarioDtos() {}

    /** Datos públicos de un familiar (para elegir socios, mostrar colores, etc.). */
    public record Usuario(long idUsuario, String codigo, String nombres, String apellidos, String email,
                          String telefono, String rol, BigDecimal tasaDefault, String color, boolean activo,
                          boolean debeCambiarPassword, LocalDateTime ultimoAcceso) {}

    public record CrearUsuarioRequest(
            @NotBlank @Size(max = 10) String codigo,
            @NotBlank @Size(max = 100) String nombres,
            @NotBlank @Size(max = 100) String apellidos,
            @NotBlank @Email @Size(max = 150) String email,
            @Size(max = 20) String telefono,
            @NotBlank @Pattern(regexp = "ADMINISTRADOR|PRESTAMISTA") String rol,
            @NotNull @DecimalMin(value = "0.0001") @DecimalMax(value = "0.9999") BigDecimal tasaDefault,
            @Pattern(regexp = "^#[0-9A-Fa-f]{6}$", message = "Formato #RRGGBB") String color) {}

    public record ActualizarUsuarioRequest(
            @NotBlank @Size(max = 100) String nombres,
            @NotBlank @Size(max = 100) String apellidos,
            @Size(max = 20) String telefono,
            @NotBlank @Pattern(regexp = "ADMINISTRADOR|PRESTAMISTA") String rol,
            @NotNull @DecimalMin(value = "0.0001") @DecimalMax(value = "0.9999") BigDecimal tasaDefault,
            @Pattern(regexp = "^#[0-9A-Fa-f]{6}$", message = "Formato #RRGGBB") String color) {}

    /**
     * Lo que cada familiar cambia de sí mismo. Los campos que no se envían (null) no se tocan.
     * La tasa es la que se le propone por defecto cuando entra como socio (RS-06); los préstamos
     * ya registrados conservan la tasa que se copió al crearlos.
     */
    public record PerfilRequest(
            @Size(max = 100) String nombres,
            @Size(max = 100) String apellidos,
            @Size(max = 20) String telefono,
            @Pattern(regexp = "^#[0-9A-Fa-f]{6}$", message = "Formato #RRGGBB") String color,
            @DecimalMin(value = "0.0001", message = "Debe ser mayor que 0 %.")
            @DecimalMax(value = "0.9999", message = "Debe ser menor que 100 %.") BigDecimal tasaDefault) {}

    public record ActivoRequest(@NotNull Boolean activo) {}

    public record PasswordTemporal(long idUsuario, String passwordTemporal) {}
}
