import { useState, type FormEvent } from 'react'
import { Navigate, useLocation, useNavigate } from 'react-router'
import { useSesion } from '../auth/Sesion'
import { AvisoError } from '../components/Estados'
import { EntradaClave } from '../components/EntradaClave'

export function Ingreso() {
  const { usuario, ingresar } = useSesion()
  const nav = useNavigate()
  const loc = useLocation()
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [error, setError] = useState<unknown>(null)
  const [enviando, setEnviando] = useState(false)

  if (usuario) return <Navigate to={usuario.debeCambiarPassword ? '/cambiar-clave' : '/'} replace />

  async function enviar(e: FormEvent) {
    e.preventDefault()
    setError(null)
    setEnviando(true)
    try {
      const u = await ingresar(email.trim(), password)
      const desde = (loc.state as { desde?: string } | null)?.desde ?? '/'
      nav(u.debeCambiarPassword ? '/cambiar-clave' : desde, { replace: true })
    } catch (err) {
      setError(err)
    } finally {
      setEnviando(false)
    }
  }

  return (
    <main className="ingreso">
      <div className="ingreso-caja">
        <div className="ingreso-pila" aria-hidden="true">
          <div /><div /><div /><div />
        </div>
        <h1>Préstamos de la familia</h1>
        <p className="bajada">Ingrese con su correo para ver sus cobros y lo que le corresponde.</p>
        <form className="formulario" onSubmit={enviar}>
          <label className="campo">
            <span>Correo</span>
            <input className="entrada" type="email" inputMode="email" autoComplete="username" required
              value={email} onChange={(e) => setEmail(e.target.value)} placeholder="nombre@prestamos.local" />
          </label>
          <label className="campo">
            <span>Contraseña</span>
            <EntradaClave autoComplete="current-password" required
              value={password} onChange={(e) => setPassword(e.target.value)} />
          </label>
          <AvisoError error={error} />
          <button className="boton boton-principal boton-ancho" disabled={enviando}>
            {enviando ? 'Ingresando…' : 'Ingresar'}
          </button>
        </form>
      </div>
    </main>
  )
}
