// Las operaciones del titular sobre un préstamo, cada una en su hoja.
import { useState, type FormEvent } from 'react'
import { useNavigate } from 'react-router'
import {
  useAnularPago, useAnularPrestamo, useCambiarFecha, useCotizacion, useDevolverExcedente, useIncobrable, useObservaciones, useRefinanciar,
  useRegistrarPago,
} from '../api/consultas'
import type { Excedente, PagoHistorial, PagoRegistrado, PrestamoResumen } from '../api/types'
import { ErrorApi } from '../api/cliente'
import { BotonesDocumento } from '../components/Documento'
import { AvisoError, errorDeCampo } from '../components/Estados'
import { Hoja } from '../components/Hoja'
import { useAvisar } from '../components/Notificacion'
import { aNumero, dinero, fecha, fechaEnPalabras, hoyISO, nuevaClave, porcentajeAFraccion, tasa } from '../lib/formato'

interface Base {
  abierta: boolean
  alCerrar: () => void
}

type TipoPago = 'interes' | 'capital' | 'todo' | 'otro'

const TIPOS: [TipoPago, string, string][] = [
  ['interes', 'Pago de interés', 'Lo que debe a hoy de interés y mora'],
  ['capital', 'Devuelve capital', 'Interés pendiente más el capital que devuelve'],
  ['todo', 'Cancela todo', 'Deja el préstamo en cero'],
  ['otro', 'Otro monto', 'Escribe lo que recibió'],
]

