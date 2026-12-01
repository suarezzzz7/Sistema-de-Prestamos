import { BarrasFamilia, GraficoCobros } from '../components/Graficos'
import { useState, type FormEvent } from 'react'
import { Link, useSearchParams } from 'react-router'
import {
  useActivoUsuario, useActualizarUsuario, useAuditoria, useCambios, useCrearUsuario, useDevengo, useEstadoSistema, useGuardarParametro,
  usePanelAdmin, useParametros, useRestablecerClave, useUsuarios,
} from '../api/consultas'
import type { PasswordTemporal, ResultadoDevengo, Usuario } from '../api/types'
import { useSesion } from '../auth/Sesion'
import { AvisoError, Cargando } from '../components/Estados'
import { Familiar } from '../components/Familiar'
import { Hoja } from '../components/Hoja'
import { IconoMasSimple } from '../components/Iconos'
import { useAvisar } from '../components/Notificacion'
import { dinero, fechaHora, hoyISO, porcentajeAFraccion, tasa } from '../lib/formato'

const PESTANAS = [
  ['resumen', 'Resumen'],
  ['usuarios', 'Familia'],
  ['intereses', 'Intereses'],
  ['cambios', 'Historial de cambios'],
  ['sistema', 'Sistema'],
  ['bitacora', 'Bitácora técnica'],
] as const

export function Admin() {
  const [params, setParams] = useSearchParams()
  const p = params.get('ver') ?? 'resumen'
  return (
    <>
      <header className="encabezado">
        <div>
          <h1>Administración</h1>
          <p>Lo que ve y puede hacer el administrador.</p>
        </div>
      </header>
      <div className="segmentos segmentos-desplazable" role="tablist" aria-label="Secciones">
        {PESTANAS.map(([v, t]) => (
          <button key={v} type="button" role="tab" aria-selected={p === v} aria-pressed={p === v}
            ref={(b) => { if (b && p === v) b.scrollIntoView({ block: 'nearest', inline: 'nearest' }) }}
            onClick={() => setParams({ ver: v }, { replace: true })}>{t}</button>
        ))}
      </div>
      {p === 'resumen' && <Resumen />}
      {p === 'usuarios' && <Usuarios />}
      {p === 'intereses' && <Intereses />}
      {p === 'cambios' && <Cambios />}
      {p === 'sistema' && <Sistema />}
      {p === 'bitacora' && <Bitacora />}
    </>
  )
}

