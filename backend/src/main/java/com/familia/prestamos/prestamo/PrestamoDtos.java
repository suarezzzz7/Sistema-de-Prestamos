package com.familia.prestamos.prestamo;

import jakarta.validation.Valid;
import jakarta.validation.constraints.DecimalMax;
import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.Digits;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.util.List;

public final class PrestamoDtos {
    private PrestamoDtos() {}

    /** Fila de v_prestamo_resumen más datos del préstamo y el papel del usuario en él. */
    public record PrestamoResumen(
            long idPrestamo, long idCliente, String cliente, long idTitular, String titularCodigo, String titularNombre,
            String estado, BigDecimal capitalTotal, BigDecimal tasaCliente, LocalDate fechaDesembolso,
            LocalDate fechaPrimerCobro, int diaCobro, String observaciones,
            BigDecimal capitalSocios, BigDecimal capitalPropioTitular, BigDecimal capitalPagado,
            BigDecimal capitalPendiente, BigDecimal interesGenerado, BigDecimal interesPagado,
            BigDecimal interesPendiente, BigDecimal moraProyectada, LocalDate fechaProximoCobro, long diasAtraso,
            long periodosGenerados, BigDecimal totalParaPonerseAlDia, BigDecimal totalParaCancelar,
            /** TITULAR, SOCIO o ADMINISTRADOR (lo ve por ser administrador). */
            String miRol, boolean puedoOperar) {}

    /** Fila de v_fondeo_saldo: la parte de cada socio. */
    public record Fondeo(long idFondeo, long idPrestamo, long idSocio, String socioCodigo, String socioNombre,
                         BigDecimal capitalAportado, BigDecimal tasaSocio, BigDecimal capitalEnPrestamo,
                         BigDecimal capitalReconocido, BigDecimal interesGanado,
                         BigDecimal pendienteDeCobrarAlTitular, BigDecimal cobradoAlTitular) {}

    public record Cargo(long idCargo, long idPeriodo, String tipo, BigDecimal capitalBase, BigDecimal tasaMensual,
                        LocalDate fechaDesde, LocalDate fechaHasta, Integer dias, BigDecimal monto, BigDecimal saldo,
                        Long idPagoOrigen, String estado, String motivoAnulacion) {}

    public record Periodo(long idPeriodo, int numero, LocalDate fechaInicio, LocalDate fechaVencimiento,
                          List<Cargo> cargos) {}

    public record HistorialEstado(long idHistorial, String estadoAnterior, String estadoNuevo, String motivo,
                                  String usuario, LocalDateTime fechaCambio) {}

    public record PagoHistorial(long idPago, long idPrestamo, LocalDate fechaPago, BigDecimal montoRecibido,
                                BigDecimal aplicadoInteres, BigDecimal aplicadoCapital, BigDecimal excedente,
                                String estado, String motivoAnulacion, String registradoPor,
                                LocalDateTime fechaRegistro) {}

    public record Obligacion(long idObligacion, long idPrestamo, String cliente, long idDeudor, String deudorCodigo,
                             long idAcreedor, String acreedorCodigo, String origen, Integer numeroPeriodo,
                             BigDecimal capitalBase, BigDecimal tasaSocio, BigDecimal monto,
                             LocalDate fechaGeneracion, String estado, LocalDate fechaLiquidacion,
                             /** v2.5: si esta deuda de interés pasó como capital del socio a un préstamo refinanciado, cuál. */
                             Long capitalizadoEnPrestamo) {}

    /** Un refinanciamiento: une el préstamo que se cerró con el que lo reemplaza (v2.3). */
    public record Refinanciamiento(long idRefinanciamiento, long idPrestamoOriginal, long idPrestamoNuevo,
                                   long idPagoCierre, LocalDate fecha, BigDecimal capitalAnterior,
                                   BigDecimal interesCapitalizado, BigDecimal montoAdicional,
                                   /** v2.5: interés que el titular debía a los socios y pasó a su capital en el nuevo. */
                                   BigDecimal interesSociosCapitalizado,
                                   BigDecimal tasaAnterior, BigDecimal tasaNueva, String motivo, String usuario,
                                   LocalDateTime fechaRegistro) {}

    /** v2.5: por socio, el interés pendiente que pasó a su capital al refinanciar. */
    public record InteresSocioCapitalizado(String socioCodigo, String socioNombre, BigDecimal monto) {}

    /** Una línea del historial de cambios (log_auditoria explicado en palabras). */
    public record Cambio(long idLog, LocalDateTime fechaHora, String usuarioCodigo, String usuarioNombre,
                         String accion, String tipo, String descripcion, Long idPrestamo, String cliente,
                         String ipOrigen) {}

