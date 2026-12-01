package com.familia.prestamos.prestamo;

import com.familia.prestamos.common.Bitacora;
import com.familia.prestamos.common.ConflictoException;
import com.familia.prestamos.common.NoEncontradoException;
import com.familia.prestamos.common.Procedimientos;
import com.familia.prestamos.common.ProhibidoException;
import com.familia.prestamos.common.ReglaNegocioException;
import com.familia.prestamos.common.Reloj;
import com.familia.prestamos.historial.HistorialCambios;
import com.familia.prestamos.prestamo.PrestamoDtos.*;
import com.familia.prestamos.seguridad.UsuarioActual;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.support.GeneratedKeyHolder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionTemplate;

import java.math.BigDecimal;
import java.sql.Date;
import java.sql.PreparedStatement;
import java.sql.Statement;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;

/**
 * Operaciones sobre préstamos. Las reglas financieras (interés, mora, reparto a socios, incobrable)
 * las aplican los procedimientos de la base; aquí se valida quién puede hacer qué y se da un
 * mensaje claro antes de llegar a la base.
 *
 * Regla de permisos: cada familiar solo OPERA sus propios préstamos (es el titular). Los socios
 * pueden VER los préstamos donde tienen capital, pero no registrar pagos ni cambiarlos.
 * El administrador puede ver y operar todos.
 */
@Service
public class PrestamoService {

    private final JdbcTemplate jdbc;
    private final PrestamoRepository repo;
    private final Procedimientos sp;
    private final TransactionTemplate tx;
    private final Reloj reloj;
    private final Bitacora bitacora;
    private final HistorialCambios cambios;

    /** Minutos en los que un pago igual (mismo préstamo, fecha y monto) se considera un posible doble envío. */
    static final int MINUTOS_DUPLICADO = 10;

    public PrestamoService(JdbcTemplate jdbc, PrestamoRepository repo, Procedimientos sp,
                           TransactionTemplate tx, Reloj reloj, Bitacora bitacora, HistorialCambios cambios) {
        this.jdbc = jdbc;
        this.repo = repo;
        this.sp = sp;
        this.tx = tx;
        this.reloj = reloj;
        this.bitacora = bitacora;
        this.cambios = cambios;
    }

    public List<PrestamoResumen> listar(UsuarioActual yo, PrestamoRepository.Filtro filtro) {
        return repo.listar(yo, filtro);
    }

    public PrestamoResumen resumen(long id, UsuarioActual yo) {
        return repo.resumenVisible(id, yo).orElseThrow(() -> new NoEncontradoException("Préstamo no encontrado."));
    }

    public PrestamoDetalle detalle(long id, UsuarioActual yo) {
        PrestamoResumen r = resumen(id, yo);
        Refinanciamiento a = repo.refinanciadoA(id).orElse(null);
        Refinanciamiento de = repo.vieneDe(id).orElse(null);
        Refinanciamiento refi = de != null ? de : a;
        return new PrestamoDetalle(r, repo.socios(id), repo.periodos(id), repo.pagos(id), repo.obligaciones(id),
                repo.historial(id), a, de, yo.esAdmin() ? cambios.dePrestamo(id) : List.of(), repo.excedente(id),
                refi == null ? List.of() : repo.interesSociosCapitalizado(refi.idRefinanciamiento()));
    }

    public Cotizacion cotizar(long id, LocalDate fecha, UsuarioActual yo) {
        resumen(id, yo);
        return repo.cotizar(id, fecha == null ? reloj.hoy() : fecha);
    }

    // ------------------------------------------------------------------ crear

