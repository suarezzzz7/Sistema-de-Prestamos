// La pila de cápsulas del inicio. Cada cápsula se levanta al pasar el cursor y, al tocarla,
// se abre con el detalle de cómo se forma esa cifra. Solo una abierta a la vez.
import { useState, type ReactNode } from 'react'
import { Link } from 'react-router'
import { useCuentas, usePrestamos } from '../api/consultas'
import type { DashboardUsuario } from '../api/types'
import { useSesion } from '../auth/Sesion'
import { dinero } from '../lib/formato'
import { Familiar, useNombreFamiliar } from './Familiar'

type Clave = 'calle' | 'otros' | 'interes' | 'meDeben' | 'debo' | 'ganancia'

export function PilaResumen({ d }: { d: DashboardUsuario }) {
  const [abierta, setAbierta] = useState<Clave | null>(null)
  const alternar = (c: Clave) => setAbierta((a) => (a === c ? null : c))
  const p = (c: Clave, etiqueta: string, valor: number, detalle: ReactNode) => (
    <Capsula clave={c} etiqueta={etiqueta} valor={valor} abierta={abierta === c} alTocar={() => alternar(c)}>
      {abierta === c && detalle}
    </Capsula>
  )
  return (
    <ol className={`pila${abierta ? ' pila-abierta' : ''}`} aria-label="Su dinero">
      {p('calle', 'Su capital prestado a clientes', d.capitalPropioEnCalle, <DetalleCalle />)}
      {p('otros', 'Su capital en préstamos de otros familiares', d.capitalEnPrestamosDeOtros, <DetalleOtros />)}
      {p('interes', 'Interés cobrado a clientes', d.interesCobradoAClientes, <DetalleInteres />)}
      {p('meDeben', 'Le debe la familia', d.porCobrarAFamilia, <DetalleCuentas modo="meDeben" />)}
      {p('debo', 'Usted le debe a la familia', d.porPagarAFamilia, <DetalleCuentas modo="debo" />)}
      {p('ganancia', 'Ganancia neta', d.gananciaNeta, <DetalleGanancia d={d} />)}
    </ol>
  )
}

function Capsula({ clave, etiqueta, valor, abierta, alTocar, children }: {
  clave: Clave; etiqueta: string; valor: number; abierta: boolean; alTocar: () => void; children: ReactNode
}) {
  return (
    <li className={`capsula${abierta ? ' capsula-abierta' : ''}`}>
      <button type="button" className="capsula-boton" aria-expanded={abierta} aria-controls={`capsula-${clave}`} onClick={alTocar}>
        <span>{etiqueta}</span>
        <strong className="num">{dinero(valor)}</strong>
      </button>
      <div className="capsula-cuerpo" id={`capsula-${clave}`}>
        <div>{children}</div>
      </div>
    </li>
  )
}

// ---------- Detalles ----------

function Lista({ cargando, vacio, children, ver }: { cargando: boolean; vacio: string | null; children: ReactNode; ver?: { a: string; texto: string } }) {
  return (
    <div className="capsula-detalle">
      {cargando ? <p>Cargando…</p> : vacio ? <p>{vacio}</p> : <ul>{children}</ul>}
      {ver && <Link to={ver.a} className="capsula-ver">{ver.texto}</Link>}
    </div>
  )
}

function DetalleCalle() {
  const q = usePrestamos({ estado: 'ACTIVO', rol: 'TITULAR' })
  const items = (q.data ?? []).filter((x) => x.capitalPropioTitular > 0 && x.capitalPendiente > 0)
  return (
    <Lista cargando={q.isLoading} vacio={items.length ? null : 'No tiene capital propio prestado ahora.'}
      ver={{ a: '/prestamos?rol=TITULAR', texto: 'Ver mis préstamos' }}>
      {items.map((x) => (
        <li key={x.idPrestamo}>
          <Link to={`/prestamos/${x.idPrestamo}`}>
            <span>{x.cliente}{x.capitalSocios > 0 ? <small> con socios</small> : null}</span>
            <strong className="num">{dinero(x.capitalPropioTitular)}</strong>
          </Link>
        </li>
      ))}
    </Lista>
  )
}

