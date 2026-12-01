import { useState } from 'react'
import { Link } from 'react-router'
import { useClientes } from '../api/consultas'
import { AvisoError, Cargando, Vacio } from '../components/Estados'
import { HojaCliente } from '../components/HojaCliente'
import { IconoBuscar, IconoMasSimple } from '../components/Iconos'
import { dinero } from '../lib/formato'
import { useDemora } from '../lib/useDemora'

function iniciales(n: string, a?: string | null) {
  return ((n[0] ?? '') + (a?.[0] ?? n[1] ?? '')).toUpperCase()
}

export function Clientes() {
  const [texto, setTexto] = useState('')
  const [inactivos, setInactivos] = useState(false)
  const [nuevo, setNuevo] = useState(false)
  const q = useDemora(texto.trim())
  const lista = useClientes(q, inactivos)
  const items = lista.data ?? []

  return (
    <>
      <header className="encabezado">
        <div>
          <h1>Clientes</h1>
          <p>Son de toda la familia: aquí se ve cuánto debe cada uno en total.</p>
        </div>
        <button type="button" className="boton boton-principal flotante" onClick={() => setNuevo(true)}>
          <IconoMasSimple />Nuevo cliente
        </button>
      </header>

      <div className="buscador">
        <IconoBuscar />
        <input className="entrada" type="search" placeholder="Nombre, apodo, DNI o teléfono" aria-label="Buscar cliente"
          value={texto} onChange={(e) => setTexto(e.target.value)} />
      </div>
      <label className="casilla" style={{ marginTop: -8, marginBottom: 8 }}>
        <input type="checkbox" checked={inactivos} onChange={(e) => setInactivos(e.target.checked)} />
        Mostrar también los desactivados
      </label>

      {lista.isLoading && <Cargando filas={6} />}
      <AvisoError error={lista.error} reintentar={() => lista.refetch()} />
      {lista.data && items.length === 0 && (
        <div className="lista">
          <Vacio titulo={q ? 'Nadie coincide con la búsqueda' : 'Aún no hay clientes'}
            accion={<button type="button" className="boton boton-secundario" onClick={() => setNuevo(true)}>Registrar cliente</button>}>
            {q ? 'Pruebe con el apodo o el teléfono.' : 'Registre a la primera persona a la que la familia le presta.'}
          </Vacio>
        </div>
      )}
      {items.length > 0 && (
        <ul className="lista">
          {items.map((c) => (
            <li key={c.idCliente}>
              <Link className="fila" to={`/clientes/${c.idCliente}`} style={c.activo ? undefined : { opacity: 0.55 }}>
                <span className="familiar" style={{ background: 'var(--pizarra)', color: 'var(--tiza)' }} aria-hidden="true">
                  {iniciales(c.nombres, c.apellidos)}
                </span>
                <div className="fila-texto">
                  <div className="fila-titulo">{c.nombres} {c.apellidos ?? ''}</div>
                  <div className="fila-detalle">
                    {[c.apodo && `«${c.apodo}»`, c.activo ? null : 'Desactivado', c.referente && `recomendado por ${c.referente}`]
                      .filter(Boolean).join(', ') || (c.telefono ?? 'Sin teléfono')}
                  </div>
                </div>
                <div className="fila-monto num">
                  {c.prestamosActivos ? dinero(c.capitalPendienteTotal) : <span className="texto-suave" style={{ fontSize: 'var(--t-s)' }}>Sin deuda</span>}
                  {c.prestamosActivos > 0 && <small>{c.prestamosActivos} {c.prestamosActivos === 1 ? 'préstamo' : 'préstamos'}</small>}
                </div>
              </Link>
            </li>
          ))}
        </ul>
      )}

      <HojaCliente abierta={nuevo} alCerrar={() => setNuevo(false)} />
    </>
  )
}
