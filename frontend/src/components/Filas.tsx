import { Link } from 'react-router'
import type { AgendaItem, PrestamoResumen } from '../api/types'
import { cuandoCobrar, dinero, nombreEstado, tasa } from '../lib/formato'
import { Familiar } from './Familiar'

export function FilaAgenda({ item }: { item: AgendaItem }) {
  const atrasado = item.diasAtraso > 0
  return (
    <li>
      <Link className="fila" to={`/prestamos/${item.idPrestamo}`}>
        <Familiar codigo={item.titularCodigo} />
        <div className="fila-texto">
          <div className="fila-titulo">{item.cliente}</div>
          <div className={`fila-detalle${atrasado ? ' texto-atraso' : ''}`}>
            {cuandoCobrar(item.fechaProximoCobro, item.diasAtraso)}
          </div>
        </div>
        <div className="fila-monto num">
          {dinero(item.totalParaPonerseAlDia)}
          <small>{item.moraProyectada > 0 ? `incluye ${dinero(item.moraProyectada)} de mora` : 'para ponerse al día'}</small>
        </div>
      </Link>
    </li>
  )
}

export function EtiquetaEstado({ p }: { p: Pick<PrestamoResumen, 'estado' | 'diasAtraso'> }) {
  if (p.estado === 'ACTIVO' && p.diasAtraso > 0) return <span className="etiqueta etiqueta-atraso">{p.diasAtraso} d de atraso</span>
  if (p.estado === 'ACTIVO') return <span className="etiqueta etiqueta-al-dia">Al día</span>
  if (p.estado === 'TERMINADO') return <span className="etiqueta">Terminado</span>
  return <span className="etiqueta etiqueta-apagada">{nombreEstado[p.estado] ?? p.estado}</span>
}

export function FilaPrestamo({ p }: { p: PrestamoResumen }) {
  const activo = p.estado === 'ACTIVO'
  const atrasado = activo && p.diasAtraso > 0
  return (
    <li>
      <Link className="fila" to={`/prestamos/${p.idPrestamo}`}>
        <Familiar codigo={p.titularCodigo} />
        <div className="fila-texto">
          <div className="fila-titulo">{p.cliente}</div>
          <div className="fila-detalle">
            {p.capitalSocios > 0 ? 'Familiar, ' : ''}{dinero(p.capitalTotal)} al {tasa(p.tasaCliente)}
            {p.miRol === 'SOCIO' ? ', usted es socio' : ''}
          </div>
          {atrasado && (
            <div className="fila-detalle texto-atraso num">
              Mora {dinero(p.moraProyectada)}, debe {dinero(p.totalParaPonerseAlDia)} para ponerse al día
            </div>
          )}
        </div>
        <div className="fila-monto num">
          {activo ? dinero(p.capitalPendiente) : <EtiquetaEstado p={p} />}
          {activo && <small><EtiquetaEstado p={p} /></small>}
        </div>
      </Link>
    </li>
  )
}
