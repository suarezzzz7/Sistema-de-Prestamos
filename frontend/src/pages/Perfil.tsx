import { useState, type FormEvent } from 'react'
import { Link } from 'react-router'
import { cerrarSesiones, usePerfil, useUsuarios } from '../api/consultas'
import type { Usuario } from '../api/types'
import { useSesion } from '../auth/Sesion'
import { AvisoError, Cargando, errorDeCampo } from '../components/Estados'
import { Familiar } from '../components/Familiar'
import { useAvisar } from '../components/Notificacion'
import { porcentajeAFraccion, tasa } from '../lib/formato'
import { EntradaClave } from '../components/EntradaClave'

// Colores claros: el código del familiar se escribe en oscuro encima.
const COLORES = ['#FFFFFF', '#CCD0CF', '#D9E1F2', '#BFD3E6', '#FCE4D6', '#F4D6D6', '#E2EFDA', '#D5E8E4', '#FFF2CC', '#E4DCF0']

export function Perfil() {
  const { usuario, esAdmin } = useSesion()
  const familia = useUsuarios(true)
  const yo = familia.data?.find((u) => u.idUsuario === usuario?.idUsuario)

  return (
    <div style={{ maxWidth: '38rem' }}>
      <header className="encabezado">
        <div style={{ display: 'flex', alignItems: 'center', gap: 14 }}>
          {usuario && <Familiar codigo={usuario.codigo} />}
          <div>
            <h1>Mi perfil</h1>
            <p style={{ marginTop: 2 }}>{usuario?.email}</p>
          </div>
        </div>
      </header>

      {familia.isLoading && <Cargando filas={3} />}
      {yo && <FormPerfil key={`${yo.idUsuario}-${yo.tasaDefault}`} yo={yo} />}

      <FormClave />

      <CerrarSesiones />

      {esAdmin && (
        <section className="bloque" style={{ marginTop: 'var(--e-5)' }}>
          <h2 style={{ fontSize: 'var(--t-xl)' }}>Reglas de los demás familiares</h2>
          <p className="texto-suave" style={{ fontSize: 'var(--t-s)', margin: '6px 0 var(--e-4)' }}>
            Como administrador puede cambiar el porcentaje, el rol y la clave de cada uno.
          </p>
          <Link to="/admin?ver=usuarios" className="boton boton-secundario">Ver la familia</Link>
        </section>
      )}
    </div>
  )
}

function FormPerfil({ yo }: { yo: Usuario }) {
  const { refrescar, esAdmin } = useSesion()
  const [f, setF] = useState({
    nombres: yo.nombres,
    apellidos: yo.apellidos,
    telefono: yo.telefono ?? '',
    color: (yo.color ?? '#FFFFFF').toUpperCase(),
    tasa: String(Math.round(yo.tasaDefault * 10000) / 100),
  })
  const m = usePerfil()
  const avisar = useAvisar()
  const poner = (k: keyof typeof f) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value })
  const fraccion = porcentajeAFraccion(f.tasa)
  const tasaMala = fraccion === undefined || fraccion <= 0 || fraccion >= 1
  const err = (c: string) => errorDeCampo(m.error, c)

  async function enviar(e: FormEvent) {
    e.preventDefault()
    await m.mutateAsync({
      nombres: f.nombres.trim(),
      apellidos: f.apellidos.trim(),
      telefono: f.telefono.trim() || undefined,
      color: f.color,
      tasaDefault: fraccion,
    })
    await refrescar()
    avisar('Perfil guardado')
  }

  return (
    <form className="formulario" onSubmit={enviar}>
      <section className="bloque formulario">
        <h2 style={{ fontSize: 'var(--t-xl)' }}>Sus datos</h2>
        <div className="dos-columnas">
          <label className="campo">
            <span>Nombres</span>
            <input className="entrada" required maxLength={100} value={f.nombres} onChange={poner('nombres')} />
          </label>
          <label className="campo">
            <span>Apellidos</span>
            <input className="entrada" maxLength={100} value={f.apellidos} onChange={poner('apellidos')} />
          </label>
        </div>
        <label className="campo">
          <span>Teléfono</span>
          <input className="entrada" type="tel" inputMode="tel" maxLength={20} value={f.telefono} onChange={poner('telefono')} />
        </label>
        <fieldset className="campo" style={{ border: 0, padding: 0, margin: 0 }}>
          <span>Su color</span>
          <div className="colores">
            {COLORES.map((c) => (
              <button key={c} type="button" style={{ background: c }} aria-pressed={f.color === c} aria-label={`Color ${c}`}
                onClick={() => setF({ ...f, color: c })} />
            ))}
          </div>
          <small>Así lo reconocen en las listas de préstamos.</small>
        </fieldset>
      </section>

      <section className="bloque formulario">
        <div>
          <h2 style={{ fontSize: 'var(--t-xl)' }}>Su regla como socio</h2>
          <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 4 }}>
            Cuando pone dinero en el préstamo de otro familiar, cada mes él le paga este porcentaje sobre lo que usted puso,
            pague o no el cliente.
          </p>
        </div>
        <label className="campo">
          <span>Su interés mensual como socio (%)</span>
          <input className="entrada entrada-grande num" inputMode="decimal" required value={f.tasa} onChange={poner('tasa')}
            aria-invalid={tasaMala || !!err('tasaDefault')} style={{ maxWidth: '12rem' }} disabled={!esAdmin} />
          <small className={tasaMala || err('tasaDefault') ? 'error-campo' : undefined}>
            {err('tasaDefault') ?? (tasaMala
              ? 'Escriba un porcentaje entre 0 y 100, por ejemplo 10.'
              : `Hoy es ${tasa(yo.tasaDefault)}. Se propone al registrar préstamos nuevos; los ya registrados no cambian. No puede superar la tasa del cliente en cada préstamo.${esAdmin ? '' : ' Para cambiarla, pídaselo al administrador.'}`)}
          </small>
        </label>
      </section>

      <AvisoError error={m.error} />
      <button className="boton boton-principal" disabled={m.isPending || tasaMala || !f.nombres.trim()}>
        {m.isPending ? 'Guardando…' : 'Guardar cambios'}
      </button>
    </form>
  )
}

