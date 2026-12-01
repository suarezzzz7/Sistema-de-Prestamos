package com.familia.prestamos.common;

import com.fasterxml.jackson.annotation.JsonInclude;

import java.time.OffsetDateTime;
import java.util.Map;

/** Cuerpo de error uniforme para el frontend: siempre trae un mensaje legible en español. */
@JsonInclude(JsonInclude.Include.NON_NULL)
public record ApiError(int estado, String error, String mensaje, Map<String, String> campos, OffsetDateTime fecha,
                       /** Código para que el frontend reaccione (p. ej. POSIBLE_DUPLICADO). */
                       String codigo) {
    public static ApiError de(int estado, String error, String mensaje) {
        return new ApiError(estado, error, mensaje, null, OffsetDateTime.now(), null);
    }

    public static ApiError conCodigo(int estado, String error, String mensaje, String codigo) {
        return new ApiError(estado, error, mensaje, null, OffsetDateTime.now(), codigo);
    }
}