    public PrestamoDetalle crear(CrearPrestamoRequest r, UsuarioActual yo) {
        long idTitular = r.idTitular() == null ? yo.id() : r.idTitular();
        if (idTitular != yo.id() && !yo.esAdmin()) {
            throw new ProhibidoException("Solo puede registrar préstamos a su nombre.");
        }
        LocalDate hoy = reloj.hoy();
        if (r.fechaDesembolso().isAfter(hoy)) {
            throw new ReglaNegocioException("La fecha de desembolso no puede ser futura.");
        }
        LocalDate primerCobro = primerCobroValido(r.fechaDesembolso(), r.fechaPrimerCobro());
        BigDecimal tasa = r.tasaCliente() != null ? r.tasaCliente()
                : jdbc.queryForObject("SELECT fn_param_decimal('TASA_CLIENTE_DEFAULT')", BigDecimal.class);
        List<SocioRequest> socios = r.socios() == null ? List.of() : r.socios();
        Set<Long> vistos = new HashSet<>();
        BigDecimal sumaSocios = BigDecimal.ZERO;
        for (SocioRequest s : socios) {
            if (!vistos.add(s.idSocio())) {
                throw new ReglaNegocioException("Un mismo familiar figura dos veces como socio.");
            }
            sumaSocios = sumaSocios.add(s.capitalAportado());
        }
        if (sumaSocios.compareTo(r.capitalTotal()) > 0) {
            throw new ReglaNegocioException("La suma de los aportes de los socios supera el capital del préstamo.");
        }

        // Préstamo y socios en una sola transacción: los triggers validan RS-01 y RS-06.
        long id = tx.execute(status -> {
            GeneratedKeyHolder kh = new GeneratedKeyHolder();
            jdbc.update(con -> {
                PreparedStatement ps = con.prepareStatement("""
                        INSERT INTO prestamo (id_cliente, id_titular, capital_total, tasa_cliente, fecha_desembolso,
                                              fecha_primer_cobro, observaciones, id_usuario_registro)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?)""", Statement.RETURN_GENERATED_KEYS);
                ps.setLong(1, r.idCliente());
                ps.setLong(2, idTitular);
                ps.setBigDecimal(3, r.capitalTotal());
                ps.setBigDecimal(4, tasa);
                ps.setDate(5, Date.valueOf(r.fechaDesembolso()));
                ps.setDate(6, Date.valueOf(primerCobro));
                ps.setString(7, r.observaciones() == null || r.observaciones().isBlank() ? null : r.observaciones().trim());
                ps.setLong(8, yo.id());
                return ps;
            }, kh);
            long nuevo = kh.getKey().longValue();
            for (SocioRequest s : socios) {
                BigDecimal tasaSocio = s.tasaSocio() != null ? s.tasaSocio()
                        : jdbc.queryForList("SELECT tasa_default FROM usuario WHERE id_usuario = ?", BigDecimal.class, s.idSocio())
                              .stream().findFirst().orElseThrow(() -> new ReglaNegocioException("El socio no existe."));
                jdbc.update("INSERT INTO fondeo_socio (id_prestamo, id_socio, capital_aportado, tasa_socio) VALUES (?, ?, ?, ?)",
                        nuevo, s.idSocio(), s.capitalAportado(), tasaSocio);
            }
            return nuevo;
        });

        bitacora.registrar(yo.id(), "CREAR_PRESTAMO", "prestamo", id, Map.of(
                "id_cliente", r.idCliente(), "id_titular", idTitular, "capital", r.capitalTotal(), "tasa", tasa,
                "fecha_desembolso", r.fechaDesembolso().toString(), "socios", socios.size()));

        // Si el desembolso es de una fecha pasada, se generan ya los meses que empezaron (idempotente).
        sp.devengarIntereses(hoy, yo.id());
        return detalle(id, yo);
    }

    /** Primer cobro pedido (o el mismo día del mes siguiente), posterior al desembolso y dentro de MAX_DIAS_PRIMER_COBRO. */
    private LocalDate primerCobroValido(LocalDate desembolso, LocalDate pedido) {
        LocalDate primerCobro = pedido != null ? pedido
                : jdbc.queryForObject("SELECT fn_siguiente_vencimiento(?, ?)", LocalDate.class,
                        Date.valueOf(desembolso), desembolso.getDayOfMonth());
        if (!primerCobro.isAfter(desembolso)) {
            throw new ReglaNegocioException("La fecha del primer cobro debe ser posterior a la fecha de desembolso.");
        }
        int maxDias = jdbc.queryForObject("SELECT COALESCE(fn_param_decimal('MAX_DIAS_PRIMER_COBRO'), 45)", BigDecimal.class).intValue();
        if (java.time.temporal.ChronoUnit.DAYS.between(desembolso, primerCobro) > maxDias) {
            throw new ReglaNegocioException("El primer cobro debe ser como máximo " + maxDias
                    + " días después del desembolso: el primer mes cobra un solo mes de interés.");
        }
        return primerCobro;
    }