/** Salud del sistema (devengo y respaldos) y datos del negocio que salen en los PDF. */
function Sistema() {
  const e = useEstadoSistema()
  const d = e.data
  const sinRespaldo = !d?.ultimoRespaldo
  const respaldoViejo = d?.diasSinRespaldo != null && d.diasSinRespaldo > 2
  return (
    <>
      <section className="bloque formulario" style={{ maxWidth: '40rem' }}>
        <h2 style={{ fontSize: 'var(--t-xl)' }}>Estado del sistema</h2>
        {e.isLoading && <Cargando filas={2} />}
        <AvisoError error={e.error} reintentar={() => e.refetch()} />
        {d && (
          <div className="desglose">
            <div><span>Versión de la base</span><span>{d.versionEsquema}</span></div>
            <div>
              <span>Último cálculo de intereses</span>
              <span className={d.devengoAtrasado ? 'estado-mal' : undefined}>
                {d.ultimoDevengo ? fechaHora(d.ultimoDevengo.replace(' ', 'T')) : 'Todavía no corrió'}
              </span>
            </div>
            <div>
              <span>Préstamos con error en ese cálculo</span>
              <span className={d.erroresUltimoDevengo > 0 ? 'estado-mal' : undefined}>{d.erroresUltimoDevengo}</span>
            </div>
            {d.ultimoFalloDevengo && (
              <div><span>El cálculo automático falló</span><span className="estado-mal">{fechaHora(d.ultimoFalloDevengo)}</span></div>
            )}
            <div>
              <span>Último respaldo</span>
              <span className={sinRespaldo || respaldoViejo ? 'texto-atraso' : undefined}>
                {d.ultimoRespaldo ? `${fechaHora(d.ultimoRespaldo)} (${d.respaldosGuardados} guardados)` : 'Ninguno'}
              </span>
            </div>
          </div>
        )}
        {d && d.erroresUltimoDevengo > 0 && (
          <p className="aviso aviso-error">Algún préstamo no pudo calcular sus intereses. El detalle está en la Bitácora (DEVENGO_ERROR).</p>
        )}
        {d && (d.devengoAtrasado || d.ultimoFalloDevengo) && (
          <p className="aviso aviso-error" role="alert">
            {d.devengoAtrasado
              ? 'Hace más de un día que no se calculan los intereses: el servidor estuvo apagado o el cálculo está fallando. '
              : 'El cálculo automático de intereses falló desde que se encendió el servidor. '}
            Use la pestaña Intereses para generarlos (repetirlo no duplica nada) y revise el registro del servidor si vuelve a fallar.
          </p>
        )}
        {d && (sinRespaldo || respaldoViejo) && (
          <p className="aviso">
            {sinRespaldo ? 'No se encontró ningún respaldo' : `El último respaldo tiene ${d.diasSinRespaldo} días`} en {d.carpetaRespaldos}.
            Ejecute scripts\respaldo.bat o prográmelo cada noche (ver GUIA-INSTALACION.md).
          </p>
        )}
      </section>
      <DatosNegocio />
      <ReglasCobro />
    </>
  )
}

/** v2.4: factor de mora (por defecto 1 = la mora diaria es la tasa mensual ÷ 30). */
function ReglasCobro() {
  const q = useParametros()
  const m = useGuardarParametro()
  const avisar = useAvisar()
  const actual = String(q.data?.find((x) => x.clave === 'TASA_MORA_FACTOR')?.valor ?? '1')
  const [valor, setValor] = useState<string | null>(null)
  const v = valor ?? actual
  const n = Number(v.replace(',', '.'))
  const malo = v.trim() === '' || Number.isNaN(n) || n < 0 || n > 3
  return (
    <form className="bloque formulario" style={{ maxWidth: '40rem', marginTop: 'var(--e-4)' }} onSubmit={async (e) => {
      e.preventDefault()
      await m.mutateAsync({ clave: 'TASA_MORA_FACTOR', valor: String(n) })
      setValor(null)
      avisar('Factor de mora guardado')
    }}>
      <div>
        <h2 style={{ fontSize: 'var(--t-xl)' }}>Mora</h2>
        <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 4 }}>
          La mora diaria es el capital pendiente × la tasa mensual ÷ 30 × este factor. Con 1 la mora es igual a la tasa
          (como hasta ahora); con 0,5 sería la mitad. Solo afecta a la mora que se cobre desde que lo cambie.
        </p>
      </div>
      {q.isLoading && <Cargando filas={1} />}
      {q.data && (
        <label className="campo">
          <span>Factor de mora</span>
          <input className="entrada num" inputMode="decimal" required value={v} style={{ maxWidth: '8rem' }}
            aria-invalid={malo} onChange={(e) => setValor(e.target.value)} />
          <small className={malo ? 'error-campo' : undefined}>{malo ? 'Use un número entre 0 y 3.' : `Hoy: ${actual}`}</small>
        </label>
      )}
      <AvisoError error={m.error} />
      <button className="boton boton-principal" disabled={m.isPending || malo || valor === null || n === Number(actual)}>
        {m.isPending ? 'Guardando…' : 'Guardar'}
      </button>
    </form>
  )
}

const CAMPOS_NEGOCIO = [
  ['EMPRESA_NOMBRE', 'Nombre del negocio', 'Sale en el encabezado de cada PDF'],
  ['EMPRESA_DOCUMENTO', 'RUC o DNI', 'Opcional'],
  ['EMPRESA_TELEFONO', 'Teléfono de contacto', 'Opcional'],
  ['EMPRESA_DIRECCION', 'Dirección', 'Opcional'],
] as const

