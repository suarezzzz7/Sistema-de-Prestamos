package com.familia.prestamos.prestamo;

import com.familia.prestamos.prestamo.PrestamoDtos.*;
import com.familia.prestamos.seguridad.Sesion;
import jakarta.validation.Valid;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.*;

import java.time.LocalDate;
import java.util.List;

@RestController
@RequestMapping("/api")
public class PrestamoController {

    private final PrestamoService prestamos;
    private final PrestamoRepository repo;
    private final Sesion sesion;

    public PrestamoController(PrestamoService prestamos, PrestamoRepository repo, Sesion sesion) {
        this.prestamos = prestamos;
        this.repo = repo;
        this.sesion = sesion;
    }

    /** Préstamos visibles: rol=TITULAR|SOCIO, estado=ACTIVO|TERMINADO|INCOBRABLE|ANULADO, idCliente, idTitular, q (cliente). */
    @GetMapping("/prestamos")
    public List<PrestamoResumen> listar(@RequestParam(required = false) String estado,
                                        @RequestParam(required = false) String rol,
                                        @RequestParam(required = false) Long idCliente,
                                        @RequestParam(required = false) Long idTitular,
                                        @RequestParam(required = false) String q) {
        return prestamos.listar(sesion.actual(), new PrestamoRepository.Filtro(estado, rol, idCliente, idTitular, q));
    }

    @PostMapping("/prestamos")
    @ResponseStatus(HttpStatus.CREATED)
    public PrestamoDetalle crear(@Valid @RequestBody CrearPrestamoRequest req) {
        return prestamos.crear(req, sesion.actual());
    }

    @GetMapping("/prestamos/{id}")
    public PrestamoDetalle detalle(@PathVariable long id) {
        return prestamos.detalle(id, sesion.actual());
    }

    /** Cuánto debería pagar el cliente en una fecha (mora proyectada incluida). */
    @GetMapping("/prestamos/{id}/cotizacion")
    public Cotizacion cotizar(@PathVariable long id,
                              @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate fecha) {
        return prestamos.cotizar(id, fecha, sesion.actual());
    }

    @PostMapping("/prestamos/{id}/pagos")
    @ResponseStatus(HttpStatus.CREATED)
    public PagoRegistrado registrarPago(@PathVariable long id, @Valid @RequestBody PagoRequest req) {
        return prestamos.registrarPago(id, req, sesion.actual());
    }

    @PostMapping("/pagos/{idPago}/anular")
    public PrestamoResumen anularPago(@PathVariable long idPago, @Valid @RequestBody MotivoRequest req) {
        return prestamos.anularPago(idPago, req.motivo(), sesion.actual());
    }

    @PostMapping("/prestamos/{id}/cambiar-fecha")
    public PrestamoDetalle cambiarFecha(@PathVariable long id, @Valid @RequestBody CambioFechaRequest req) {
        return prestamos.cambiarFechaCobro(id, req, sesion.actual());
    }

    @PostMapping("/prestamos/{id}/incobrable")
    public PrestamoDetalle incobrable(@PathVariable long id, @Valid @RequestBody MotivoRequest req) {
        return prestamos.declararIncobrable(id, req.motivo(), sesion.actual());
    }

    /**
     * Corrige un préstamo mal registrado (sin pagos): registra uno nuevo con los datos corregidos y
     * anula el original. El capital, la tasa y los socios no se editan en sitio porque la base
     * los congela en cuanto el préstamo genera su primer mes (trg_prestamo_bu, trg_fondeo_bu).
     */
    @PostMapping("/prestamos/{id}/corregir")
    public PrestamoDetalle corregir(@PathVariable long id, @Valid @RequestBody CrearPrestamoRequest req) {
        return prestamos.corregir(id, req, sesion.actual());
    }

    /** Refinancia sin borrar: cierra este préstamo y abre uno nuevo por el saldo (v2.3). Devuelve el nuevo. */
    @PostMapping("/prestamos/{id}/refinanciar")
    @ResponseStatus(HttpStatus.CREATED)
    public PrestamoDetalle refinanciar(@PathVariable long id, @Valid @RequestBody RefinanciarRequest req) {
        return prestamos.refinanciar(id, req, sesion.actual());
    }

    /** Registra que se le devolvió al cliente lo que pagó de más (v2.4). Devuelve el detalle actualizado. */
    @PostMapping("/prestamos/{id}/devolver-excedente")
    public PrestamoDetalle devolverExcedente(@PathVariable long id, @Valid @RequestBody DevolverExcedenteRequest req) {
        return prestamos.devolverExcedente(id, req, sesion.actual());
    }

    @PostMapping("/prestamos/{id}/anular")
    public PrestamoDetalle anular(@PathVariable long id, @Valid @RequestBody MotivoRequest req) {
        return prestamos.anular(id, req.motivo(), sesion.actual());
    }

    @PatchMapping("/prestamos/{id}/observaciones")
    public PrestamoResumen observaciones(@PathVariable long id, @RequestBody ObservacionesRequest req) {
        return prestamos.actualizarObservaciones(id, req.observaciones(), sesion.actual());
    }

    /** Cobros pendientes de mis préstamos (el administrador ve todos o filtra por idTitular). */
    @GetMapping("/agenda")
    public List<AgendaItem> agenda(@RequestParam(required = false) Long idTitular) {
        return repo.agenda(sesion.actual(), idTitular, false);
    }

    @GetMapping("/agenda/morosos")
    public List<AgendaItem> morosos(@RequestParam(required = false) Long idTitular) {
        return repo.agenda(sesion.actual(), idTitular, true);
    }
}
