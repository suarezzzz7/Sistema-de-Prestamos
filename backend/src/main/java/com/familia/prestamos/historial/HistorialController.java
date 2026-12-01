package com.familia.prestamos.historial;

import com.familia.prestamos.prestamo.PrestamoDtos.Cambio;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.time.LocalDate;
import java.util.List;

/** Historial de cambios de toda la familia. Solo administrador (/api/admin/** en SecurityConfig). */
@RestController
@RequestMapping("/api/admin")
public class HistorialController {

    private final HistorialCambios historial;

    public HistorialController(HistorialCambios historial) {
        this.historial = historial;
    }

    /** tipo = PAGOS | PRESTAMOS | OTROS (vacío = todo); desde/hasta en AAAA-MM-DD; idUsuario = quién lo hizo. */
    @GetMapping("/cambios")
    public List<Cambio> cambios(@RequestParam(required = false) String tipo,
                                @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate desde,
                                @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate hasta,
                                @RequestParam(required = false) Long idUsuario,
                                @RequestParam(required = false) Long idPrestamo,
                                @RequestParam(defaultValue = "300") int limite) {
        return historial.buscar(new HistorialCambios.Filtro(tipo == null || tipo.isBlank() ? null : tipo,
                desde, hasta, idUsuario, idPrestamo, limite));
    }
}
