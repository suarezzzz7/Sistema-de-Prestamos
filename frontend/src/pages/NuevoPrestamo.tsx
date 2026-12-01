import { useMemo, useState, type FormEvent } from 'react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router'
import { useCliente, useClientes, useCorregirPrestamo, useCrearPrestamo, useParametros, usePrestamo, useUsuarios } from '../api/consultas'
import type { Cliente, PrestamoDetalle } from '../api/types'
import { useSesion } from '../auth/Sesion'
import { AvisoError, Cargando, errorDeCampo } from '../components/Estados'
import { Familiar } from '../components/Familiar'
import { HojaCliente } from '../components/HojaCliente'
import { IconoAtras, IconoBuscar, IconoCerrar, IconoMasSimple } from '../components/Iconos'
import { useAvisar } from '../components/Notificacion'
import { aNumero, dinero, hoyISO, porcentajeAFraccion, tasa } from '../lib/formato'
import { useDemora } from '../lib/useDemora'

interface FilaSocio {
  clave: number
  idSocio: string
  capital: string
  tasa: string
}

let siguiente = 1

const conjunto = (t: string) => t === 'conjunto'

const pct = (f: number) => String(Math.round(f * 10000) / 100)

/** /prestamos/:id/corregir: el mismo formulario, lleno con los datos del préstamo original. */
export function CorregirPrestamo() {
  const id = Number(useParams().id)
  const q = usePrestamo(id)
  if (q.isLoading) return <Cargando filas={5} />
  if (!q.data) return <AvisoError error={q.error ?? new Error('Préstamo no encontrado.')} />
  return <NuevoPrestamo original={q.data} />
}

