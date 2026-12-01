import { useState } from 'react'
import { Link } from 'react-router'
import { useCuentas, useLiquidarCuenta, useLiquidarObligacion, useObligaciones } from '../api/consultas'
import type { CuentaFamiliar, Obligacion } from '../api/types'
import { useSesion } from '../auth/Sesion'
import { AvisoError, Cargando, Vacio } from '../components/Estados'
import { Familiar, useNombreFamiliar } from '../components/Familiar'
import { Hoja } from '../components/Hoja'
import { useAvisar } from '../components/Notificacion'
import { dinero, fecha, hoyISO, nombreOrigen } from '../lib/formato'

export function Cuentas() {
  const { usuario, esAdmin } = useSesion()
  const nombre = useNombreFamiliar()
  const cuentas = useCuentas()
  const [estado, setEstado] = useState<'PENDIENTE' | 'LIQUIDADA'>('PENDIENTE')
  const oblig = useObligaciones({ estado })
  const [cuenta, setCuenta] = useState<CuentaFamiliar | null>(null)
  const [unaObligacion, setUnaObligacion] = useState<Obligacion | null>(null)

  const yo = usuario?.codigo
  const quien = (cod: string) => (cod === yo ? 'Usted' : nombre(cod))
  const aQuien = (cod: string) => (cod === yo ? 'usted' : nombre(cod))
  const conSaldo = (cuentas.data ?? []).filter((c) => c.totalPendiente > 0)
  // Lo marca como pagado quien recibe el dinero (o el administrador): así nadie da por saldada su propia deuda.
  const puedeMarcar = (idAcreedor: number) => esAdmin || usuario?.idUsuario === idAcreedor

  return (
    <>
      <header className="encabezado">
        <div>
          <h1>Cuentas familiares</h1>
          <p>Lo que cada titular les debe a sus socios: el interés de cada mes y el capital que el cliente devolvió. Cuando alguien paga, lo marca como recibido quien recibe el dinero.</p>
        </div>
      </header>

      <section className="seccion" aria-labelledby="t-saldos">
        <h2 id="t-saldos">Saldos entre ustedes</h2>
        {cuentas.isLoading && <Cargando filas={3} />}
        <AvisoError error={cuentas.error} reintentar={() => cuentas.refetch()} />
        {cuentas.data && conSaldo.length === 0 && (
          <div className="lista"><Vacio titulo="Están a mano">Nadie le debe nada a nadie por ahora.</Vacio></div>
        )}
        {conSaldo.length > 0 && (
          <ul className="lista">
            {conSaldo.map((c) => (
              <li key={`${c.idDeudor}-${c.idAcreedor}`} className="fila">
                <span style={{ display: 'flex' }}>
                  <Familiar codigo={c.deudorCodigo} />
                  <span style={{ marginLeft: -10 }}><Familiar codigo={c.acreedorCodigo} /></span>
                </span>
                <div className="fila-texto">
                  <div className="fila-titulo" style={{ whiteSpace: 'normal' }}>
                    {quien(c.deudorCodigo)} le debe a {aQuien(c.acreedorCodigo)}
                  </div>
                  <div className="fila-detalle num">
                    {dinero(c.interesPendiente)} de interés{c.capitalPendiente > 0 ? `, ${dinero(c.capitalPendiente)} de capital` : ''}
                    {c.deudaMasAntigua ? `, desde el ${fecha(c.deudaMasAntigua)}` : ''}
                  </div>
                </div>
                <div className="fila-monto num">
                  {dinero(c.totalPendiente)}
                  {puedeMarcar(c.idAcreedor) ? (
                    <small>
                      <button type="button" className="boton boton-chico boton-secundario" style={{ marginTop: 6 }} onClick={() => setCuenta(c)}>
                        Recibido
                      </button>
                    </small>
                  ) : (
                    <small>Lo confirma {aQuien(c.acreedorCodigo)}</small>
                  )}
                </div>
              </li>
            ))}
          </ul>
        )}
      </section>

      <section className="seccion" aria-labelledby="t-detalle">
        <h2 id="t-detalle">Detalle</h2>
        <div className="segmentos" role="group" aria-label="Estado">
          <button type="button" aria-pressed={estado === 'PENDIENTE'} onClick={() => setEstado('PENDIENTE')}>Pendientes</button>
          <button type="button" aria-pressed={estado === 'LIQUIDADA'} onClick={() => setEstado('LIQUIDADA')}>Pagadas</button>
        </div>
        {oblig.isLoading && <Cargando filas={4} />}
        <AvisoError error={oblig.error} />
        {oblig.data?.length === 0 && <p className="bloque texto-suave">No hay deudas {estado === 'PENDIENTE' ? 'pendientes' : 'pagadas'}.</p>}
        {!!oblig.data?.length && (
          <ul className="lista">
            {[...oblig.data].reverse().map((o) => (
              <li key={o.idObligacion} className="fila">
                <Familiar codigo={o.acreedorCodigo} chico />
                <div className="fila-texto">
                  <div className="fila-titulo">
                    <Link to={`/prestamos/${o.idPrestamo}`} style={{ textDecoration: 'none' }}>{o.cliente}</Link>
                  </div>
                  <div className="fila-detalle">
                    {nombreOrigen[o.origen] ?? o.origen}{o.numeroPeriodo ? ` ${o.numeroPeriodo}` : ''}: de {aQuien(o.deudorCodigo)} a {aQuien(o.acreedorCodigo)}
                  </div>
                </div>
                <div className="fila-monto num">
                  {dinero(o.monto)}
                  {o.estado === 'PENDIENTE' && puedeMarcar(o.idAcreedor) ? (
                    <small>
                      <button type="button" className="boton boton-chico boton-borde" style={{ marginTop: 6 }} onClick={() => setUnaObligacion(o)}>
                        Pagada
                      </button>
                    </small>
                  ) : o.estado === 'PENDIENTE' ? (
                    <small>Pendiente</small>
                  ) : o.capitalizadoEnPrestamo ? (
                    <small>{fecha(o.fechaLiquidacion)}: pasó a capital en el #{o.capitalizadoEnPrestamo}</small>
                  ) : (
                    <small>{fecha(o.fechaLiquidacion)}</small>
                  )}
                </div>
              </li>
            ))}
          </ul>
        )}
      </section>

      <HojaLiquidarCuenta cuenta={cuenta} alCerrar={() => setCuenta(null)} quien={quien} aQuien={aQuien} />
      <HojaLiquidarUna o={unaObligacion} alCerrar={() => setUnaObligacion(null)} quien={quien} aQuien={aQuien} />
    </>
  )
}