function DatosNegocio() {
  const q = useParametros()
  const m = useGuardarParametro()
  const avisar = useAvisar()
  const [f, setF] = useState<Record<string, string> | null>(null)
  const actuales = Object.fromEntries((q.data ?? []).map((x) => [x.clave, String(x.valor ?? '')]))
  const valores = f ?? actuales

  async function enviar(e: FormEvent) {
    e.preventDefault()
    for (const [clave] of CAMPOS_NEGOCIO) {
      if ((valores[clave] ?? '') !== (actuales[clave] ?? '')) await m.mutateAsync({ clave, valor: valores[clave] ?? '' })
    }
    setF(null)
    avisar('Datos del negocio guardados')
  }

  return (
    <form className="bloque formulario" style={{ maxWidth: '40rem', marginTop: 'var(--e-4)' }} onSubmit={enviar}>
      <div>
        <h2 style={{ fontSize: 'var(--t-xl)' }}>Datos del negocio</h2>
        <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 4 }}>
          Aparecen en la hoja del préstamo que se entrega al cliente y en los reportes.
        </p>
      </div>
      {q.isLoading && <Cargando filas={2} />}
      {q.data && CAMPOS_NEGOCIO.map(([clave, etiqueta, ayuda]) => (
        <label key={clave} className="campo">
          <span>{etiqueta}</span>
          <input className="entrada" value={valores[clave] ?? ''} maxLength={255} required={clave === 'EMPRESA_NOMBRE'}
            onChange={(e) => setF({ ...valores, [clave]: e.target.value })} />
          <small>{ayuda}</small>
        </label>
      ))}
      <AvisoError error={m.error} />
      <button className="boton boton-principal" disabled={m.isPending || !f}>{m.isPending ? 'Guardando…' : 'Guardar'}</button>
    </form>
  )
}

function Resumen() {
  const q = usePanelAdmin(true)
  if (q.isLoading) return <Cargando filas={4} />
  if (!q.data) return <AvisoError error={q.error} reintentar={() => q.refetch()} />
  const g = q.data.global
  return (
    <>
      <section className="cabeza-prestamo">
        <div className="cifra cifra-grande">
          <span>Capital de la familia en la calle</span>
          <strong className="num">{dinero(g.capitalEnCalle)}</strong>
          <span>
            {g.prestamosActivos} préstamos activos
            {g.prestamosAtrasados ? <span className="texto-atraso">, {g.prestamosAtrasados} con atraso</span> : ''}
          </span>
        </div>
        <div className="cifras">
          <div className="cifra"><span>Interés por cobrar</span><strong className="num">{dinero(g.interesPorCobrar)}</strong></div>
          <div className="cifra"><span>Mora por cobrar</span><strong className="num">{dinero(g.moraPorCobrar)}</strong></div>
          <div className="cifra"><span>Interés cobrado</span><strong className="num">{dinero(g.interesCobradoTotal)}</strong></div>
          <div className="cifra"><span>Capital perdido</span><strong className="num">{dinero(g.capitalPerdido)}</strong></div>
        </div>
        <p className="texto-suave" style={{ fontSize: 'var(--t-s)' }}>
          {g.prestamosTerminados} {g.prestamosTerminados === 1 ? 'terminado' : 'terminados'} y {g.prestamosIncobrables} {g.prestamosIncobrables === 1 ? 'incobrable' : 'incobrables'} en total.
        </p>
      </section>

      <div className="graficos-par">
        <GraficoCobros familia titulo="Lo cobrado por la familia" />
        <BarrasFamilia familiares={q.data.familiares} />
      </div>

      <section className="seccion" style={{ marginTop: 'var(--e-5)' }}>
        <h2>Cada familiar</h2>
        <div className="rejilla-familia">
          {q.data.familiares.map((f) => (
            <article key={f.idUsuario} className="bloque tarjeta-familiar" style={{ margin: 0 }}>
              <header>
                <Familiar codigo={f.codigo} />
                <div>
                  <h3>{f.nombre}</h3>
                  <p className="texto-suave" style={{ fontSize: 'var(--t-s)' }}>
                    {f.prestamosActivosTitular} como titular, {f.prestamosActivosSocio} como socio
                    {f.prestamosAtrasados ? <span className="texto-atraso">, {f.prestamosAtrasados} {f.prestamosAtrasados === 1 ? 'atrasado' : 'atrasados'}</span> : ''}
                  </p>
                </div>
              </header>
              <dl className="datos num">
                <dt>Capital propio prestado</dt><dd>{dinero(f.capitalPropioEnCalle)}</dd>
                <dt>En préstamos de otros</dt><dd>{dinero(f.capitalEnPrestamosDeOtros)}</dd>
                <dt>Le deben</dt><dd>{dinero(f.porCobrarAFamilia)}</dd>
                <dt>Debe</dt><dd>{dinero(f.porPagarAFamilia)}</dd>
                <dt><strong>Ganancia neta</strong></dt><dd><strong>{dinero(f.gananciaNeta)}</strong></dd>
              </dl>
            </article>
          ))}
        </div>
      </section>
    </>
  )
}

