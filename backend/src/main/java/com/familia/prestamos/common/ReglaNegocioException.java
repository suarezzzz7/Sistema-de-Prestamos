package com.familia.prestamos.common;

/** Una regla de negocio impide la operación (validación del backend o SIGNAL 45000 de la base). */
public class ReglaNegocioException extends RuntimeException {
    public ReglaNegocioException(String mensaje) {
        super(mensaje);
    }
}
