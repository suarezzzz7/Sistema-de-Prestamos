package com.familia.prestamos.cliente;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.math.BigDecimal;
import java.time.LocalDateTime;

public final class ClienteDtos {
    private ClienteDtos() {}

    public record Cliente(long idCliente, String dni, String nombres, String apellidos, String apodo,
                          Long idClienteReferente, String referente, String telefono, String direccion,
                          String observaciones, boolean activo, long idUsuarioRegistro, String registradoPor,
                          LocalDateTime fechaRegistro, long prestamosActivos, BigDecimal capitalPendienteTotal) {}

    public record ClienteRequest(
            @Pattern(regexp = "^$|^[0-9]{8}$", message = "El DNI debe tener 8 dígitos.") String dni,
            @NotBlank @Size(max = 100) String nombres,
            @Size(max = 100) String apellidos,
            @Size(max = 100) String apodo,
            Long idClienteReferente,
            @Size(max = 20) String telefono,
            @Size(max = 255) String direccion,
            String observaciones) {}

    public record ActivoRequest(boolean activo) {}
}