function Usuarios() {
  const q = useUsuarios(false)
  const { usuario } = useSesion()
  const [editar, setEditar] = useState<Usuario | null>(null)
  const [nuevo, setNuevo] = useState(false)
  const [temporal, setTemporal] = useState<{ nombre: string; r: PasswordTemporal } | null>(null)
  const activo = useActivoUsuario()
  const restablecer = useRestablecerClave()

  if (q.isLoading) return <Cargando filas={4} />
  return (
    <>
      <AvisoError error={q.error ?? activo.error ?? restablecer.error} />
      <ul className="lista">
        {(q.data ?? []).map((u) => (
          <li key={u.idUsuario} className="fila" style={u.activo ? undefined : { opacity: 0.6 }}>
            <Familiar codigo={u.codigo} />
            <div className="fila-texto">
              <div className="fila-titulo">{u.nombres} {u.apellidos}</div>
              <div className="fila-detalle">
                {u.rol === 'ADMINISTRADOR' ? 'Administrador' : 'Prestamista'}, socio al {tasa(u.tasaDefault)}
                {!u.activo ? ', desactivado' : u.debeCambiarPassword ? ', aún no cambia su clave' : ''}
              </div>
              <div className="fila-detalle">Último ingreso: {fechaHora(u.ultimoAcceso)}</div>
            </div>
            <div style={{ display: 'grid', gap: 6, justifyItems: 'end' }}>
              <button type="button" className="boton boton-chico boton-secundario" onClick={() => setEditar(u)}>Editar</button>
              {u.idUsuario !== usuario?.idUsuario && (
                <details style={{ position: 'relative' }}>
                  <summary className="boton boton-chico boton-borde" style={{ listStyle: 'none' }}>Más</summary>
                  <div className="bloque" style={{ position: 'absolute', right: 0, top: 44, zIndex: 5, display: 'grid', gap: 8, width: 220 }}>
                    <button type="button" className="boton boton-chico boton-secundario" disabled={restablecer.isPending}
                      onClick={async () => setTemporal({ nombre: u.nombres, r: await restablecer.mutateAsync(u.idUsuario) })}>
                      Nueva clave temporal
                    </button>
                    <button type="button" className={`boton boton-chico ${u.activo ? 'boton-peligro' : 'boton-secundario'}`} disabled={activo.isPending}
                      onClick={() => activo.mutate({ id: u.idUsuario, activo: !u.activo })}>
                      {u.activo ? 'Desactivar' : 'Activar'}
                    </button>
                  </div>
                </details>
              )}
            </div>
          </li>
        ))}
      </ul>
      <button type="button" className="boton boton-borde" style={{ marginTop: 'var(--e-4)' }} onClick={() => setNuevo(true)}>
        <IconoMasSimple />Agregar familiar
      </button>

      <Hoja abierta={!!editar || nuevo} alCerrar={() => { setEditar(null); setNuevo(false) }}
        titulo={editar ? `Editar a ${editar.nombres}` : 'Agregar familiar'}>
        <FormUsuario key={editar?.idUsuario ?? 'nuevo'} u={editar}
          alCrear={(nombre, r) => setTemporal({ nombre, r })}
          alListo={() => { setEditar(null); setNuevo(false) }} />
      </Hoja>

      <Hoja abierta={!!temporal} alCerrar={() => setTemporal(null)} titulo="Clave temporal"
        bajada={temporal ? `Désela a ${temporal.nombre}. Deberá cambiarla al entrar.` : undefined}>
        {temporal && (
          <div className="formulario">
            <div className="codigo">{temporal.r.passwordTemporal}</div>
            <p className="texto-suave" style={{ fontSize: 'var(--t-s)' }}>Esta clave no se vuelve a mostrar. Sus sesiones anteriores se cerraron.</p>
            <button type="button" className="boton boton-principal boton-ancho"
              onClick={() => { navigator.clipboard?.writeText(temporal.r.passwordTemporal); setTemporal(null) }}>
              Copiar y cerrar
            </button>
          </div>
        )}
      </Hoja>
    </>
  )
}

