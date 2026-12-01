// Tipos que devuelve el backend (records de Java serializados por Jackson).
// Los BigDecimal llegan como number y las fechas como 'AAAA-MM-DD'.

export type Rol = 'ADMINISTRADOR' | 'PRESTAMISTA'
export type EstadoPrestamo = 'ACTIVO' | 'TERMINADO' | 'INCOBRABLE' | 'ANULADO'
export type MiRol = 'TITULAR' | 'SOCIO' | 'ADMINISTRADOR'

export interface UsuarioSesion {
  idUsuario: number
  codigo: string
  nombres: string
  apellidos: string
  email: string
  rol: Rol
  color: string | null
  tasaDefault: number
  debeCambiarPassword: boolean
}

export interface LoginResponse {
  token: string
  tipo: string
  expira: string
  usuario: UsuarioSesion
}

export interface Usuario {
  idUsuario: number
  codigo: string
  nombres: string
  apellidos: string
  email: string
  telefono: string | null
  rol: Rol
  tasaDefault: number
  color: string | null
  activo: boolean
  debeCambiarPassword: boolean
  ultimoAcceso: string | null
}

export interface PasswordTemporal {
  idUsuario: number
  passwordTemporal: string
}

export interface Cliente {
  idCliente: number
  dni: string | null
  nombres: string
  apellidos: string | null
  apodo: string | null
  idClienteReferente: number | null
  referente: string | null
  telefono: string | null
  direccion: string | null
  observaciones: string | null
  activo: boolean
  idUsuarioRegistro: number
  registradoPor: string
  fechaRegistro: string
  prestamosActivos: number
  capitalPendienteTotal: number
}

export interface ClienteRequest {
  dni?: string
  nombres: string
  apellidos?: string
  apodo?: string
  idClienteReferente?: number | null
  telefono?: string
  direccion?: string
  observaciones?: string
}

export interface PrestamoResumen {
  idPrestamo: number
  idCliente: number
  cliente: string
  idTitular: number
  titularCodigo: string
  titularNombre: string
  estado: EstadoPrestamo
  capitalTotal: number
  tasaCliente: number
  fechaDesembolso: string
  fechaPrimerCobro: string
  diaCobro: number
  observaciones: string | null
  capitalSocios: number
  capitalPropioTitular: number
  capitalPagado: number
  capitalPendiente: number
  interesGenerado: number
  interesPagado: number
  interesPendiente: number
  moraProyectada: number
  fechaProximoCobro: string | null
  diasAtraso: number
  periodosGenerados: number
  totalParaPonerseAlDia: number
  totalParaCancelar: number
  miRol: MiRol
  puedoOperar: boolean
}

export interface Fondeo {
  idFondeo: number
  idPrestamo: number
  idSocio: number
  socioCodigo: string
  socioNombre: string
  capitalAportado: number
  tasaSocio: number
  capitalEnPrestamo: number
  capitalReconocido: number
  interesGanado: number
  pendienteDeCobrarAlTitular: number
  cobradoAlTitular: number
}

export interface Cargo {
  idCargo: number
  idPeriodo: number
  tipo: 'MENSUAL' | 'MORA' | 'CAMBIO_FECHA' | 'POR_DIAS' | string
  capitalBase: number
  tasaMensual: number
  fechaDesde: string
  fechaHasta: string
  dias: number | null
  monto: number
  saldo: number
  idPagoOrigen: number | null
  estado: string
  motivoAnulacion: string | null
}

export interface Periodo {
  idPeriodo: number
  numero: number
  fechaInicio: string
  fechaVencimiento: string
  cargos: Cargo[]
}

export interface HistorialEstado {
  idHistorial: number
  estadoAnterior: string | null
  estadoNuevo: string
  motivo: string | null
  usuario: string
  fechaCambio: string
}

export interface PagoHistorial {
  idPago: number
  idPrestamo: number
  fechaPago: string
  montoRecibido: number
  aplicadoInteres: number
  aplicadoCapital: number
  excedente: number
  estado: string
  motivoAnulacion: string | null
  registradoPor: string
  fechaRegistro: string
}

export interface Obligacion {
  idObligacion: number
  idPrestamo: number
  cliente: string
  idDeudor: number
  deudorCodigo: string
  idAcreedor: number
  acreedorCodigo: string
  origen: 'INTERES_MENSUAL' | 'DEVOLUCION_CAPITAL' | 'CAPITAL_INCOBRABLE' | string
  numeroPeriodo: number | null
  capitalBase: number
  tasaSocio: number
  monto: number
  fechaGeneracion: string
  estado: 'PENDIENTE' | 'LIQUIDADA' | 'ANULADA'
  fechaLiquidacion: string | null
  /** v2.5: préstamo refinanciado al que pasó esta deuda de interés como capital del socio. */
  capitalizadoEnPrestamo: number | null
}

export interface Refinanciamiento {
  idRefinanciamiento: number
  idPrestamoOriginal: number
  idPrestamoNuevo: number
  idPagoCierre: number
  fecha: string
  capitalAnterior: number
  interesCapitalizado: number
  montoAdicional: number
  /** v2.5: interés que se debía a los socios y pasó a su capital en el préstamo nuevo. */
  interesSociosCapitalizado: number
  tasaAnterior: number
  tasaNueva: number
  motivo: string
  usuario: string
  fechaRegistro: string
}

/** Una línea del historial de cambios (quién registró, editó o anuló qué). */
export interface Cambio {
  idLog: number
  fechaHora: string
  usuarioCodigo: string | null
  usuarioNombre: string | null
  accion: string
  tipo: 'PAGO' | 'PRESTAMO' | 'OTRO'
  descripcion: string
  idPrestamo: number | null
  cliente: string | null
  ipOrigen: string | null
}