export function HojaCobro({ p, abierta, alCerrar }: Base & { p: PrestamoResumen }) {
  const [tipo, setTipo] = useState<TipoPago>('interes')
  const [libre, setLibre] = useState('')
  const [capitalDevuelto, setCapitalDevuelto] = useState('')
  const [dia, setDia] = useState(hoyISO())
  const [obs, setObs] = useState('')
  const [hecho, setHecho] = useState<PagoRegistrado | null>(null)
  // Una clave por cada vez que se abre el formulario: si el envío llega dos veces, el backend devuelve el mismo pago.
  const [clave, setClave] = useState(nuevaClave)
  const pago = useRegistrarPago(p.idPrestamo)
  const cot = useCotizacion(p.idPrestamo, dia, abierta && !hecho)
  const avisar = useAvisar()
  const c = cot.data

  // Lo que el cliente debe de interés a esa fecha (interés pendiente + mora): todo pago lo cubre primero (RN-08).
  const deudaInteres = c ? c.interesPendiente + c.moraProyectada : 0
  // Del mes que aún no vence solo se cobran los días que van; el resto se cobra al vencer (o nunca, si cancela antes).
  const descuento = c?.descuentoPorDias ?? 0
  const interesHoy = Math.max(0, deudaInteres - descuento)
  const capitalPend = c?.capitalPendiente ?? p.capitalPendiente
  const montoCalculado =
    tipo === 'interes' ? interesHoy
    : tipo === 'capital' ? interesHoy + Math.min(aNumero(capitalDevuelto) || 0, capitalPend)
    : tipo === 'todo' ? c?.totalParaCancelar ?? 0
    : aNumero(libre) || 0
  const monto = Math.round(montoCalculado * 100) / 100

  // Si con este monto cancela todo antes de cumplir el mes, ese mes se cobra solo por los días que tuvo el dinero.
  // La base cobra los días si el pago cancela todo; si no, aplica el pago al interés pendiente (mes completo).
  const cancelaAntes = !!c && descuento > 0 && monto >= c.totalParaCancelar
  const interesACobrar = cancelaAntes ? interesHoy : deudaInteres

  // Vista previa del reparto, igual que lo hará la base: interés y mora primero, luego capital, y lo que sobra.
  const aInteres = Math.min(monto, interesACobrar)
  const aCapital = Math.min(monto - aInteres, capitalPend)
  const sobra = Math.max(0, monto - aInteres - aCapital)

  const cerrar = () => {
    setTipo('interes')
    setLibre('')
    setCapitalDevuelto('')
    setObs('')
    setDia(hoyISO())
    setHecho(null)
    setDuplicado(null)
    setClave(nuevaClave())
    pago.reset()
    alCerrar()
  }

  const [duplicado, setDuplicado] = useState<string | null>(null)

  async function registrar(confirmarDuplicado: boolean) {
    try {
      const r = await pago.mutateAsync({ monto, fechaPago: dia, observaciones: obs || undefined, confirmarDuplicado, claveIdempotencia: clave })
      setDuplicado(null)
      setHecho(r)
      avisar('Pago registrado')
    } catch (err) {
      // El backend avisa si hace pocos minutos se registró un pago igual (doble toque o reintento sin señal).
      if (err instanceof ErrorApi && err.codigo === 'POSIBLE_DUPLICADO') setDuplicado(err.message)
    }
  }

  async function enviar(e: FormEvent) {
    e.preventDefault()
    await registrar(false)
  }

  if (hecho) {
    const { pago: pg, prestamo } = hecho
    return (
      <Hoja abierta={abierta} alCerrar={cerrar} titulo="Pago registrado" bajada={`${p.cliente}, ${fecha(pg.fechaPago)}`}>
        <div className="formulario">
          <div className="desglose num">
            <div><span>Fue al interés y la mora</span><span>{dinero(pg.aplicadoInteres)}</span></div>
            <div><span>Fue al capital</span><span>{dinero(pg.aplicadoCapital)}</span></div>
            {pg.excedente > 0 && <div><span>Sobró</span><span>{dinero(pg.excedente)}</span></div>}
            <div className="total"><span>Recibido</span><span>{dinero(pg.montoRecibido)}</span></div>
          </div>
          <p className="texto-suave" style={{ fontSize: 'var(--t-s)' }}>
            {prestamo.estado === 'TERMINADO'
              ? 'Con este pago el préstamo quedó terminado.'
              : `Ahora debe ${dinero(prestamo.capitalPendiente)} de capital y ${dinero(prestamo.interesPendiente)} de interés.`}
          </p>
          <div className="acciones">
            <BotonesDocumento ruta={`/pagos/${pg.idPago}/comprobante.pdf`} params={{ descargar: true }}
              etiqueta="Comprobante de pago" titulo={`Comprobante de su pago de ${dinero(pg.montoRecibido)}`} />
          </div>
          <button type="button" className="boton boton-principal boton-ancho" onClick={cerrar}>Listo</button>
        </div>
      </Hoja>
    )
  }

  return (
    <Hoja abierta={abierta} alCerrar={cerrar} titulo="Registrar pago" bajada={p.cliente}>
      <form className="formulario" onSubmit={enviar}>
        <fieldset className="campo" style={{ border: 0, padding: 0, margin: 0 }}>
          <span>¿Qué está pagando?</span>
          <div className="opciones">
            {TIPOS.map(([v, t, d]) => (
              <button key={v} type="button" aria-pressed={tipo === v} onClick={() => setTipo(v)}>
                <strong>{t}</strong><span>{d}</span>
              </button>
            ))}
          </div>
        </fieldset>

        {tipo === 'capital' && (
          <label className="campo">
            <span>¿Cuánto capital devuelve?</span>
            <div className="entrada-dinero">
              <input className="entrada entrada-grande num" inputMode="decimal" required autoFocus placeholder="0.00"
                pattern="^\d+([.,]\d{1,2})?$" value={capitalDevuelto} onChange={(e) => setCapitalDevuelto(e.target.value)} />
            </div>
            <small>Debe {dinero(capitalPend)} de capital.{deudaInteres > 0 ? ` Antes se cubren ${dinero(interesHoy)} de interés.` : ''}</small>
          </label>
        )}
        {tipo === 'otro' && (
          <label className="campo">
            <span>Monto recibido</span>
            <div className="entrada-dinero">
              <input className="entrada entrada-grande num" inputMode="decimal" required autoFocus placeholder="0.00"
                pattern="^\d+([.,]\d{1,2})?$" value={libre} onChange={(e) => setLibre(e.target.value)}
                aria-invalid={!!errorDeCampo(pago.error, 'monto')} />
            </div>
          </label>
        )}

        <label className="campo">
          <span>Fecha del pago</span>
          <input className="entrada" type="date" required max={hoyISO()} value={dia} onChange={(e) => setDia(e.target.value)} />
          {/^\d{4}-\d{2}-\d{2}$/.test(dia) && <small className="fecha-palabras">{fechaEnPalabras(dia)}</small>}
        </label>

        {c && (
          <div className="desglose num" aria-live="polite">
            <div><span>Interés{c.moraProyectada > 0 ? ' y mora' : ''}</span><span>{dinero(aInteres)}</span></div>
            <div><span>Capital</span><span>{dinero(aCapital)}</span></div>
            {sobra > 0 && <div><span>Sobra</span><span>{dinero(sobra)}</span></div>}
            <div className="total"><span>Recibe</span><span>{dinero(monto)}</span></div>
          </div>
        )}
        {c && c.moraProyectada > 0 && (
          <p className="texto-suave" style={{ fontSize: 'var(--t-s)' }}>
            Incluye {dinero(c.moraProyectada)} de mora por pagar con atraso.
          </p>
        )}
        {cancelaAntes && c && (
          <p className="texto-suave" style={{ fontSize: 'var(--t-s)' }}>
            Cancela antes de cumplir el mes: tuvo el dinero {c.diasDelMes === 1 ? '1 día' : `${c.diasDelMes} días`}, así que
            de este mes solo se cobran esos días. Se le descuentan {dinero(descuento)} de interés.
          </p>
        )}
        {tipo !== 'todo' && !cancelaAntes && c && descuento > 0 && (
          <p className="texto-suave" style={{ fontSize: 'var(--t-s)' }}>
            El mes en curso todavía no vence: se cobran solo los {c.diasDelMes === 1 ? '1 día' : `${c.diasDelMes} días`} que van
            ({dinero(interesHoy)}). El resto del mes se cobra cuando venza.
          </p>
        )}
        {tipo === 'interes' && c && interesHoy === 0 && (
          <p className="aviso">A esa fecha no debe interés. Si quiere adelantar, use "Otro monto".</p>
        )}

        <label className="campo">
          <span>Nota (opcional)</span>
          <input className="entrada" value={obs} onChange={(e) => setObs(e.target.value)} placeholder="Ej.: pagó por Yape" />
        </label>
        {duplicado ? (
          <div className="aviso" role="alert">
            <p>{duplicado}</p>
            <div className="acciones" style={{ marginTop: 'var(--e-3)' }}>
              <button type="button" className="boton boton-principal" disabled={pago.isPending} onClick={() => registrar(true)}>
                Sí, es otro pago
              </button>
              <button type="button" className="boton boton-borde" onClick={cerrar}>No, ya estaba registrado</button>
            </div>
          </div>
        ) : (
          <AvisoError error={pago.error} />
        )}
        {!duplicado && (
          <button className="boton boton-principal boton-ancho" disabled={pago.isPending || monto <= 0}>
            {pago.isPending ? 'Registrando…' : `Registrar pago de ${dinero(monto)}`}
          </button>
        )}
      </form>
    </Hoja>
  )
}