    // ------------------------------------------------------------------ operaciones del titular

    public PagoRegistrado registrarPago(long id, PagoRequest r, UsuarioActual yo) {
        exigirOperar(id, yo);
        // v2.4: si este mismo formulario ya registró el pago (doble toque, reintento sin señal), se devuelve ese.
        String clave = vacio(r.claveIdempotencia());
        if (clave != null) {
            Optional<PagoRegistrado> ya = pagoConClave(id, clave, yo);
            if (ya.isPresent()) return ya.get();
        }
        LocalDate fecha = r.fechaPago() == null ? reloj.hoy() : r.fechaPago();
        if (!Boolean.TRUE.equals(r.confirmarDuplicado())) {
            Integer iguales = jdbc.queryForObject("""
                    SELECT COUNT(*) FROM pago WHERE id_prestamo = ? AND estado = 'VIGENTE' AND fecha_pago = ?
                       AND monto_recibido = ? AND fecha_registro >= NOW() - INTERVAL ? MINUTE""",
                    Integer.class, id, Date.valueOf(fecha), r.monto(), MINUTOS_DUPLICADO);
            if (iguales != null && iguales > 0) {
                throw new ConflictoException("POSIBLE_DUPLICADO", "Hace menos de " + MINUTOS_DUPLICADO
                        + " minutos se registró un pago igual (mismo monto y fecha). ¿Es un pago distinto?");
            }
        }
        long idPago;
        try {
            idPago = sp.registrarPago(id, fecha, r.monto(), vacio(r.observaciones()), yo.id(), clave);
        } catch (DuplicateKeyException e) {
            // Dos envíos con la misma clave al mismo tiempo: el índice único deja pasar uno solo.
            if (clave != null) {
                Optional<PagoRegistrado> ya = pagoConClave(id, clave, yo);
                if (ya.isPresent()) return ya.get();
            }
            throw e;
        }
        return new PagoRegistrado(repo.pago(idPago).orElseThrow(), resumen(id, yo));
    }

    private Optional<PagoRegistrado> pagoConClave(long id, String clave, UsuarioActual yo) {
        Optional<Long> idPago = repo.pagoPorClave(clave);
        if (idPago.isEmpty()) return Optional.empty();
        if (repo.prestamoDePago(idPago.get()).orElse(-1L) != id) {
            throw new ConflictoException("CLAVE_REPETIDA", "Este formulario ya se usó para otro préstamo. Ciérrelo y ábralo de nuevo.");
        }
        return Optional.of(new PagoRegistrado(repo.pago(idPago.get()).orElseThrow(), resumen(id, yo)));
    }