function FormUsuario({ u, alListo, alCrear }: { u: Usuario | null; alListo: () => void; alCrear: (n: string, r: PasswordTemporal) => void }) {
  const [f, setF] = useState({
    codigo: u?.codigo ?? '',
    nombres: u?.nombres ?? '',
    apellidos: u?.apellidos ?? '',
    email: u?.email ?? '',
    telefono: u?.telefono ?? '',
    rol: u?.rol ?? 'PRESTAMISTA',
    tasa: u ? String(Math.round(u.tasaDefault * 10000) / 100) : '15',
    color: u?.color ?? '#CCD0CF',
  })
  const crear = useCrearUsuario()
  const actualizar = useActualizarUsuario()
  const avisar = useAvisar()
  const poner = (k: keyof typeof f) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value })
  const error = crear.error ?? actualizar.error

  async function enviar(e: FormEvent) {
    e.preventDefault()
    const comun = {
      nombres: f.nombres.trim(),
      apellidos: f.apellidos.trim(),
      telefono: f.telefono.trim() || undefined,
      rol: f.rol,
      tasaDefault: porcentajeAFraccion(f.tasa),
      color: f.color.toUpperCase(),
    }
    if (u) {
      await actualizar.mutateAsync({ id: u.idUsuario, datos: comun })
      avisar('Familiar actualizado')
    } else {
      const r = await crear.mutateAsync({ ...comun, codigo: f.codigo.trim().toUpperCase(), email: f.email.trim() })
      alCrear(f.nombres, r)
    }
    alListo()
  }

  return (
    <form className="formulario" onSubmit={enviar}>
      {!u && (
        <div className="dos-columnas">
          <label className="campo">
            <span>Código</span>
            <input className="entrada" required maxLength={10} value={f.codigo} onChange={poner('codigo')} placeholder="Ej.: TI" />
            <small>2 o 3 letras, se ve en el círculo.</small>
          </label>
          <label className="campo">
            <span>Correo</span>
            <input className="entrada" type="email" required value={f.email} onChange={poner('email')} />
          </label>
        </div>
      )}
      <div className="dos-columnas">
        <label className="campo"><span>Nombres</span><input className="entrada" required value={f.nombres} onChange={poner('nombres')} /></label>
        <label className="campo"><span>Apellidos</span><input className="entrada" required value={f.apellidos} onChange={poner('apellidos')} /></label>
      </div>
      <div className="dos-columnas">
        <label className="campo"><span>Teléfono</span><input className="entrada" type="tel" value={f.telefono} onChange={poner('telefono')} /></label>
        <div className="campo">
          <span>Rol</span>
          <div className="segmentos" role="group" aria-label="Rol" style={{ margin: 0 }}>
            <button type="button" aria-pressed={f.rol === 'PRESTAMISTA'} onClick={() => setF({ ...f, rol: 'PRESTAMISTA' })}>Prestamista</button>
            <button type="button" aria-pressed={f.rol === 'ADMINISTRADOR'} onClick={() => setF({ ...f, rol: 'ADMINISTRADOR' })}>Administrador</button>
          </div>
        </div>
      </div>
      <div className="dos-columnas">
        <label className="campo">
          <span>Tasa como socio (%)</span>
          <input className="entrada num" inputMode="decimal" required value={f.tasa} onChange={poner('tasa')} />
        </label>
        <label className="campo">
          <span>Color</span>
          <input className="entrada" type="color" value={f.color} onChange={poner('color')} style={{ padding: 6 }} />
        </label>
      </div>
      <AvisoError error={error} />
      <button className="boton boton-principal boton-ancho" disabled={crear.isPending || actualizar.isPending}>
        {u ? 'Guardar cambios' : 'Agregar familiar'}
      </button>
    </form>
  )
}

