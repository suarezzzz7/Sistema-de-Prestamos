import { Component, type ErrorInfo, type ReactNode } from 'react'

/** Si una pantalla falla por un error inesperado, muestra un aviso en vez de dejar la app en blanco. */
export class LimiteDeErrores extends Component<{ children: ReactNode; enLinea?: boolean }, { error: Error | null }> {
  state = { error: null as Error | null }

  static getDerivedStateFromError(error: Error) {
    return { error }
  }

  componentDidCatch(error: Error, info: ErrorInfo) {
    console.error('Error en la pantalla', error, info.componentStack)
  }

  render() {
    if (!this.state.error) return this.props.children
    const Caja = this.props.enLinea ? 'div' : 'main'
    return (
      <Caja className={`pantalla-aviso${this.props.enLinea ? ' en-linea' : ''}`} role="alert">
        <div>
          <h1>Algo salió mal</h1>
          <p>La pantalla tuvo un problema. Sus datos están guardados en el servidor; recargar suele resolverlo.</p>
          <div className="acciones">
            <button type="button" className="boton boton-principal" onClick={() => location.reload()}>Recargar</button>
            <button type="button" className="boton" onClick={() => location.assign('/')}>Ir al inicio</button>
          </div>
        </div>
      </Caja>
    )
  }
}

/** Pantalla mientras se confirma la sesión guardada. */
export function Cargando() {
  return (
    <main className="pantalla-aviso" aria-busy="true">
      <div className="girador" role="status"><span className="solo-lector">Cargando…</span></div>
    </main>
  )
}

/** Sin conexión con el servidor al abrir la app: se ofrece reintentar sin cerrar la sesión. */
export function SinConexion({ reintentar }: { reintentar: () => void }) {
  return (
    <main className="pantalla-aviso" role="alert">
      <div>
        <h1>No hay conexión</h1>
        <p>No se pudo hablar con el servidor. Revise su internet o que el sistema esté encendido.</p>
        <div className="acciones">
          <button type="button" className="boton boton-principal" onClick={reintentar}>Reintentar</button>
        </div>
      </div>
    </main>
  )
}
