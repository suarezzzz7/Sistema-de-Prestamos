// Envoltorio de fetch: agrega el token, convierte los errores del backend (ApiError)
// en excepciones con mensaje en español y avisa a la sesión si el token ya no sirve.

const CLAVE_TOKEN = 'prestamos.token'

export class ErrorApi extends Error {
  estado: number
  codigo?: string
  campos?: Record<string, string>
  constructor(estado: number, mensaje: string, codigo?: string, campos?: Record<string, string>) {
    super(mensaje)
    this.estado = estado
    this.codigo = codigo
    this.campos = campos
  }
}

type Oyente = (evento: 'sin-sesion' | 'debe-cambiar') => void
let oyente: Oyente | null = null
export function alPerderSesion(fn: Oyente) {
  oyente = fn
}

export const token = {
  leer: () => localStorage.getItem(CLAVE_TOKEN),
  guardar: (t: string) => localStorage.setItem(CLAVE_TOKEN, t),
  borrar: () => localStorage.removeItem(CLAVE_TOKEN),
}

type Params = Record<string, string | number | boolean | null | undefined>

/** Avisa al marco de la app si la red falló o volvió (para el aviso "Sin conexión"). */
export const EVENTO_RED = 'prestamos:red'
function avisarRed(hayRed: boolean) {
  window.dispatchEvent(new CustomEvent(EVENTO_RED, { detail: hayRed }))
}

function url(ruta: string, params?: Params) {
  const q = new URLSearchParams()
  for (const [k, v] of Object.entries(params ?? {})) {
    if (v !== undefined && v !== null && v !== '') q.set(k, String(v))
  }
  const s = q.toString()
  return `/api${ruta}${s ? `?${s}` : ''}`
}

async function pedir<T>(metodo: string, ruta: string, cuerpo?: unknown, params?: Params): Promise<T> {
  const headers: Record<string, string> = {}
  const t = token.leer()
  if (t) headers.Authorization = `Bearer ${t}`
  if (cuerpo !== undefined) headers['Content-Type'] = 'application/json'

  let res: Response
  try {
    res = await fetch(url(ruta, params), {
      method: metodo,
      headers,
      body: cuerpo === undefined ? undefined : JSON.stringify(cuerpo),
    })
  } catch {
    avisarRed(false)
    throw new ErrorApi(0, 'No hay conexión con el servidor. Revise que el backend esté encendido y que esté en la misma red.')
  }
  avisarRed(true)

  if (res.status === 204) return undefined as T
  const texto = await res.text()
  const datos = texto ? safeJson(texto) : null

  if (!res.ok) {
    const d = (datos ?? {}) as { mensaje?: string; codigo?: string; campos?: Record<string, string> }
    if (res.status === 401 && !ruta.startsWith('/auth/login')) oyente?.('sin-sesion')
    if (res.status === 403 && d.codigo === 'DEBE_CAMBIAR_PASSWORD') oyente?.('debe-cambiar')
    const mensaje =
      d.mensaje ??
      (res.status === 401
        ? 'Su sesión terminó. Vuelva a ingresar.'
        : res.status >= 500
          ? 'El servidor tuvo un problema. Intente de nuevo en un momento.'
          : `La operación no se pudo completar (${res.status}).`)
    throw new ErrorApi(res.status, mensaje, d.codigo, d.campos)
  }
  return datos as T
}

function safeJson(t: string): unknown {
  try {
    return JSON.parse(t)
  } catch {
    return null
  }
}

export const api = {
  get: <T>(ruta: string, params?: Params) => pedir<T>('GET', ruta, undefined, params),
  post: <T>(ruta: string, cuerpo?: unknown, params?: Params) => pedir<T>('POST', ruta, cuerpo ?? {}, params),
  put: <T>(ruta: string, cuerpo: unknown) => pedir<T>('PUT', ruta, cuerpo),
  patch: <T>(ruta: string, cuerpo: unknown) => pedir<T>('PATCH', ruta, cuerpo),
}

/** Descarga un archivo del backend (PDF o Excel) con el token de la sesión. */
export async function pedirArchivo(ruta: string, params?: Params): Promise<{ blob: Blob; nombre: string }> {
  const headers: Record<string, string> = {}
  const t = token.leer()
  if (t) headers.Authorization = `Bearer ${t}`
  let res: Response
  try {
    res = await fetch(url(ruta, params), { headers })
  } catch {
    throw new ErrorApi(0, 'No hay conexión con el servidor. Revise que el backend esté encendido y que esté en la misma red.')
  }
  if (!res.ok) {
    const d = (safeJson(await res.text()) ?? {}) as { mensaje?: string; codigo?: string }
    if (res.status === 401) oyente?.('sin-sesion')
    throw new ErrorApi(res.status, d.mensaje ?? `No se pudo generar el documento (${res.status}).`, d.codigo)
  }
  const cd = res.headers.get('Content-Disposition') ?? ''
  const m = /filename\*=UTF-8''([^;]+)/i.exec(cd) ?? /filename="?([^";]+)"?/i.exec(cd)
  const nombre = m ? decodeURIComponent(m[1]) : 'documento'
  return { blob: await res.blob(), nombre }
}
