package com.familia.prestamos.devengo;

import com.familia.prestamos.common.ReglaNegocioException;
import com.familia.prestamos.common.Reloj;
import com.familia.prestamos.seguridad.Sesion;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.time.LocalDate;

@RestController
public class DevengoController {

    private final DevengoService devengo;
    private final Sesion sesion;
    private final Reloj reloj;

    public DevengoController(DevengoService devengo, Sesion sesion, Reloj reloj) {
        this.devengo = devengo;
        this.sesion = sesion;
        this.reloj = reloj;
    }

    /** Ejecuta el devengo a mano (es seguro repetirlo: no duplica). */
    @PostMapping("/api/admin/devengo")
    public DevengoService.ResultadoDevengo ejecutar(
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate fecha) {
        LocalDate hoy = reloj.hoy();
        LocalDate corte = fecha == null ? hoy : fecha;
        if (corte.isAfter(hoy)) {
            throw new ReglaNegocioException("No se pueden generar intereses de fechas futuras.");
        }
        return devengo.ejecutar(corte, sesion.actual().id());
    }
}
