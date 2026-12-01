// Formatos para Perú: soles, fechas cortas en español y tasas como porcentaje.

const soles = new Intl.NumberFormat('es-PE', { style: 'currency', currency: 'PEN', minimumFractionDigits: 2 })
const solesCorto = new Intl.NumberFormat('es-PE', { style: 'currency', currency: 'PEN', maximumFractionDigits: 0 })

export const dinero = (n: number | null | undefined) => soles.format(n ?? 0)
export const dineroCorto = (n: number | null | undefined) => {
  const v = n ?? 0
  return Number.isInteger(v) ? solesCorto.format(v) : soles.format(v)
}

export const tasa = (f: number | null | undefined) =>
  `${((f ?? 0) * 100).toLocaleString('es-PE', { maximumFractionDigits: 2 })} %`

/** 'AAAA-MM-DD' a Date local, sin el desfase de zona horaria de new Date('AAAA-MM-DD'). */
export function aFecha(iso: string) {
  const [a, m, d] = iso.slice(0, 10).split('-').map(Number)
  return new Date(a, m - 1, d)
}

const corta = new Intl.DateTimeFormat('es-PE', { day: 'numeric', month: 'short' })
const larga = new Intl.DateTimeFormat('es-PE', { day: 'numeric', month: 'short', year: 'numeric' })
const conHora = new Intl.DateTimeFormat('es-PE', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })

export function fecha(iso: string | null | undefined, conAnio = false) {
  if (!iso) return '—'
  const d = aFecha(iso)
  const mismoAnio = d.getFullYear() === new Date().getFullYear()
  return (conAnio || !mismoAnio ? larga : corta).format(d).replace('.', '')
}

const conDia = new Intl.DateTimeFormat('es-PE', { weekday: 'long', day: 'numeric', month: 'long' })
const conDiaAnio = new Intl.DateTimeFormat('es-PE', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })

/** 'AAAA-MM-DD' escrita en palabras: "sábado 28 de noviembre" (con el año si no es el actual). */
export function fechaEnPalabras(iso: string | null | undefined) {
  if (!iso || !/^\d{4}-\d{2}-\d{2}/.test(iso)) return ''
  const d = aFecha(iso)
  if (Number.isNaN(d.getTime())) return ''
  return (d.getFullYear() === new Date().getFullYear() ? conDia : conDiaAnio).format(d).replace(',', '')
}
export const fechaHora = (iso: string | null | undefined) => (iso ? conHora.format(new Date(iso)).replace('.', '') : '—')

/** Hoy en Lima como 'AAAA-MM-DD'. */
export function hoyISO() {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Lima' }).format(new Date())
}

/** Días desde hoy hasta la fecha (negativo si ya pasó). */
export function diasHasta(iso: string) {
  const hoy = aFecha(hoyISO())
  return Math.round((aFecha(iso).getTime() - hoy.getTime()) / 86_400_000)
}

export function cuandoCobrar(iso: string | null, diasAtraso: number) {
  if (diasAtraso > 0) return diasAtraso === 1 ? '1 día de atraso' : `${diasAtraso} días de atraso`
  if (!iso) return 'Sin cobros pendientes'
  const d = diasHasta(iso)
  if (d === 0) return 'Cobrar hoy'
  if (d === 1) return 'Cobrar mañana'
  if (d > 1 && d <= 7) return `Cobrar en ${d} días`
  return `Cobrar el ${fecha(iso)}`
}

export const nombreEstado: Record<string, string> = {
  ACTIVO: 'Activo',
  TERMINADO: 'Terminado',
  INCOBRABLE: 'Incobrable',
  ANULADO: 'Anulado',
}

export const nombreCargo: Record<string, string> = {
  MENSUAL: 'Interés del mes',
  MORA: 'Mora',
  CAMBIO_FECHA: 'Días extra por cambio de fecha',
  POR_DIAS: 'Interés por días (canceló antes)',
}

export const nombreOrigen: Record<string, string> = {
  INTERES_MENSUAL: 'Interés del mes',
  DEVOLUCION_CAPITAL: 'Capital devuelto',
  CAPITAL_INCOBRABLE: 'Capital de préstamo incobrable',
}

/** Convierte '15' o '15,5' (porcentaje escrito) a fracción 0.15. */
export function porcentajeAFraccion(s: string): number | undefined {
  const n = Number(s.replace(',', '.'))
  return s.trim() === '' || Number.isNaN(n) ? undefined : Math.round(n * 100) / 10000
}

export function aNumero(s: string): number {
  return Number(s.replace(',', '.'))
}

/**
 * Clave única para un envío (por ejemplo, cada vez que se abre el formulario de pago). crypto.randomUUID solo
 * existe con HTTPS; en la red de la casa (http://192.168...) se arma con crypto.getRandomValues, que sí está.
 */
export function nuevaClave(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function' && window.isSecureContext) return crypto.randomUUID()
  const b = new Uint8Array(16)
  crypto.getRandomValues(b)
  b[6] = (b[6] & 0x0f) | 0x40
  b[8] = (b[8] & 0x3f) | 0x80
  const h = Array.from(b, (x) => x.toString(16).padStart(2, '0')).join('')
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`
}