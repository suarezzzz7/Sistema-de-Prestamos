import { useState } from 'react'
import { useSearchParams } from 'react-router'
import { useAgenda } from '../api/consultas'
import { AvisoError, Cargando, Vacio } from '../components/Estados'
import { FilaAgenda } from '../components/Filas'
import { dinero } from '../lib/formato'

export function Cobros() {
  const [params] = useSearchParams()
  const [morosos, setMorosos] = useState(params.get('atrasados') === '1')
  const q = useAgenda(morosos)
  const items = q.data ?? []
  const total = items.reduce((s, i) => s + i.totalParaPonerseAlDia, 0)

  return (
    <>
      <header className="encabezado">
        <div>
          <h1>Cobros</h1>
          <p>
            {q.data
              ? items.length
                ? `${items.length} ${items.length === 1 ? 'préstamo' : 'préstamos'}, ${dinero(total)} en total`
                : 'Nada pendiente'
              : 'Lo que le toca cobrar, del más urgente al más lejano.'}
          </p>
        </div>
      </header>

      <div className="segmentos" role="group" aria-label="Filtrar cobros">
        <button type="button" aria-pressed={!morosos} onClick={() => setMorosos(false)}>Todos los pendientes</button>
        <button type="button" aria-pressed={morosos} onClick={() => setMorosos(true)}>Solo atrasados</button>
      </div>

      {q.isLoading && <Cargando filas={6} />}
      <AvisoError error={q.error} reintentar={() => q.refetch()} />
      {q.data && items.length === 0 && (
        <div className="lista">
          <Vacio titulo={morosos ? 'Nadie está atrasado' : 'No hay cobros pendientes'}>
            {morosos ? 'Todos sus clientes están al día.' : 'Sus préstamos activos aparecerán aquí con su fecha de cobro.'}
          </Vacio>
        </div>
      )}
      {items.length > 0 && (
        <ul className="lista">
          {items.map((i) => <FilaAgenda key={i.idPrestamo} item={i} />)}
        </ul>
      )}
    </>
  )
}