/** Hoja con un solo campo de motivo: incobrable, anular préstamo, anular pago. */
function HojaMotivo({
  abierta, alCerrar, titulo, bajada, explicacion, boton, peligro, enviar, pendiente, error,
}: Base & {
  titulo: string
  bajada?: string
  explicacion: string
  boton: string
  peligro?: boolean
  enviar: (motivo: string) => Promise<unknown>
  pendiente: boolean
  error: unknown
}) {
  const [motivo, setMotivo] = useState('')
  const cerrar = () => {
    setMotivo('')
    alCerrar()
  }
  return (
    <Hoja abierta={abierta} alCerrar={cerrar} titulo={titulo} bajada={bajada}>
      <form className="formulario" onSubmit={async (e) => {
        e.preventDefault()
        await enviar(motivo.trim())
        cerrar()
      }}>
        <p className="aviso">{explicacion}</p>
        <label className="campo">
          <span>Motivo</span>
          <textarea className="entrada" required maxLength={300} value={motivo} onChange={(e) => setMotivo(e.target.value)} />
          <small>Queda guardado en el historial del préstamo.</small>
        </label>
        <AvisoError error={error} />
        <button className={`boton boton-ancho ${peligro ? 'boton-peligro' : 'boton-principal'}`} disabled={pendiente || !motivo.trim()}>
          {pendiente ? 'Guardando…' : boton}
        </button>
      </form>
    </Hoja>
  )
}