    public record PrestamoDetalle(PrestamoResumen resumen, List<Fondeo> socios, List<Periodo> periodos,
                                  List<PagoHistorial> pagos, List<Obligacion> obligaciones,
                                  List<HistorialEstado> historial,
                                  /** Si este préstamo se refinanció: a qué préstamo pasó. */
                                  Refinanciamiento refinanciadoA,
                                  /** Si este préstamo nació de un refinanciamiento: de cuál viene. */
                                  Refinanciamiento vieneDe,
                                  /** Quién registró, editó o anuló qué (solo para el administrador; vacío para los demás). */
                                  List<Cambio> cambios,
                                  /** Lo que el cliente pagó de más y lo que ya se le devolvió (v2.4). */
                                  Excedente excedente,
                                  /** v2.5: interés de socios que pasó a capital en el refinanciamiento de/hacia este préstamo. */
                                  List<InteresSocioCapitalizado> interesSociosCapitalizado) {}

    /** Excedente del préstamo: pagado de más en pagos vigentes, devuelto y lo que queda por devolver (v2.4). */
    public record Excedente(BigDecimal total, BigDecimal devuelto, BigDecimal disponible,
                            List<DevolucionExcedente> devoluciones) {}

    public record DevolucionExcedente(long idDevolucion, BigDecimal monto, LocalDate fecha, String motivo,
                                      String usuario, LocalDateTime fechaRegistro) {}

    public record Cotizacion(long idPrestamo, LocalDate fecha, BigDecimal capitalPendiente,
                             BigDecimal interesPendiente, BigDecimal moraProyectada,
                             BigDecimal totalParaPonerseAlDia, BigDecimal totalParaCancelar,
                             BigDecimal descuentoPorDias, int diasDelMes) {}

    public record AgendaItem(long idPrestamo, String cliente, String titularCodigo, long idTitular,
                             LocalDate fechaProximoCobro, long diasAtraso, BigDecimal capitalPendiente,
                             BigDecimal interesPendiente, BigDecimal moraProyectada,
                             BigDecimal totalParaPonerseAlDia, BigDecimal interesMesSiguiente) {}

    // ---------------- Solicitudes ----------------

    public record SocioRequest(
            @NotNull Long idSocio,
            @NotNull @DecimalMin(value = "0.01") @Digits(integer = 10, fraction = 2) BigDecimal capitalAportado,
            /** Si no se envía, se usa la tasa por defecto del socio (usuario.tasa_default). */
            @DecimalMin(value = "0.0001") @DecimalMax(value = "0.9999") BigDecimal tasaSocio) {}

    public record CrearPrestamoRequest(
            @NotNull Long idCliente,
            /** Solo el administrador puede registrar un préstamo a nombre de otro titular. */
            Long idTitular,
            @NotNull @DecimalMin(value = "0.01") @Digits(integer = 10, fraction = 2) BigDecimal capitalTotal,
            /** Si no se envía, se usa el parámetro TASA_CLIENTE_DEFAULT. */
            @DecimalMin(value = "0.0001") @DecimalMax(value = "0.9999") BigDecimal tasaCliente,
            @NotNull LocalDate fechaDesembolso,
            /** Si no se envía, es el mismo día del mes siguiente al desembolso. */
            LocalDate fechaPrimerCobro,
            String observaciones,
            @Valid List<SocioRequest> socios) {}

    public record PagoRequest(
            /** Si no se envía, hoy. */
            LocalDate fechaPago,
            @NotNull @DecimalMin(value = "0.01") @Digits(integer = 10, fraction = 2) BigDecimal monto,
            @Size(max = 1000) String observaciones,
            /** true para registrar igual un pago que parece repetido (mismo monto y fecha hace pocos minutos). */
            Boolean confirmarDuplicado,
            /**
             * v2.4: clave única que la app genera cada vez que abre el formulario de pago. Si llega dos veces
             * (doble toque, reintento sin señal), se devuelve el pago ya registrado en vez de crear otro.
             */
            @Size(max = 64) @Pattern(regexp = "^[A-Za-z0-9-]*$") String claveIdempotencia) {}

    public record DevolverExcedenteRequest(
            @NotNull @DecimalMin(value = "0.01") @Digits(integer = 10, fraction = 2) BigDecimal monto,
            /** Si no se envía, hoy. */
            LocalDate fecha,
            @NotBlank @Size(max = 300) String motivo) {}

    public record MotivoRequest(@NotBlank @Size(max = 300) String motivo) {}

    public record CambioFechaRequest(@NotNull LocalDate nuevaFecha, @NotBlank @Size(max = 300) String motivo) {}

    public record ObservacionesRequest(String observaciones) {}

    public record RefinanciarRequest(
            /** Fecha del refinanciamiento; si no se envía, hoy. */
            LocalDate fecha,
            /** Dinero nuevo que se le entrega al cliente además del saldo (0 si no recibe más). */
            @DecimalMin(value = "0.00") @Digits(integer = 10, fraction = 2) BigDecimal montoAdicional,
            /** Tasa mensual del préstamo nuevo; si no se envía, la misma del original. */
            @DecimalMin(value = "0.0001") @DecimalMax(value = "0.9999") BigDecimal tasaCliente,
            /** Primer cobro del préstamo nuevo; si no se envía, el mismo día del mes siguiente. */
            LocalDate fechaPrimerCobro,
            @NotBlank @Size(max = 250) String motivo) {}

    public record PagoRegistrado(PagoHistorial pago, PrestamoResumen prestamo) {}
}