function FormClave() {
  const { cambiarClave } = useSesion()
  const avisar = useAvisar()
  const [actual, setActual] = useState('')
  const [nueva, setNueva] = useState('')
  const [repetir, setRepetir] = useState('')
  const [error, setError] = useState<unknown>(null)
  const [enviando, setEnviando] = useState(false)
  const noCoinciden = repetir.length > 0 && nueva !== repetir
  const corta = nueva.length > 0 && nueva.length < 8

  async function enviar(e: FormEvent) {
    e.preventDefault()
    if (nueva !== repetir || nueva.length < 8) return
    setError(null)
    setEnviando(true)
    try {
      await cambiarClave(actual, nueva)
      setActual('')
      setNueva('')
      setRepetir('')
      avisar('Contraseña cambiada')
    } catch (err) {
      setError(err)
    } finally {
      setEnviando(false)
    }
  }

  return (
    <form className="bloque formulario" style={{ marginTop: 'var(--e-5)' }} onSubmit={enviar}>
      <div>
        <h2 style={{ fontSize: 'var(--t-xl)' }}>Contraseña</h2>
        <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 4 }}>
          Al cambiarla se cierra la sesión en sus otros dispositivos.
        </p>
      </div>
      <label className="campo">
        <span>Contraseña actual</span>
        <EntradaClave autoComplete="current-password" required value={actual} onChange={(e) => setActual(e.target.value)} />
      </label>
      <div className="dos-columnas">
        <label className="campo">
          <span>Nueva</span>
          <EntradaClave autoComplete="new-password" required minLength={8} maxLength={72}
            aria-invalid={corta} value={nueva} onChange={(e) => setNueva(e.target.value)} />
          <small className={corta ? 'error-campo' : undefined}>Mínimo 8 caracteres.</small>
        </label>
        <label className="campo">
          <span>Repita la nueva</span>
          <EntradaClave autoComplete="new-password" required aria-invalid={noCoinciden}
            value={repetir} onChange={(e) => setRepetir(e.target.value)} />
          {noCoinciden && <small className="error-campo">No coinciden.</small>}
        </label>
      </div>
      <AvisoError error={error} />
      <button className="boton boton-secundario" disabled={enviando || noCoinciden || corta || !actual || !nueva}>
        {enviando ? 'Guardando…' : 'Cambiar contraseña'}
      </button>
    </form>
  )
}

/** v2.4: si perdió el celular o entró en un equipo ajeno, cierra la sesión en todos lados. */
function CerrarSesiones() {
  const { salir } = useSesion()
  const [confirmar, setConfirmar] = useState(false)
  const [enviando, setEnviando] = useState(false)
  const [error, setError] = useState<unknown>(null)

  async function cerrarTodo() {
    setError(null)
    setEnviando(true)
    try {
      await cerrarSesiones()
      salir()
    } catch (err) {
      setError(err)
      setEnviando(false)
    }
  }

  return (
    <section className="bloque formulario" style={{ marginTop: 'var(--e-5)' }}>
      <div>
        <h2 style={{ fontSize: 'var(--t-xl)' }}>Sesiones</h2>
        <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 4 }}>
          Si perdió su celular o entró desde un equipo ajeno, cierre la sesión en todos sus dispositivos. Después tendrá
          que ingresar de nuevo con su correo y contraseña, también en este.
        </p>
      </div>
      <AvisoError error={error} />
      {confirmar ? (
        <div className="acciones">
          <button type="button" className="boton boton-peligro" disabled={enviando} onClick={cerrarTodo}>
            {enviando ? 'Cerrando…' : 'Sí, cerrar en todos'}
          </button>
          <button type="button" className="boton boton-borde" disabled={enviando} onClick={() => setConfirmar(false)}>Cancelar</button>
        </div>
      ) : (
        <button type="button" className="boton boton-secundario" onClick={() => setConfirmar(true)}>
          Cerrar sesión en todos mis dispositivos
        </button>
      )}
    </section>
  )
}