function DetalleOtros() {
  const q = usePrestamos({ estado: 'ACTIVO', rol: 'SOCIO' })
  const nombre = useNombreFamiliar()
  const items = q.data ?? []
  return (
    <Lista cargando={q.isLoading} vacio={items.length ? null : 'No es socio de ningún préstamo activo.'}
      ver={{ a: '/prestamos?rol=SOCIO', texto: 'Ver préstamos donde es socio' }}>
      {items.map((x) => (
        <li key={x.idPrestamo}>
          <Link to={`/prestamos/${x.idPrestamo}`}>
            <Familiar codigo={x.titularCodigo} chico />
            <span>{x.cliente}<small> de {nombre(x.titularCodigo)}</small></span>
            <strong className="num">{dinero(x.capitalPendiente)}</strong>
          </Link>
        </li>
      ))}
    </Lista>
  )
}

function DetalleInteres() {
  const q = usePrestamos({ rol: 'TITULAR' })
  const items = (q.data ?? []).filter((x) => x.interesPagado > 0).sort((a, b) => b.interesPagado - a.interesPagado)
  return (
    <Lista cargando={q.isLoading} vacio={items.length ? null : 'Todavía no ha cobrado interés.'}>
      {items.slice(0, 8).map((x) => (
        <li key={x.idPrestamo}>
          <Link to={`/prestamos/${x.idPrestamo}`}>
            <span>{x.cliente}{x.estado !== 'ACTIVO' ? <small> terminado</small> : null}</span>
            <strong className="num">{dinero(x.interesPagado)}</strong>
          </Link>
        </li>
      ))}
    </Lista>
  )
}

function DetalleCuentas({ modo }: { modo: 'meDeben' | 'debo' }) {
  const q = useCuentas()
  const { usuario } = useSesion()
  const nombre = useNombreFamiliar()
  const yo = usuario?.idUsuario
  const items = (q.data ?? []).filter((c) => c.totalPendiente > 0 && (modo === 'meDeben' ? c.idAcreedor === yo : c.idDeudor === yo))
  return (
    <Lista cargando={q.isLoading} vacio={items.length ? null : modo === 'meDeben' ? 'Nadie le debe nada.' : 'No le debe nada a nadie.'}
      ver={{ a: '/cuentas', texto: 'Ir a cuentas familiares' }}>
      {items.map((c) => {
        const otro = modo === 'meDeben' ? c.deudorCodigo : c.acreedorCodigo
        return (
          <li key={`${c.idDeudor}-${c.idAcreedor}`}>
            <Link to="/cuentas">
              <Familiar codigo={otro} chico />
              <span>
                {nombre(otro)}
                <small> {dinero(c.interesPendiente)} de interés{c.capitalPendiente > 0 ? `, ${dinero(c.capitalPendiente)} de capital` : ''}</small>
              </span>
              <strong className="num">{dinero(c.totalPendiente)}</strong>
            </Link>
          </li>
        )
      })}
    </Lista>
  )
}

function DetalleGanancia({ d }: { d: DashboardUsuario }) {
  return (
    <div className="capsula-detalle">
      <ul>
        <li><div><span>Interés cobrado a clientes</span><strong className="num">{dinero(d.interesCobradoAClientes)}</strong></div></li>
        <li><div><span>Interés que paga a sus socios</span><strong className="num">− {dinero(d.interesQuePagaASocios)}</strong></div></li>
        <li><div><span>Interés ganado como socio</span><strong className="num">+ {dinero(d.interesGanadoComoSocio)}</strong></div></li>
      </ul>
    </div>
  )
}
