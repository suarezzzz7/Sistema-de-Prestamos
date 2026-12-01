package com.familia.prestamos.seguridad;

/** El familiar que hace la solicitud (sale del JWT ya validado). */
public record UsuarioActual(long id, String codigo, String rol, boolean debeCambiarPassword) {

    public static final String ADMIN = "ADMINISTRADOR";

    public boolean esAdmin() {
        return ADMIN.equals(rol);
    }
}