export interface PrestamoDetalle {
  resumen: PrestamoResumen
  socios: Fondeo[]
  periodos: Periodo[]
  pagos: PagoHistorial[]
  obligaciones: Obligacion[]
  historial: HistorialEstado[]
  /** Si se refinanció: a qué préstamo pasó el saldo. */
  refinanciadoA: Refinanciamiento | null
  /** Si nació de un refinanciamiento: de qué préstamo viene. */
  vieneDe: Refinanciamiento | null
  /** Solo para el administrador. */
  cambios: Cambio[]
  /** Lo que el cliente pagó de más y lo que ya se le devolvió (v2.4). */
  excedente: Excedente
  /** v2.5: por socio, interés pendiente que pasó a su capital en el refinanciamiento. */
  interesSociosCapitalizado: { socioCodigo: string; socioNombre: string; monto: number }[]
}

export interface DevolucionExcedente {
  idDevolucion: number
  monto: number
  fecha: string
  motivo: string
  usuario: string
  fechaRegistro: string
}

export interface Excedente {
  total: number
  devuelto: number
  disponible: number
  devoluciones: DevolucionExcedente[]
}

export interface RefinanciarRequest {
  fecha?: string
  montoAdicional?: number
  tasaCliente?: number
  fechaPrimerCobro?: string
  motivo: string
}

export interface ReporteMensual {
  mes: string
  paraQuien: string
  interesCobrado: number
  moraCobrada: number
  capitalDevuelto: number
  excedente: number
  pagos: number
  interesParaSocios: number
  interesComoSocio: number
  ganancia: number
  capitalPrestado: number
  prestamosNuevos: number
  refinanciamientos: number
  interesCapitalizado: number
  porPrestamo: { idPrestamo: number; cliente: string; titularCodigo: string; pagos: number; interes: number; capital: number }[]
  ultimosMeses: { mes: string; interes: number; capital: number }[]
  /** v2.4: lo que de verdad pasó de mano en el mes. */
  interesPagadoASocios: number
  interesRecibidoComoSocio: number
  gananciaEnCaja: number
  excedenteDevuelto: number
}

export interface Cotizacion {
  idPrestamo: number
  fecha: string
  capitalPendiente: number
  interesPendiente: number
  moraProyectada: number
  totalParaPonerseAlDia: number
  totalParaCancelar: number
  // Si cancela todo antes de cumplir el mes: lo que se le descuenta y los días que tuvo el dinero
  descuentoPorDias: number
  diasDelMes: number
}

export interface AgendaItem {
  idPrestamo: number
  cliente: string
  titularCodigo: string
  idTitular: number
  fechaProximoCobro: string | null
  diasAtraso: number
  capitalPendiente: number
  interesPendiente: number
  moraProyectada: number
  totalParaPonerseAlDia: number
  interesMesSiguiente: number
}

export interface PagoRegistrado {
  pago: PagoHistorial
  prestamo: PrestamoResumen
}

export interface SocioRequest {
  idSocio: number
  capitalAportado: number
  tasaSocio?: number
}

export interface CrearPrestamoRequest {
  idCliente: number
  idTitular?: number
  capitalTotal: number
  tasaCliente?: number
  fechaDesembolso: string
  fechaPrimerCobro?: string
  observaciones?: string
  socios: SocioRequest[]
}

export interface CuentaFamiliar {
  idDeudor: number
  deudorCodigo: string
  idAcreedor: number
  acreedorCodigo: string
  interesPendiente: number
  capitalPendiente: number
  totalPendiente: number
  deudaMasAntigua: string | null
}

export interface ResultadoLiquidacion {
  cantidad: number
  total: number
}

export interface DashboardUsuario {
  idUsuario: number
  codigo: string
  nombre: string
  prestamosActivosTitular: number
  prestamosActivosSocio: number
  capitalPropioEnCalle: number
  capitalEnPrestamosDeOtros: number
  interesCobradoAClientes: number
  interesQuePagaASocios: number
  interesGanadoComoSocio: number
  porCobrarAFamilia: number
  porPagarAFamilia: number
  gananciaNeta: number
  prestamosAtrasados: number
}

export interface DashboardGlobal {
  prestamosActivos: number
  prestamosTerminados: number
  prestamosIncobrables: number
  capitalEnCalle: number
  interesPorCobrar: number
  moraPorCobrar: number
  capitalPerdido: number
  interesCobradoTotal: number
  prestamosAtrasados: number
}

export interface PanelAdministrador {
  global: DashboardGlobal
  familiares: DashboardUsuario[]
}

export interface Auditoria {
  idLog: number
  usuario: string | null
  accion: string
  entidad: string
  idEntidad: number | null
  detalleJson: string | null
  ipOrigen: string | null
  fechaHora: string
}

export interface ResultadoDevengo {
  fechaCorte: string
  ejecutado: boolean
  periodosNuevos: number
  mensaje: string
}

export interface EstadoSistema {
  versionEsquema: string
  ultimoDevengo: string | null
  erroresUltimoDevengo: number
  ultimoRespaldo: string | null
  archivoUltimoRespaldo: string | null
  diasSinRespaldo: number | null
  respaldosGuardados: number
  carpetaRespaldos: string
  /** v2.4: más de un día sin calcular intereses. */
  devengoAtrasado: boolean
  ultimoFalloDevengo: string | null
}

export interface Parametro {
  clave: string
  valor: string
  descripcion: string
}

/** Lo cobrado a clientes en un mes: interés (con mora) y capital devuelto. */
export interface CobroMensual {
  mes: string // AAAA-MM
  interes: number
  capital: number
}