export function HojaIncobrable({ p, ...b }: Base & { p: PrestamoResumen }) {
  const m = useIncobrable(p.idPrestamo)
  const avisar = useAvisar()
  return (
    <HojaMotivo {...b} titulo="Declarar incobrable" bajada={p.cliente} peligro boton="Declarar incobrable"
      explicacion={
        p.capitalSocios > 0
          ? `El préstamo deja de generar interés. La pérdida la asume el titular: desde hoy ${p.titularNombre} les debe a los socios todo el capital que les queda, y ellos dejan de ganar interés.`
          : 'El préstamo deja de generar interés y el capital pendiente se registra como pérdida.'
      }
      enviar={async (motivo) => { await m.mutateAsync(motivo); avisar('Préstamo declarado incobrable') }}
      pendiente={m.isPending} error={m.error} />
  )
}

export function HojaAnularPrestamo({ p, ...b }: Base & { p: PrestamoResumen }) {
  const m = useAnularPrestamo(p.idPrestamo)
  const avisar = useAvisar()
  return (
    <HojaMotivo {...b} titulo="Anular préstamo" bajada={p.cliente} peligro boton="Anular préstamo"
      explicacion="Use esto solo si el préstamo se registró por error y no tiene pagos. No se puede deshacer."
      enviar={async (motivo) => { await m.mutateAsync(motivo); avisar('Préstamo anulado') }}
      pendiente={m.isPending} error={m.error} />
  )
}

export function HojaAnularPago({ pago, ...b }: Base & { pago: PagoHistorial | null }) {
  const m = useAnularPago()
  const avisar = useAvisar()
  return (
    <HojaMotivo {...b} titulo="Anular pago" bajada={pago ? `${dinero(pago.montoRecibido)} del ${fecha(pago.fechaPago)}` : undefined}
      peligro boton="Anular pago"
      explicacion="Solo se puede anular el último pago y antes de que empiece otro mes. Los saldos vuelven a como estaban antes del pago."
      enviar={async (motivo) => { if (pago) { await m.mutateAsync({ idPago: pago.idPago, motivo }); avisar('Pago anulado') } }}
      pendiente={m.isPending} error={m.error} />
  )
}

export function HojaCambiarFecha({ p, abierta, alCerrar }: Base & { p: PrestamoResumen }) {
  const [nueva, setNueva] = useState('')
  const [motivo, setMotivo] = useState('')
  const m = useCambiarFecha(p.idPrestamo)
  const avisar = useAvisar()
  const cerrar = () => {
    setNueva('')
    setMotivo('')
    m.reset()
    alCerrar()
  }
  return (
    <Hoja abierta={abierta} alCerrar={cerrar} titulo="Reprogramar fecha de cobro" bajada={`Hoy cobra los días ${p.diaCobro}`}>
      <form className="formulario" onSubmit={async (e) => {
        e.preventDefault()
        await m.mutateAsync({ nuevaFecha: nueva, motivo: motivo.trim() })
        avisar('Fecha de cobro cambiada')
        cerrar()
      }}>
        <p className="aviso">
          Si la nueva fecha es más tarde, se cobran los días extra a {tasa(p.tasaCliente)} mensual dividido entre 30 por día.
        </p>
        <label className="campo">
          <span>Nueva fecha de cobro</span>
          <input className="entrada" type="date" required value={nueva} onChange={(e) => setNueva(e.target.value)}
            aria-invalid={!!errorDeCampo(m.error, 'nuevaFecha')} />
        </label>
        <label className="campo">
          <span>Motivo</span>
          <input className="entrada" required maxLength={300} value={motivo} onChange={(e) => setMotivo(e.target.value)}
            placeholder="Ej.: le pagan el 30" />
        </label>
        <AvisoError error={m.error} />
        <button className="boton boton-principal boton-ancho" disabled={m.isPending || !nueva || !motivo.trim()}>
          {m.isPending ? 'Guardando…' : 'Cambiar fecha'}
        </button>
      </form>
    </Hoja>
  )
}