export function NuevoPrestamo({ original }: { original?: PrestamoDetalle }) {
  const o = original?.resumen
  const { usuario } = useSesion()
  const nav = useNavigate()
  const avisar = useAvisar()
  const [params] = useSearchParams()
  const familia = useUsuarios(true)
  const crearNuevo = useCrearPrestamo()
  const corregir = useCorregirPrestamo(o?.idPrestamo ?? 0)
  const crear = o ? corregir : crearNuevo

  const idClienteInicial = o?.idCliente ?? (Number(params.get('cliente')) || 0)
  const clienteInicial = useCliente(idClienteInicial)
  const [elegido, setElegido] = useState<Cliente | null>(null)
  const [sinCliente, setSinCliente] = useState(false)
  const cliente = elegido ?? (idClienteInicial && !sinCliente ? clienteInicial.data ?? null : null)
  const [buscar, setBuscar] = useState('')
  const q = useDemora(buscar.trim())
  const resultados = useClientes(q)
  const [hojaCliente, setHojaCliente] = useState(false)

  const idTitular = String(o?.idTitular ?? usuario?.idUsuario ?? '')
  const [capital, setCapital] = useState(o ? String(o.capitalTotal) : '')
  const [tasaCliente, setTasaCliente] = useState(o ? pct(o.tasaCliente) : '')
  const [desembolso, setDesembolso] = useState(o?.fechaDesembolso ?? hoyISO())
  const [primerCobro, setPrimerCobro] = useState(o?.fechaPrimerCobro ?? '')
  const [obs, setObs] = useState(o?.observaciones ?? '')
  const [tipo, setTipo] = useState<'familiar' | 'conjunto'>(original?.socios.length ? 'conjunto' : 'familiar')
  const [socios, setSocios] = useState<FilaSocio[]>(
    () => original?.socios.map((f) => ({ clave: siguiente++, idSocio: String(f.idSocio), capital: String(f.capitalAportado), tasa: pct(f.tasaSocio) })) ?? [],
  )

  const titular = familia.data?.find((u) => String(u.idUsuario) === idTitular)
  const posibles = (familia.data ?? []).filter((u) => String(u.idUsuario) !== idTitular)

  const parametros = useParametros()
  const tasaDefecto = Number(parametros.data?.find((x) => x.clave === 'TASA_CLIENTE_DEFAULT')?.valor ?? 0.15)
  const total = aNumero(capital) || 0
  const tasaC = porcentajeAFraccion(tasaCliente) ?? tasaDefecto
  const cuentas = useMemo(() => {
    const filas = (conjunto(tipo) ? socios : []).map((s) => {
      const u = familia.data?.find((x) => String(x.idUsuario) === s.idSocio)
      const aporte = aNumero(s.capital) || 0
      const t = porcentajeAFraccion(s.tasa) ?? u?.tasaDefault ?? 0
      return { ...s, u, aporte, t, gana: aporte * t }
    })
    const sumaSocios = filas.reduce((a, f) => a + f.aporte, 0)
    const interesCliente = total * tasaC
    const pagaSocios = filas.reduce((a, f) => a + f.gana, 0)
    return { filas, sumaSocios, propio: total - sumaSocios, interesCliente, gananciaTitular: interesCliente - pagaSocios }
  }, [socios, familia.data, total, tasaC, tipo])

  const excede = cuentas.sumaSocios > total && total > 0
  const tasaSocioAlta = conjunto(tipo) && cuentas.filas.some((f) => f.t > tasaC)
  const faltanSocios = conjunto(tipo) && !cuentas.filas.some((f) => f.aporte > 0)

  async function enviar(e: FormEvent) {
    e.preventDefault()
    if (!cliente || excede || faltanSocios) return
    const r = await crear.mutateAsync({
      idCliente: cliente.idCliente,
      // El préstamo queda a nombre de quien lo registra; al corregir se conserva el titular original.
      idTitular: o ? o.idTitular : undefined,
      capitalTotal: total,
      tasaCliente: porcentajeAFraccion(tasaCliente),
      fechaDesembolso: desembolso,
      fechaPrimerCobro: primerCobro || undefined,
      observaciones: obs.trim() || undefined,
      socios: !conjunto(tipo) ? [] : cuentas.filas
        .filter((f) => f.idSocio && f.aporte > 0)
        .map((f) => ({ idSocio: Number(f.idSocio), capitalAportado: f.aporte, tasaSocio: porcentajeAFraccion(f.tasa) })),
    })
    avisar(o ? 'Préstamo corregido' : 'Préstamo registrado')
    // Préstamo nuevo: el detalle ofrece de inmediato la hoja en PDF para el cliente.
    nav(`/prestamos/${r.resumen.idPrestamo}${o ? '' : '?nuevo=1'}`, { replace: true })
  }

  return (
    <div style={{ maxWidth: '44rem' }}>
      <Link to={o ? `/prestamos/${o.idPrestamo}` : '/prestamos'} className="volver"><IconoAtras />{o ? 'Volver al préstamo' : 'Préstamos'}</Link>
      <header className="encabezado">
        <div>
          <h1>{o ? 'Corregir préstamo' : 'Nuevo préstamo'}</h1>
          <p>
            {o
              ? 'Cambie lo que estaba mal. Al guardar se registra de nuevo y el original queda anulado con la nota del cambio.'
              : 'El préstamo queda a su nombre: usted es el titular y quien cobra al cliente.'}
          </p>
        </div>
      </header>

      <form className="formulario" onSubmit={enviar}>
        <fieldset className="campo" style={{ border: 0, padding: 0, margin: 0 }}>
          <span className="solo-lector">Tipo de préstamo</span>
          <div className="opciones tipo-prestamo">
            <button type="button" aria-pressed={tipo === 'familiar'} onClick={() => setTipo('familiar')}>
              <strong>Préstamo personal</strong>
              <span>Todo el dinero lo pone usted</span>
            </button>
            <button type="button" aria-pressed={tipo === 'conjunto'} onClick={() => setTipo('conjunto')}>
              <strong>Préstamo familiar</strong>
              <span>Usted y otros familiares ponen el dinero</span>
            </button>
          </div>
        </fieldset>

        <section className="bloque formulario" aria-labelledby="t-cliente">
          <h2 id="t-cliente" style={{ fontSize: 'var(--t-xl)' }}>Cliente</h2>
          {cliente ? (
            <div className="fila fila-sin-icono" style={{ padding: 0, minHeight: 0 }}>
              <div className="fila-texto">
                <div className="fila-titulo">{cliente.nombres} {cliente.apellidos ?? ''}</div>
                <div className="fila-detalle">
                  {cliente.prestamosActivos
                    ? `Ya tiene ${cliente.prestamosActivos} activo(s), debe ${dinero(cliente.capitalPendienteTotal)}`
                    : 'Sin préstamos activos'}
                </div>
              </div>
              <button type="button" className="boton boton-chico boton-borde" onClick={() => { setElegido(null); setBuscar(''); if (!o) nav('/prestamos/nuevo', { replace: true }); else setSinCliente(true) }}>
                Cambiar
              </button>
            </div>
          ) : (
            <>
              <div className="buscador" style={{ margin: 0 }}>
                <IconoBuscar />
                <input className="entrada" type="search" placeholder="Buscar por nombre, apodo o DNI" aria-label="Buscar cliente"
                  value={buscar} onChange={(e) => setBuscar(e.target.value)} />
              </div>
              {q && (
                <ul className="lista" style={{ maxHeight: 280, overflowY: 'auto' }}>
                  {(resultados.data ?? []).slice(0, 8).map((c) => (
                    <li key={c.idCliente}>
                      <button type="button" className="fila fila-sin-icono" onClick={() => setElegido(c)}>
                        <div className="fila-texto">
                          <div className="fila-titulo">{c.nombres} {c.apellidos ?? ''}</div>
                          <div className="fila-detalle">{[c.apodo, c.dni, c.telefono].filter(Boolean).join(', ') || 'Sin datos extra'}</div>
                        </div>
                        <span className="texto-suave" style={{ fontSize: 'var(--t-s)' }}>Elegir</span>
                      </button>
                    </li>
                  ))}
                  {resultados.data?.length === 0 && <li className="fila fila-sin-icono texto-suave">Nadie con ese nombre.</li>}
                </ul>
              )}
              <button type="button" className="boton boton-secundario" onClick={() => setHojaCliente(true)}>
                <IconoMasSimple />Registrar cliente nuevo
              </button>
            </>
          )}
        </section>

        <section className="bloque formulario" aria-labelledby="t-monto">
          <h2 id="t-monto" style={{ fontSize: 'var(--t-xl)' }}>Monto y fechas</h2>
          <div className="dos-columnas">
            <label className="campo">
              <span>{conjunto(tipo) ? 'Total que se le presta al cliente' : 'Monto prestado'}</span>
              <div className="entrada-dinero">
                <input className="entrada entrada-grande num" inputMode="decimal" required placeholder="0.00"
                  pattern="^\d+([.,]\d{1,2})?$" value={capital} onChange={(e) => setCapital(e.target.value)}
                  aria-invalid={!!errorDeCampo(crear.error, 'capitalTotal')} />
              </div>
            </label>
            <label className="campo">
              <span>Interés mensual del cliente (%)</span>
              <input className="entrada entrada-grande num" inputMode="decimal" pattern="^\d{1,2}([.,]\d{1,2})?$" placeholder={String(Math.round(tasaDefecto * 10000) / 100)} value={tasaCliente}
                onChange={(e) => setTasaCliente(e.target.value)} />
              <small>Si lo deja vacío se usa {tasa(tasaDefecto)}.</small>
            </label>
          </div>
          <div className="dos-columnas">
            <label className="campo">
              <span>Fecha de entrega</span>
              <input className="entrada" type="date" required max={hoyISO()} value={desembolso} onChange={(e) => setDesembolso(e.target.value)} />
            </label>
            <label className="campo">
              <span>Primer cobro</span>
              <input className="entrada" type="date" min={desembolso} value={primerCobro} onChange={(e) => setPrimerCobro(e.target.value)} />
              <small>Vacío: el mismo día del mes siguiente.</small>
            </label>
          </div>
        </section>

        {conjunto(tipo) && <section className="bloque formulario" aria-labelledby="t-socios">
          <div>
            <h2 id="t-socios" style={{ fontSize: 'var(--t-xl)' }}>¿Quién más pone dinero?</h2>
            <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 4 }}>
              Toque a quien entra como socio. El socio le presta a usted: cada mes cobra su porcentaje sobre lo que puso,
              pague o no el cliente.
            </p>
          </div>
          <div className="fichas" role="group" aria-label="Socios">
            {posibles.map((u) => {
              const fila = socios.find((x) => x.idSocio === String(u.idUsuario))
              return (
                <button key={u.idUsuario} type="button" className="ficha" aria-pressed={!!fila}
                  onClick={() => setSocios(fila
                    ? socios.filter((x) => x !== fila)
                    : [...socios, { clave: siguiente++, idSocio: String(u.idUsuario), capital: '', tasa: '' }])}>
                  <Familiar codigo={u.codigo} />
                  <span>
                    <strong>{u.nombres}</strong>
                    <small>{fila ? 'Socio' : `Cobra ${tasa(u.tasaDefault)}`}</small>
                  </span>
                </button>
              )
            })}
          </div>
          {cuentas.filas.filter((s) => s.u).map((s) => (
            <div key={s.clave} className="socio-tarjeta">
              <div className="socio-cabeza">
                <Familiar codigo={s.u!.codigo} chico />
                <strong>Lo que pone {s.u!.nombres}</strong>
                <button type="button" className="cerrar" aria-label={`Quitar a ${s.u!.nombres}`}
                  onClick={() => setSocios(socios.filter((x) => x.clave !== s.clave))}><IconoCerrar /></button>
              </div>
              <div className="dos-columnas">
                <label className="campo">
                  <span>Capital</span>
                  <div className="entrada-dinero">
                    <input className="entrada num" inputMode="decimal" required placeholder="0.00" pattern="^\d+([.,]\d{1,2})?$" value={s.capital}
                      onChange={(e) => setSocios(socios.map((x) => x.clave === s.clave ? { ...x, capital: e.target.value } : x))} />
                  </div>
                </label>
                <label className="campo">
                  <span>Su interés mensual (%)</span>
                  <input className="entrada num" inputMode="decimal" pattern="^\d{1,2}([.,]\d{1,2})?$" value={s.tasa}
                    placeholder={String(Math.round(s.u!.tasaDefault * 10000) / 100)}
                    aria-invalid={s.t > tasaC}
                    onChange={(e) => setSocios(socios.map((x) => x.clave === s.clave ? { ...x, tasa: e.target.value } : x))} />
                  <small className={s.t > tasaC ? 'error-campo' : undefined}>
                    {s.t > tasaC ? 'No puede ser mayor que la del cliente.' : `Vacío: ${tasa(s.u!.tasaDefault)}, el suyo.`}
                  </small>
                </label>
              </div>
            </div>
          ))}
          {cuentas.filas.some((f) => f.u) && total > 0 && (
            <div className="aportes">
              <h3>Quién pone cuánto</h3>
              <ul>
                <li>
                  {titular && <Familiar codigo={titular.codigo} chico />}
                  <span>{titular?.idUsuario === usuario?.idUsuario ? 'Usted (titular)' : `${titular?.nombres ?? 'Titular'} (titular)`}</span>
                  <strong className={`num${cuentas.propio < 0 ? ' texto-atraso' : ''}`}>{dinero(cuentas.propio)}</strong>
                </li>
                {cuentas.filas.filter((f) => f.u).map((f) => (
                  <li key={f.clave}>
                    <Familiar codigo={f.u!.codigo} chico />
                    <span>{f.u!.nombres}</span>
                    <strong className="num">{dinero(f.aporte)}</strong>
                  </li>
                ))}
                <li className="aportes-total">
                  <span>Total prestado</span>
                  <strong className="num">{dinero(total)}</strong>
                </li>
              </ul>
              <small className="texto-suave">Lo suyo es el total menos lo que ponen los demás.</small>
            </div>
          )}
          {faltanSocios && <p className="texto-suave" style={{ fontSize: 'var(--t-s)' }}>Elija al menos un familiar y ponga cuánto aporta.</p>}
        </section>}

        {total > 0 && (
          <section className="bloque" aria-labelledby="t-reparto">
            <h2 id="t-reparto" style={{ fontSize: 'var(--t-xl)', marginBottom: 'var(--e-3)' }}>Así queda cada mes</h2>
            <div className="desglose num">
              <div><span>El cliente paga de interés</span><span>{dinero(cuentas.interesCliente)}</span></div>
              {cuentas.filas.filter((f) => f.u && f.aporte > 0).map((f) => (
                <div key={f.clave}>
                  <span style={{ display: 'flex', alignItems: 'center', gap: 8 }}><Familiar codigo={f.u!.codigo} chico />{f.u!.nombres} gana</span>
                  <span>{dinero(f.gana)}</span>
                </div>
              ))}
              <div className="total">
                <span style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  {titular && <Familiar codigo={titular.codigo} chico />}{titular?.nombres ?? 'El titular'} gana
                </span>
                <span>{dinero(cuentas.gananciaTitular)}</span>
              </div>
            </div>
            <p className="texto-suave num" style={{ fontSize: 'var(--t-s)', marginTop: 'var(--e-3)' }}>
              {titular?.nombres ?? 'El titular'} pone {dinero(Math.max(0, cuentas.propio))} de su bolsillo
              {cuentas.sumaSocios > 0 ? ` y los socios ${dinero(cuentas.sumaSocios)}` : ''}. Cálculo del primer mes; luego baja según lo que devuelva el cliente.
            </p>
            {excede && <p className="aviso aviso-error" style={{ marginTop: 'var(--e-3)' }}>Los socios ponen más que el capital del préstamo.</p>}
          </section>
        )}

        <label className="campo">
          <span>Notas (opcional)</span>
          <textarea className="entrada" value={obs} onChange={(e) => setObs(e.target.value)} />
        </label>

        <AvisoError error={crear.error} />
        <button className="boton boton-principal boton-ancho" disabled={crear.isPending || !cliente || excede || tasaSocioAlta || faltanSocios || total <= 0}>
          {crear.isPending ? 'Guardando…' : o ? 'Guardar corrección' : `Registrar préstamo${total > 0 ? ` de ${dinero(total)}` : ''}`}
        </button>
        {!cliente && <p className="texto-suave" style={{ fontSize: 'var(--t-s)', textAlign: 'center' }}>Primero elija el cliente.</p>}
      </form>

      <HojaCliente abierta={hojaCliente} alCerrar={() => setHojaCliente(false)} alGuardar={(c) => setElegido(c)} />
    </div>
  )
}