    /** v2.4: registra que se le devolvió al cliente (parte de) lo que pagó de más. */
    public PrestamoDetalle devolverExcedente(long id, DevolverExcedenteRequest r, UsuarioActual yo) {
        PrestamoResumen p = exigirOperar(id, yo);
        LocalDate fecha = r.fecha() == null ? reloj.hoy() : r.fecha();
        if (fecha.isAfter(reloj.hoy())) throw new ReglaNegocioException("La fecha de la devolución no puede ser futura.");
        if (fecha.isBefore(p.fechaDesembolso())) {
            throw new ReglaNegocioException("La fecha de la devolución no puede ser anterior al desembolso.");
        }
        String motivo = r.motivo().trim();
        tx.execute(status -> {
            // Candado sobre el préstamo: un pago o una devolución simultáneos esperan a que termine esta.
            jdbc.queryForObject("SELECT id_prestamo FROM prestamo WHERE id_prestamo = ? FOR UPDATE", Long.class, id);
            Excedente e = repo.excedente(id);
            if (r.monto().compareTo(e.disponible()) > 0) {
                throw new ReglaNegocioException(e.disponible().signum() == 0
                        ? "Este préstamo no tiene excedente por devolver."
                        : "Solo puede devolver hasta S/ " + e.disponible().toPlainString() + ", que es lo que el cliente pagó de más.");
            }
            jdbc.update("INSERT INTO devolucion_excedente (id_prestamo, monto, fecha, motivo, id_usuario) VALUES (?, ?, ?, ?, ?)",
                    id, r.monto(), Date.valueOf(fecha), motivo, yo.id());
            return null;
        });
        Map<String, Object> det = new LinkedHashMap<>();
        det.put("monto", r.monto());
        det.put("fecha", fecha.toString());
        det.put("motivo", motivo);
        bitacora.registrar(yo.id(), "DEVOLVER_EXCEDENTE", "prestamo", id, det);
        return detalle(id, yo);
    }

    public PrestamoResumen anularPago(long idPago, String motivo, UsuarioActual yo) {
        long id = repo.prestamoDePago(idPago).orElseThrow(() -> new NoEncontradoException("Pago no encontrado."));
        exigirOperar(id, yo);
        if (repo.esPagoDeRefinanciamiento(idPago)) {
            throw new ReglaNegocioException("Este pago cerró el préstamo al refinanciarlo: no se puede anular. "
                    + "Si hubo un error, corrija el préstamo nuevo.");
        }
        // v2.4: si lo que este pago tuvo de más ya se le devolvió al cliente, anularlo dejaría la devolución sin respaldo.
        PagoHistorial pg = repo.pago(idPago).orElseThrow();
        if (pg.excedente() != null && pg.excedente().signum() > 0) {
            Excedente e = repo.excedente(id);
            if (e.total().subtract(pg.excedente()).compareTo(e.devuelto()) < 0) {
                throw new ReglaNegocioException("Al cliente ya se le devolvió lo que este pago tuvo de más: no se puede anular.");
            }
        }
        sp.anularPago(idPago, motivo.trim(), yo.id());
        return resumen(id, yo);
    }

    public PrestamoDetalle cambiarFechaCobro(long id, CambioFechaRequest r, UsuarioActual yo) {
        exigirOperar(id, yo);
        sp.cambiarFechaCobro(id, r.nuevaFecha(), r.motivo().trim(), yo.id());
        return detalle(id, yo);
    }

    /** RS-05: desde hoy el socio deja de ganar interés y el titular le debe todo el capital que le queda. */
    public PrestamoDetalle declararIncobrable(long id, String motivo, UsuarioActual yo) {
        exigirOperar(id, yo);
        sp.declararIncobrable(id, motivo.trim(), yo.id());
        return detalle(id, yo);
    }

    public PrestamoDetalle anular(long id, String motivo, UsuarioActual yo) {
        exigirOperar(id, yo);
        if (repo.vieneDe(id).isPresent()) {
            throw new ReglaNegocioException("Este préstamo nació de un refinanciamiento: no se anula porque el cliente "
                    + "seguiría debiendo ese saldo. Si los datos están mal, use Corregir.");
        }
        sp.anularPrestamo(id, motivo.trim(), yo.id());
        return detalle(id, yo);
    }

