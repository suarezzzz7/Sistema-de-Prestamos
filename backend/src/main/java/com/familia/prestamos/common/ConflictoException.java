package com.familia.prestamos.common;

/** La operación necesita una confirmación del usuario (HTTP 409 con un código para el frontend). */
public class ConflictoException extends RuntimeException {
    private final String codigo;

    public ConflictoException(String codigo, String mensaje) {
        super(mensaje);
        this.codigo = codigo;
    }

    public String codigo() {
        return codigo;
    }
}