function Intereses() {
  const [fecha, setFecha] = useState(hoyISO())
  const [r, setR] = useState<ResultadoDevengo | null>(null)
  const m = useDevengo()
  return (
    <form className="bloque formulario" style={{ maxWidth: '34rem' }} onSubmit={async (e) => { e.preventDefault(); setR(await m.mutateAsync(fecha)) }}>
      <div>
        <h2 style={{ fontSize: 'var(--t-xl)' }}>Generar intereses</h2>
        <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 4 }}>
          El sistema lo hace solo cada día a las 00:05. Úselo si el servidor estuvo apagado. Repetirlo no duplica nada.
        </p>
      </div>
      <label className="campo">
        <span>Hasta la fecha</span>
        <input className="entrada" type="date" required max={hoyISO()} value={fecha} onChange={(e) => setFecha(e.target.value)} />
      </label>
      <AvisoError error={m.error} />
      {r && <p className="aviso aviso-ok">{r.mensaje || `${r.periodosNuevos} meses nuevos generados.`}</p>}
      <button className="boton boton-principal" disabled={m.isPending}>{m.isPending ? 'Generando…' : 'Generar intereses'}</button>
    </form>
  )
}

const TIPOS_CAMBIO = [
  ['', 'Todo'],
  ['PAGOS', 'Pagos'],
  ['PRESTAMOS', 'Préstamos'],
  ['OTROS', 'Clientes y cuentas'],
] as const