export function HojaRefinanciar({ p, abierta, alCerrar }: Base & { p: PrestamoResumen }) {
  const [dia, setDia] = useState(hoyISO())
  const [adicional, setAdicional] = useState('')
  const [tasaTxt, setTasaTxt] = useState(String(Math.round(p.tasaCliente * 10000) / 100))
  const [primerCobro, setPrimerCobro] = useState('')
  const [motivo, setMotivo] = useState('')
  const m = useRefinanciar(p.idPrestamo)
  const cot = useCotizacion(p.idPrestamo, dia, abierta)
  const avisar = useAvisar()
  const nav = useNavigate()
  const c = cot.data
  const extra = Math.max(0, aNumero(adicional) || 0)
  const saldo = c?.totalParaCancelar ?? 0
  const interesQuePasa = c ? Math.max(0, Math.round((saldo - c.capitalPendiente) * 100) / 100) : 0
  const nuevoCapital = Math.round((saldo + extra) * 100) / 100
  const tasaNueva = porcentajeAFraccion(tasaTxt)
  const cerrar = () => {
    setAdicional('')
    setMotivo('')
    setPrimerCobro('')
    m.reset()
    alCerrar()
  }
  return (
    <Hoja abierta={abierta} alCerrar={cerrar} titulo="Refinanciar préstamo" bajada={p.cliente}>
      <form className="formulario" onSubmit={async (e) => {
        e.preventDefault()
        const nuevo = await m.mutateAsync({
          fecha: dia, montoAdicional: extra, tasaCliente: tasaNueva, fechaPrimerCobro: primerCobro || undefined, motivo: motivo.trim(),
        })
        avisar('Préstamo refinanciado')
        cerrar()
        nav(`/prestamos/${nuevo.resumen.idPrestamo}?nuevo=1`)
      }}>
        <p className="aviso">
          No se borra nada: este préstamo se cierra con todo su historial y se abre uno nuevo por el saldo, con las
          condiciones nuevas. Los socios siguen con el capital que tienen
          {p.capitalSocios > 0 ? ' más el interés que todavía se les debe, que pasa a ser capital suyo en el préstamo nuevo (no se les paga en efectivo)' : ''}.
        </p>
        <label className="campo">
          <span>Fecha del refinanciamiento</span>
          <input className="entrada" type="date" required max={hoyISO()} min={p.fechaDesembolso} value={dia}
            onChange={(e) => setDia(e.target.value)} />
        </label>
        {c && (
          <div className="bloque" style={{ display: 'grid', gap: 6, fontSize: 'var(--t-s)' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between' }}><span>Capital que debe</span><span className="num">{dinero(c.capitalPendiente)}</span></div>
            <div style={{ display: 'flex', justifyContent: 'space-between' }}>
              <span>Interés{c.moraProyectada > 0 ? ' y mora' : ''} pendiente</span><span className="num">{dinero(interesQuePasa)}</span>
            </div>
            {extra > 0 && (
              <div style={{ display: 'flex', justifyContent: 'space-between' }}><span>Dinero nuevo que recibe</span><span className="num">{dinero(extra)}</span></div>
            )}
            <div style={{ display: 'flex', justifyContent: 'space-between', borderTop: '1px solid var(--borde)', paddingTop: 6 }}>
              <strong>Capital del préstamo nuevo</strong><strong className="num">{dinero(nuevoCapital)}</strong>
            </div>
          </div>
        )}
        {interesQuePasa > 0 && (
          <p className="aviso">
            El interés pendiente de {dinero(interesQuePasa)} pasa al capital nuevo. Si el cliente le paga ese interés ahora,
            cierre esta hoja y regístrelo primero con "Registrar pago"; así el préstamo nuevo queda solo por el capital.
          </p>
        )}
        <label className="campo">
          <span>Dinero adicional que le entrega (opcional)</span>
          <input className="entrada num" inputMode="decimal" placeholder="0.00" value={adicional} onChange={(e) => setAdicional(e.target.value)}
            aria-invalid={!!errorDeCampo(m.error, 'montoAdicional')} />
        </label>
        <label className="campo">
          <span>Tasa mensual nueva (%)</span>
          <input className="entrada num" inputMode="decimal" required value={tasaTxt} onChange={(e) => setTasaTxt(e.target.value)}
            style={{ maxWidth: '8rem' }} aria-invalid={!!errorDeCampo(m.error, 'tasaCliente')} />
        </label>
        <label className="campo">
          <span>Primer cobro del préstamo nuevo (opcional)</span>
          <input className="entrada" type="date" min={dia} value={primerCobro} onChange={(e) => setPrimerCobro(e.target.value)} />
          <small className="texto-suave">Si lo deja vacío, el mismo día del mes siguiente.</small>
        </label>
        <label className="campo">
          <span>Motivo</span>
          <input className="entrada" required maxLength={250} value={motivo} onChange={(e) => setMotivo(e.target.value)}
            placeholder="Ej.: pidió más plazo y S/ 200 más" />
        </label>
        <AvisoError error={cot.error ?? m.error} />
        <button className="boton boton-principal boton-ancho" disabled={m.isPending || !c || saldo <= 0 || !motivo.trim() || !tasaNueva}>
          {m.isPending ? 'Refinanciando…' : `Refinanciar por ${dinero(nuevoCapital)}`}
        </button>
      </form>
    </Hoja>
  )
}

export function HojaObservaciones({ p, abierta, alCerrar }: Base & { p: PrestamoResumen }) {
  const [texto, setTexto] = useState(p.observaciones ?? '')
  const m = useObservaciones(p.idPrestamo)
  const avisar = useAvisar()
  return (
    <Hoja abierta={abierta} alCerrar={alCerrar} titulo="Notas del préstamo">
      <form className="formulario" onSubmit={async (e) => {
        e.preventDefault()
        await m.mutateAsync(texto)
        avisar('Notas guardadas')
        alCerrar()
      }}>
        <label className="campo">
          <span>Notas</span>
          <textarea className="entrada" value={texto} onChange={(e) => setTexto(e.target.value)} />
        </label>
        <AvisoError error={m.error} />
        <button className="boton boton-principal boton-ancho" disabled={m.isPending}>
          {m.isPending ? 'Guardando…' : 'Guardar notas'}
        </button>
      </form>
    </Hoja>
  )
}

/** Menú de "Editar préstamo": qué se puede cambiar y qué no, según las reglas de la base. */
export function HojaEditar({
  p, tienePagos, abierta, alCerrar, alElegir,
}: Base & { p: PrestamoResumen; tienePagos: boolean; alElegir: (o: 'corregir' | 'fecha' | 'refinanciar' | 'notas') => void }) {
  return (
    <Hoja abierta={abierta} alCerrar={alCerrar} titulo="Editar préstamo" bajada={p.cliente}>
      <div className="menu-hoja">
        <button type="button" disabled={tienePagos} onClick={() => alElegir('corregir')}>
          <strong>Corregir cliente, monto, porcentaje o socios</strong>
          <span>
            {tienePagos
              ? 'Ya tiene pagos, así que estos datos quedan fijos. Puede cambiar la fecha de cobro o las notas.'
              : 'Se registra de nuevo con los datos corregidos y el original queda anulado.'}
          </span>
        </button>
        <button type="button" onClick={() => alElegir('fecha')}>
          <strong>Reprogramar fecha de cobro</strong>
          <span>Hoy cobra los días {p.diaCobro}. Si la mueve más tarde, se cobran los días extra.</span>
        </button>
        <button type="button" onClick={() => alElegir('refinanciar')}>
          <strong>Refinanciar</strong>
          <span>Nuevo monto, tasa o plazo sin borrar nada: este préstamo se cierra y se abre uno nuevo por el saldo.</span>
        </button>
        <button type="button" onClick={() => alElegir('notas')}>
          <strong>Notas</strong>
          <span>{p.observaciones || 'Sin notas'}</span>
        </button>
      </div>
    </Hoja>
  )
}

/** Registra que se le devolvió al cliente (parte de) lo que pagó de más (v2.4). */
export function HojaDevolverExcedente({ p, excedente, abierta, alCerrar }: Base & { p: PrestamoResumen; excedente: Excedente }) {
  const [montoTxt, setMontoTxt] = useState('')
  const [dia, setDia] = useState(hoyISO())
  const [motivo, setMotivo] = useState('')
  const m = useDevolverExcedente(p.idPrestamo)
  const avisar = useAvisar()
  const monto = aNumero(montoTxt)
  const excede = monto > excedente.disponible
  const cerrar = () => {
    setMontoTxt('')
    setDia(hoyISO())
    setMotivo('')
    m.reset()
    alCerrar()
  }
  return (
    <Hoja abierta={abierta} alCerrar={cerrar} titulo="Devolver excedente" bajada={p.cliente}>
      <form className="formulario" onSubmit={async (e) => {
        e.preventDefault()
        await m.mutateAsync({ monto, fecha: dia, motivo: motivo.trim() })
        avisar('Devolución registrada')
        cerrar()
      }}>
        <p className="aviso num">
          El cliente pagó {dinero(excedente.total)} de más{excedente.devuelto > 0 ? ` y ya se le devolvieron ${dinero(excedente.devuelto)}` : ''}.
          Queda por devolver {dinero(excedente.disponible)}.
        </p>
        <label className="campo">
          <span>Monto que le devuelve</span>
          <div className="entrada-dinero">
            <input className="entrada entrada-grande num" inputMode="decimal" required autoFocus placeholder="0.00"
              pattern="^\d+([.,]\d{1,2})?$" value={montoTxt} onChange={(e) => setMontoTxt(e.target.value)} aria-invalid={excede} />
          </div>
          <small className={excede ? 'error-campo' : undefined}>
            {excede ? `No puede ser más de ${dinero(excedente.disponible)}.` : ''}
            <button type="button" className="boton boton-chico boton-borde" style={{ marginLeft: excede ? 8 : 0 }}
              onClick={() => setMontoTxt(String(excedente.disponible))}>Todo ({dinero(excedente.disponible)})</button>
          </small>
        </label>
        <label className="campo">
          <span>Fecha</span>
          <input className="entrada" type="date" required max={hoyISO()} min={p.fechaDesembolso} value={dia} onChange={(e) => setDia(e.target.value)} />
          {/^\d{4}-\d{2}-\d{2}$/.test(dia) && <small className="fecha-palabras">{fechaEnPalabras(dia)}</small>}
        </label>
        <label className="campo">
          <span>Motivo</span>
          <input className="entrada" required maxLength={300} value={motivo} onChange={(e) => setMotivo(e.target.value)}
            placeholder="Ej.: se le devolvió en efectivo" />
        </label>
        <AvisoError error={m.error} />
        <button className="boton boton-principal boton-ancho" disabled={m.isPending || !(monto > 0) || excede || !motivo.trim()}>
          {m.isPending ? 'Guardando…' : `Registrar devolución de ${dinero(monto > 0 ? monto : 0)}`}
        </button>
      </form>
    </Hoja>
  )
}