interface Nombres {
  quien: (c: string) => string
  aQuien: (c: string) => string
}

function HojaLiquidarCuenta({ cuenta, alCerrar, quien, aQuien }: Nombres & { cuenta: CuentaFamiliar | null; alCerrar: () => void }) {
  const [corte, setCorte] = useState(hoyISO())
  const m = useLiquidarCuenta()
  const avisar = useAvisar()
  return (
    <Hoja abierta={!!cuenta} alCerrar={() => { m.reset(); alCerrar() }} titulo="Marcar como pagado"
      bajada={cuenta ? `${quien(cuenta.deudorCodigo)} le pagó a ${aQuien(cuenta.acreedorCodigo)}` : undefined}>
      {cuenta && (
        <form className="formulario" onSubmit={async (e) => {
          e.preventDefault()
          const r = await m.mutateAsync({ idDeudor: cuenta.idDeudor, idAcreedor: cuenta.idAcreedor, fechaCorte: corte })
          avisar(`${r.cantidad} deudas pagadas por ${dinero(r.total)}`)
          alCerrar()
        }}>
          <p className="aviso num">Se marcan como pagadas todas las deudas pendientes hasta la fecha que elija. Total hoy: {dinero(cuenta.totalPendiente)}.</p>
          <label className="campo">
            <span>Pagó lo generado hasta</span>
            <input className="entrada" type="date" required max={hoyISO()} value={corte} onChange={(e) => setCorte(e.target.value)} />
          </label>
          <AvisoError error={m.error} />
          <button className="boton boton-principal boton-ancho" disabled={m.isPending}>{m.isPending ? 'Guardando…' : 'Marcar como pagado'}</button>
        </form>
      )}
    </Hoja>
  )
}

function HojaLiquidarUna({ o, alCerrar, quien, aQuien }: Nombres & { o: Obligacion | null; alCerrar: () => void }) {
  const [dia, setDia] = useState(hoyISO())
  const m = useLiquidarObligacion()
  const avisar = useAvisar()
  return (
    <Hoja abierta={!!o} alCerrar={() => { m.reset(); alCerrar() }} titulo="Marcar deuda como pagada"
      bajada={o ? `${dinero(o.monto)} de ${quien(o.deudorCodigo)} a ${aQuien(o.acreedorCodigo)}, ${o.cliente}` : undefined}>
      {o && (
        <form className="formulario" onSubmit={async (e) => {
          e.preventDefault()
          await m.mutateAsync({ id: o.idObligacion, fecha: dia })
          avisar('Deuda marcada como pagada')
          alCerrar()
        }}>
          <label className="campo">
            <span>Fecha en que se pagó</span>
            <input className="entrada" type="date" required max={hoyISO()} value={dia} onChange={(e) => setDia(e.target.value)} />
          </label>
          <AvisoError error={m.error} />
          <button className="boton boton-principal boton-ancho" disabled={m.isPending}>{m.isPending ? 'Guardando…' : 'Marcar como pagada'}</button>
        </form>
      )}
    </Hoja>
  )
}
