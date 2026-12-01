import { useState } from 'react'
import { Link, useSearchParams } from 'react-router'
import { usePrestamos } from '../api/consultas'
import { AvisoError, Cargando, Vacio } from '../components/Estados'
import { FilaPrestamo } from '../components/Filas'
import { IconoBuscar, IconoMasSimple } from '../components/Iconos'
import { useDemora } from '../lib/useDemora'

const ESTADOS = [
  ['ACTIVO', 'Activos'],
  ['TERMINADO', 'Terminados'],
  ['INCOBRABLE', 'Incobrables'],
  ['', 'Todos'],
] as const

const ROLES = [
  ['', 'Todos'],
  ['TITULAR', 'A mi nombre'],
  ['SOCIO', 'Soy socio'],
] as const

export function Prestamos() {
  const [params, setParams] = useSearchParams()
  const estado = params.get('estado') ?? 'ACTIVO'
  const rol = params.get('rol') ?? ''
  const [texto, setTexto] = useState(params.get('q') ?? '')
  const q = useDemora(texto.trim())
  const lista = usePrestamos({ estado: estado || undefined, rol: rol || undefined, q: q || undefined })

  const poner = (k: string, v: string) => {
    const n = new URLSearchParams(params)
    if (v === '' && k === 'rol') n.delete(k)
    else n.set(k, v)
    setParams(n, { replace: true })
  }

  const items = lista.data ?? []

  return (
    <>
      <header className="encabezado">
        <div>
          <h1>Préstamos</h1>
          <p>{lista.data ? `${items.length} ${items.length === 1 ? 'préstamo' : 'préstamos'}` : 'Los suyos y en los que es socio.'}</p>
        </div>
        <Link to="/prestamos/nuevo" className="boton boton-principal boton-chico">
          <IconoMasSimple />Nuevo
        </Link>
      </header>

      <div className="buscador">
        <IconoBuscar />
        <input className="entrada" type="search" placeholder="Buscar por cliente" aria-label="Buscar por cliente"
          value={texto} onChange={(e) => setTexto(e.target.value)} />
      </div>

      <div className="segmentos" role="group" aria-label="Estado">
        {ESTADOS.map(([v, t]) => (
          <button key={v} type="button" aria-pressed={estado === v} onClick={() => poner('estado', v)}>{t}</button>
        ))}
      </div>
      <div className="segmentos" role="group" aria-label="Mi papel">
        {ROLES.map(([v, t]) => (
          <button key={v} type="button" aria-pressed={rol === v} onClick={() => poner('rol', v)}>{t}</button>
        ))}
      </div>

      {lista.isLoading && <Cargando filas={6} />}
      <AvisoError error={lista.error} reintentar={() => lista.refetch()} />
      {lista.data && items.length === 0 && (
        <div className="lista">
          <Vacio titulo="No hay préstamos con estos filtros"
            accion={<Link className="boton boton-secundario" to="/prestamos/nuevo">Registrar un préstamo</Link>}>
            Cambie los filtros o registre uno nuevo.
          </Vacio>
        </div>
      )}
      {items.length > 0 && (
        <ul className="lista">
          {items.map((p) => <FilaPrestamo key={p.idPrestamo} p={p} />)}
        </ul>
      )}
    </>
  )
}