    /**
     * Ver PrestamoController#corregir. Primero se crea el nuevo (lo validan los triggers) y después se
     * anula el original: si algo falla al crear, el original queda intacto.
     */
    public PrestamoDetalle corregir(long id, CrearPrestamoRequest r, UsuarioActual yo) {
        PrestamoResumen original = exigirOperar(id, yo);
        if (!"ACTIVO".equals(original.estado())) {
            throw new ReglaNegocioException("Solo se corrigen préstamos activos.");
        }
        if (repo.pagos(id).stream().anyMatch(p -> "VIGENTE".equals(p.estado()))) {
            throw new ReglaNegocioException("El préstamo ya tiene pagos: no se puede corregir. "
                    + "Puede cambiar la fecha de cobro o las notas, o anular los pagos primero.");
        }
        PrestamoDetalle nuevo = crear(r, yo);
        long idNuevo = nuevo.resumen().idPrestamo();
        try {
            sp.anularPrestamo(id, "Corregido: reemplazado por el préstamo #" + idNuevo, yo.id());
        } catch (RuntimeException e) {
            // Compensación: si el original no se pudo anular, se anula el nuevo para no dejar dos préstamos activos.
            try {
                sp.anularPrestamo(idNuevo, "Corrección cancelada: no se pudo anular el préstamo #" + id, yo.id());
            } catch (RuntimeException e2) {
                e.addSuppressed(e2);
            }
            throw e;
        }
        // Si el corregido venía de un refinanciamiento, el vínculo pasa al préstamo corregido.
        jdbc.update("UPDATE refinanciamiento SET id_prestamo_nuevo = ? WHERE id_prestamo_nuevo = ?", idNuevo, id);
        bitacora.registrar(yo.id(), "CORREGIR_PRESTAMO", "prestamo", idNuevo, Map.of("reemplaza_a", id));
        return detalle(idNuevo, yo);
    }

    public PrestamoResumen actualizarObservaciones(long id, String observaciones, UsuarioActual yo) {
        PrestamoResumen antes = exigirOperar(id, yo);
        jdbc.update("UPDATE prestamo SET observaciones = ? WHERE id_prestamo = ?", vacio(observaciones), id);
        Map<String, Object> det = new LinkedHashMap<>();
        det.put("antes", antes.observaciones() == null ? "" : antes.observaciones());
        det.put("despues", vacio(observaciones) == null ? "" : vacio(observaciones));
        bitacora.registrar(yo.id(), "EDITAR_NOTAS", "prestamo", id, det);
        return resumen(id, yo);
    }

    // ------------------------------------------------------------------ refinanciar (v2.3, atómico desde v2.4)