/** Quién registró, editó o anuló cada pago y préstamo, en palabras. */
function Cambios() {
  const [tipo, setTipo] = useState('')
  const [quien, setQuien] = useState('')
  const [desde, setDesde] = useState('')
  const [hasta, setHasta] = useState('')
  const [limite, setLimite] = useState(100)
  const familia = useUsuarios()
  const q = useCambios({
    tipo: tipo || undefined, idUsuario: quien ? Number(quien) : undefined, desde: desde || undefined, hasta: hasta || undefined, limite,
  })
  const items = q.data ?? []
  return (
    <>
      <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginBottom: 'var(--e-3)' }}>
        Cada pago registrado o anulado, cada préstamo creado, reprogramado, refinanciado o anulado, con quién lo hizo y cuándo.
        No se puede borrar ni editar.
      </p>
      <div className="segmentos" role="group" aria-label="Tipo de cambio">
        {TIPOS_CAMBIO.map(([v, t]) => (
          <button key={v} type="button" aria-pressed={tipo === v} onClick={() => setTipo(v)}>{t}</button>
        ))}
      </div>
      <div style={{ display: 'flex', gap: 'var(--e-3)', flexWrap: 'wrap', margin: 'var(--e-3) 0' }}>
        <label className="campo" style={{ minWidth: '10rem' }}>
          <span>Quién</span>
          <select className="entrada" value={quien} onChange={(e) => setQuien(e.target.value)}>
            <option value="">Todos</option>
            {familia.data?.map((u) => <option key={u.idUsuario} value={u.idUsuario}>{u.nombres} ({u.codigo})</option>)}
          </select>
        </label>
        <label className="campo">
          <span>Desde</span>
          <input className="entrada" type="date" value={desde} max={hasta || hoyISO()} onChange={(e) => setDesde(e.target.value)} />
        </label>
        <label className="campo">
          <span>Hasta</span>
          <input className="entrada" type="date" value={hasta} min={desde || undefined} max={hoyISO()} onChange={(e) => setHasta(e.target.value)} />
        </label>
      </div>
      {q.isLoading && <Cargando filas={6} />}
      <AvisoError error={q.error} reintentar={() => q.refetch()} />
      {q.data && items.length === 0 && <p className="bloque texto-suave">No hay cambios con estos filtros.</p>}
      {items.length > 0 && (
        <ul className="lista">
          {items.map((c) => (
            <li key={c.idLog} className="fila fila-sin-icono" style={{ alignItems: 'start' }}>
              <div className="fila-texto">
                <div className="fila-titulo" style={{ fontSize: 'var(--t-s)' }}>{c.descripcion}</div>
                <div className="fila-detalle">
                  {c.idPrestamo ? (
                    <Link to={`/prestamos/${c.idPrestamo}`}>{c.cliente ? `${c.cliente}, préstamo #${c.idPrestamo}` : `Préstamo #${c.idPrestamo}`}</Link>
                  ) : null}
                  {c.idPrestamo ? ' · ' : ''}por {c.usuarioNombre ?? 'el sistema'}
                </div>
              </div>
              <div className="fila-monto" style={{ fontSize: 'var(--t-s)' }}>
                {fechaHora(c.fechaHora)}
                {c.usuarioCodigo && <small>{c.usuarioCodigo}</small>}
              </div>
            </li>
          ))}
        </ul>
      )}
      {q.data && items.length >= limite && (
        <button type="button" className="boton boton-borde" style={{ marginTop: 'var(--e-4)' }} onClick={() => setLimite(limite + 200)}>
          Ver más
        </button>
      )}
    </>
  )
}

function Bitacora() {
  const [limite, setLimite] = useState(50)
  const q = useAuditoria(limite)
  if (q.isLoading) return <Cargando filas={6} />
  return (
    <>
      <AvisoError error={q.error} />
      <ul className="lista">
        {(q.data ?? []).map((a) => (
          <li key={a.idLog} className="fila fila-sin-icono" style={{ alignItems: 'start' }}>
            <div className="fila-texto">
              <div className="fila-titulo">{a.accion.replaceAll('_', ' ').toLowerCase()}</div>
              <div className="fila-detalle">{a.entidad}{a.idEntidad ? ` ${a.idEntidad}` : ''}, por {a.usuario ?? 'el sistema'}</div>
              {a.detalleJson && (
                <details>
                  <summary className="fila-detalle" style={{ cursor: 'pointer' }}>Ver detalle</summary>
                  <pre className="pre">{formatear(a.detalleJson)}</pre>
                </details>
              )}
            </div>
            <div className="fila-monto" style={{ fontSize: 'var(--t-s)' }}>{fechaHora(a.fechaHora)}</div>
          </li>
        ))}
      </ul>
      {q.data && q.data.length >= limite && (
        <button type="button" className="boton boton-borde" style={{ marginTop: 'var(--e-4)' }} onClick={() => setLimite(limite + 100)}>
          Ver más
        </button>
      )}
    </>
  )
}

function formatear(j: string) {
  try {
    return JSON.stringify(JSON.parse(j), null, 2)
  } catch {
    return j
  }
}
