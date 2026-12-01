import { useState, type FormEvent } from 'react'
import { Navigate, useNavigate } from 'react-router'
import { useSesion } from '../auth/Sesion'
import { AvisoError, errorDeCampo } from '../components/Estados'
import { useAvisar } from '../components/Notificacion'
import { EntradaClave } from '../components/EntradaClave'

/** Obligatoria en el primer ingreso; también se llega desde Mi perfil. */
export function CambiarClave() {
  const { usuario, cambiarClave, salir } = useSesion()
  const nav = useNavigate()
  const avisar = useAvisar()
  const [actual, setActual] = useState('')
  const [nueva, setNueva] = useState('')
  const [repetir, setRepetir] = useState('')
  const [error, setError] = useState<unknown>(null)
  const [enviando, setEnviando] = useState(false)

  if (!usuario) return <Navigate to="/ingresar" replace />
  const obligatoria = usuario.debeCambiarPassword
  const noCoinciden = repetir.length > 0 && nueva !== repetir
  const corta = nueva.length > 0 && nueva.length < 8

  async function enviar(e: FormEvent) {
    e.preventDefault()
    if (nueva !== repetir || nueva.length < 8) return
    setError(null)
    setEnviando(true)
    try {
      await cambiarClave(actual, nueva)
      avisar('Contraseña cambiada')
      nav('/', { replace: true })
    } catch (err) {
      setError(err)
    } finally {
      setEnviando(false)
    }
  }

  return (
    <main className="ingreso">
      <div className="ingreso-caja">
        <h1 style={{ fontSize: 'var(--t-3xl)' }}>
          {obligatoria ? `Hola, ${usuario.nombres}. Elija su contraseña` : 'Cambiar contraseña'}
        </h1>
        <p className="bajada">
          {obligatoria
            ? 'La contraseña que le dieron es temporal. Cree una propia de al menos 8 caracteres para continuar.'
            : 'Al cambiarla se cierra la sesión en sus otros dispositivos.'}
        </p>
        <form className="formulario" onSubmit={enviar}>
          <label className="campo">
            <span>{obligatoria ? 'Contraseña temporal' : 'Contraseña actual'}</span>
            <EntradaClave autoComplete="current-password" required
              value={actual} onChange={(e) => setActual(e.target.value)} />
          </label>
          <label className="campo">
            <span>Nueva contraseña</span>
            <EntradaClave autoComplete="new-password" required minLength={8} maxLength={72}
              aria-invalid={corta || !!errorDeCampo(error, 'passwordNueva')}
              value={nueva} onChange={(e) => setNueva(e.target.value)} />
            <small className={corta ? 'error-campo' : undefined}>
              {errorDeCampo(error, 'passwordNueva') ?? 'Mínimo 8 caracteres.'}
            </small>
          </label>
          <label className="campo">
            <span>Repita la nueva contraseña</span>
            <EntradaClave autoComplete="new-password" required
              aria-invalid={noCoinciden} value={repetir} onChange={(e) => setRepetir(e.target.value)} />
            {noCoinciden && <small className="error-campo">Las contraseñas no coinciden.</small>}
          </label>
          <AvisoError error={error} />
          <button className="boton boton-principal boton-ancho" disabled={enviando || noCoinciden || corta}>
            {enviando ? 'Guardando…' : 'Guardar contraseña'}
          </button>
          {obligatoria ? (
            <button type="button" className="boton boton-borde boton-ancho" onClick={salir}>Salir</button>
          ) : (
            <button type="button" className="boton boton-borde boton-ancho" onClick={() => nav(-1)}>Cancelar</button>
          )}
        </form>
      </div>
    </main>
  )
}