    /**
     * Refinancia sin borrar: el original se cierra con un pago de refinanciamiento por lo que faltaba para
     * cancelarlo (queda TERMINADO con todo su historial) y se abre uno nuevo por ese saldo más el dinero
     * adicional, con la tasa y fechas nuevas. Los socios pasan al nuevo con el capital que tenían.
     * Aquí se valida todo lo que se puede antes de tocar nada; luego sp_refinanciar_prestamo hace los pasos
     * en UNA transacción de la base (v2.4): si alguno falla, no queda nada a medias.
     */
    public PrestamoDetalle refinanciar(long id, RefinanciarRequest r, UsuarioActual yo) {
        PrestamoResumen o = exigirOperar(id, yo);
        if (!"ACTIVO".equals(o.estado())) {
            throw new ReglaNegocioException("Solo se refinancian préstamos activos.");
        }
        LocalDate hoy = reloj.hoy();
        LocalDate fecha = r.fecha() == null ? hoy : r.fecha();
        if (fecha.isAfter(hoy)) throw new ReglaNegocioException("La fecha del refinanciamiento no puede ser futura.");
        if (!fecha.isAfter(o.fechaDesembolso())) {
            throw new ReglaNegocioException("La fecha del refinanciamiento debe ser posterior al desembolso.");
        }
        BigDecimal adicional = r.montoAdicional() == null ? BigDecimal.ZERO : r.montoAdicional();
        BigDecimal tasaNueva = r.tasaCliente() == null ? o.tasaCliente() : r.tasaCliente();
        String motivo = r.motivo().trim();
        LocalDate primerCobro = primerCobroValido(fecha, r.fechaPrimerCobro());

        Cotizacion c = repo.cotizar(id, fecha);
        BigDecimal cierre = c.totalParaCancelar();
        if (cierre.signum() <= 0) {
            throw new ReglaNegocioException("El préstamo no tiene saldo: no hay nada que refinanciar.");
        }
        BigDecimal capitalNuevo = cierre.add(adicional);
        BigDecimal interesCapitalizado = cierre.subtract(c.capitalPendiente()).max(BigDecimal.ZERO);

        // Los socios siguen con el capital que tienen hoy en el préstamo más el interés que el titular aún les
        // debe (v2.5: pasa a su capital). Su tasa no puede superar la nueva (RS-06) y entre todos no pueden
        // superar el capital del préstamo nuevo.
        Map<Long, BigDecimal> interesSocios = repo.interesPendienteSocios(id);
        BigDecimal aportes = BigDecimal.ZERO;
        BigDecimal interesSociosTotal = BigDecimal.ZERO;
        for (Fondeo f : repo.socios(id)) {
            BigDecimal interes = interesSocios.getOrDefault(f.idFondeo(), BigDecimal.ZERO);
            if (f.capitalEnPrestamo().signum() <= 0 && interes.signum() <= 0) continue;
            if (f.tasaSocio().compareTo(tasaNueva) > 0) {
                throw new ReglaNegocioException("La tasa nueva no puede ser menor que la del socio " + f.socioCodigo()
                        + " (" + f.tasaSocio().movePointRight(2).stripTrailingZeros().toPlainString() + " %).");
            }
            aportes = aportes.add(f.capitalEnPrestamo()).add(interes);
            interesSociosTotal = interesSociosTotal.add(interes);
        }
        if (aportes.compareTo(capitalNuevo) > 0) {
            throw new ReglaNegocioException("Los socios tendrían S/ " + aportes.toPlainString() + " en el préstamo nuevo (su capital más "
                    + "S/ " + interesSociosTotal.toPlainString() + " de interés que se les debe), más que su capital de S/ "
                    + capitalNuevo.toPlainString() + ". Pague antes ese interés a los socios en Cuentas familiares, "
                    + "o entregue más dinero adicional.");
        }
        Boolean clienteActivo = jdbc.queryForObject("SELECT activo FROM cliente WHERE id_cliente = ?", Boolean.class, o.idCliente());
        if (!Boolean.TRUE.equals(clienteActivo)) {
            throw new ReglaNegocioException("El cliente está inactivo: actívelo antes de refinanciar.");
        }

        String obs = "Refinanciamiento del préstamo #" + id + " (" + motivo + ")."
                + (o.observaciones() == null ? "" : " Notas anteriores: " + o.observaciones());
        long idNuevo = sp.refinanciarPrestamo(id, fecha, cierre, adicional, tasaNueva, primerCobro, motivo,
                "Refinanciamiento: el saldo pasa a un préstamo nuevo. " + motivo, obs, yo.id()).idPrestamoNuevo();

        Map<String, Object> det = new LinkedHashMap<>();
        det.put("id_prestamo_nuevo", idNuevo);
        det.put("capital_nuevo", capitalNuevo);
        det.put("capital_anterior", c.capitalPendiente());
        det.put("interes_capitalizado", interesCapitalizado);
        det.put("monto_adicional", adicional);
        det.put("interes_socios_capitalizado", interesSociosTotal);
        det.put("tasa_nueva", tasaNueva);
        det.put("motivo", motivo);
        bitacora.registrar(yo.id(), "REFINANCIAR_PRESTAMO", "prestamo", id, det);
        bitacora.registrar(yo.id(), "REFINANCIAR_PRESTAMO", "prestamo", idNuevo,
                Map.of("id_prestamo_original", id, "motivo", motivo));

        // Si el refinanciamiento es de una fecha pasada, se generan ya los meses que empezaron (idempotente).
        sp.devengarIntereses(hoy, yo.id());
        return detalle(idNuevo, yo);
    }

    private PrestamoResumen exigirOperar(long id, UsuarioActual yo) {
        PrestamoResumen r = resumen(id, yo);
        if (!r.puedoOperar()) {
            throw new ProhibidoException("Solo el titular del préstamo (" + r.titularCodigo()
                    + ") o el administrador pueden hacer esta operación.");
        }
        return r;
    }

    private static String vacio(String s) {
        return s == null || s.isBlank() ? null : s.trim();
    }
}
