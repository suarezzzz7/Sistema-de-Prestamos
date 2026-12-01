package com.familia.prestamos.obligacion;

import com.familia.prestamos.common.NoEncontradoException;
import com.familia.prestamos.common.Procedimientos;
import com.familia.prestamos.common.Procedimientos.ResultadoLiquidacion;
import com.familia.prestamos.common.ProhibidoException;
import com.familia.prestamos.prestamo.PrestamoDtos.Obligacion;
import com.familia.prestamos.seguridad.Sesion;
import com.familia.prestamos.seguridad.UsuarioActual;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotNull;
import org.springframework.jdbc.core.DataClassRowMapper;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;

/**
 * Cuentas internas entre familiares: lo que cada titular le debe a sus socios
 * (interés mensual RS-02, capital devuelto RS-04 y capital de préstamos incobrables RS-05).
 */
@RestController
@RequestMapping("/api/obligaciones")
public class ObligacionController {

    public record CuentaFamiliar(long idDeudor, String deudorCodigo, long idAcreedor, String acreedorCodigo,
                                 BigDecimal interesPendiente, BigDecimal capitalPendiente, BigDecimal totalPendiente,
                                 LocalDate deudaMasAntigua) {}

    public record LiquidarRequest(LocalDate fecha) {}

    public record LiquidarCuentaRequest(@NotNull Long idDeudor, @NotNull Long idAcreedor, LocalDate fechaCorte) {}

    private static final DataClassRowMapper<Obligacion> MAPPER = new DataClassRowMapper<>(Obligacion.class);
    private static final DataClassRowMapper<CuentaFamiliar> CUENTA = new DataClassRowMapper<>(CuentaFamiliar.class);

    private final JdbcTemplate jdbc;
    private final Procedimientos sp;
    private final Sesion sesion;

    public ObligacionController(JdbcTemplate jdbc, Procedimientos sp, Sesion sesion) {
        this.jdbc = jdbc;
        this.sp = sp;
        this.sesion = sesion;
    }

    /**
     * Mis deudas y acreencias. rol=DEUDOR (lo que debo como titular) o ACREEDOR (lo que me deben como socio);
     * estado=PENDIENTE|LIQUIDADA|ANULADA. El administrador ve todas.
     */
    @GetMapping
    public List<Obligacion> listar(@RequestParam(required = false) String rol,
                                   @RequestParam(required = false) String estado,
                                   @RequestParam(required = false) Long idPrestamo) {
        UsuarioActual yo = sesion.actual();
        StringBuilder sql = new StringBuilder("SELECT * FROM v_obligacion_detalle WHERE 1 = 1");
        List<Object> args = new ArrayList<>();
        if ("DEUDOR".equalsIgnoreCase(rol)) {
            sql.append(" AND id_deudor = ?");
            args.add(yo.id());
        } else if ("ACREEDOR".equalsIgnoreCase(rol)) {
            sql.append(" AND id_acreedor = ?");
            args.add(yo.id());
        } else if (!yo.esAdmin()) {
            sql.append(" AND (id_deudor = ? OR id_acreedor = ?)");
            args.add(yo.id());
            args.add(yo.id());
        }
        if (estado != null && !estado.isBlank()) {
            sql.append(" AND estado = ?");
            args.add(estado.trim().toUpperCase());
        }
        if (idPrestamo != null) {
            sql.append(" AND id_prestamo = ?");
            args.add(idPrestamo);
        }
        sql.append(" ORDER BY fecha_generacion, id_obligacion");
        return jdbc.query(sql.toString(), MAPPER, args.toArray());
    }

    /** Saldo pendiente entre cada par de familiares (quién le debe a quién y cuánto). */
    @GetMapping("/cuentas")
    public List<CuentaFamiliar> cuentas() {
        UsuarioActual yo = sesion.actual();
        if (yo.esAdmin()) {
            return jdbc.query("SELECT * FROM v_cuenta_entre_familiares ORDER BY deudor_codigo, acreedor_codigo", CUENTA);
        }
        return jdbc.query("""
                SELECT * FROM v_cuenta_entre_familiares WHERE id_deudor = ? OR id_acreedor = ?
                 ORDER BY deudor_codigo, acreedor_codigo""", CUENTA, yo.id(), yo.id());
    }

    /** Marca una deuda como pagada. La marca quien recibe el dinero (el socio) o el administrador. */
    @PostMapping("/{id}/liquidar")
    public Obligacion liquidar(@PathVariable long id, @RequestBody(required = false) LiquidarRequest req) {
        UsuarioActual yo = sesion.actual();
        Obligacion o = obtener(id);
        if (!yo.esAdmin() && o.idAcreedor() != yo.id()) {
            throw new ProhibidoException("Solo quien recibe el dinero (" + o.acreedorCodigo()
                    + ") o el administrador pueden marcar esta deuda como pagada.");
        }
        sp.liquidarObligacion(id, req == null ? null : req.fecha(), yo.id());
        return obtener(id);
    }

    /** Liquida todo lo que un familiar le debe a otro hasta una fecha ("le pagué a papá lo de noviembre"). */
    @PostMapping("/cuentas/liquidar")
    public ResultadoLiquidacion liquidarCuenta(@Valid @RequestBody LiquidarCuentaRequest req) {
        UsuarioActual yo = sesion.actual();
        if (!yo.esAdmin() && req.idAcreedor() != yo.id()) {
            throw new ProhibidoException("Solo quien recibe el dinero o el administrador pueden marcar la cuenta como pagada.");
        }
        return sp.liquidarCuenta(req.idDeudor(), req.idAcreedor(), req.fechaCorte(), yo.id());
    }

    private Obligacion obtener(long id) {
        return jdbc.query("SELECT * FROM v_obligacion_detalle WHERE id_obligacion = ?", MAPPER, id).stream().findFirst()
                .orElseThrow(() -> new NoEncontradoException("Deuda no encontrada."));
    }
}
