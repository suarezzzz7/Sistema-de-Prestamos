import type { ReactNode } from 'react'
import { ErrorApi } from '../api/cliente'

export function Cargando({ filas = 4 }: { filas?: number }) {
  return (
    <div aria-busy="true" aria-label="Cargando" style={{ display: 'grid', gap: 10 }}>
      {Array.from({ length: filas }, (_, i) => (
        <div key={i} className="esqueleto" style={{ height: 64, opacity: 1 - i * 0.18 }} />
      ))}
    </div>
  )
}

export function mensajeDe(e: unknown) {
  if (e instanceof ErrorApi) return e.message
  if (e instanceof Error) return e.message
  return 'Ocurrió un error inesperado.'
}

export function AvisoError({ error, reintentar }: { error: unknown; reintentar?: () => void }) {
  if (!error) return null
  return (
    <div className="aviso aviso-error" role="alert">
      {mensajeDe(error)}
      {reintentar && (
        <>
          {' '}
          <button type="button" className="boton boton-chico boton-borde" style={{ marginLeft: 8 }} onClick={reintentar}>
            Reintentar
          </button>
        </>
      )}
    </div>
  )
}

export function Vacio({ titulo, children, accion }: { titulo: string; children?: ReactNode; accion?: ReactNode }) {
  return (
    <div className="vacio">
      <h3>{titulo}</h3>
      {children && <p>{children}</p>}
      {accion}
    </div>
  )
}

/** Mensaje del campo que el backend rechazó, si lo hay. */
export function errorDeCampo(e: unknown, campo: string) {
  return e instanceof ErrorApi ? e.campos?.[campo] : undefined
}
