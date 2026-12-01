import { Link } from 'react-router'
import { useAgenda, useDashboard } from '../api/consultas'
import { useSesion } from '../auth/Sesion'
import { AvisoError, Cargando, Vacio } from '../components/Estados'
import { FilaAgenda } from '../components/Filas'
import { PilaResumen } from '../components/PilaResumen'
import { GraficoCobros } from '../components/Graficos'
import { dinero } from '../lib/formato'

function saludo() {
  const h = Number(new Intl.DateTimeFormat('es-PE', { hour: 'numeric', hour12: false, timeZone: 'America/Lima' }).format(new Date()))
  return h < 12 ? 'Buenos días' : h < 19 ? 'Buenas tardes' : 'Buenas noches'
}

export function Inicio() {
  const { usuario, esAdmin } = useSesion()
  const dash = useDashboard()
  const agenda = useAgenda()
  const d = dash.data
  const proximos = (agenda.data ?? []).slice(0, 6)
  const atrasados = (agenda.data ?? []).filter((i) => i.diasAtraso > 0)
  const moraTotal = atrasados.reduce((s, i) => s + i.moraProyectada, 0)
  const debenTotal = atrasados.reduce((s, i) => s + i.totalParaPonerseAlDia, 0)

  return (
    <div className="inicio">
      <section aria-labelledby="titulo-inicio">
        <h1 id="titulo-inicio" className="saludo">{saludo()}, {usuario?.nombres}</h1>
        <p className="saludo-pie">
          {d
            ? `${d.prestamosActivosTitular} préstamos a su nombre${d.prestamosActivosSocio ? ` y ${d.prestamosActivosSocio} como socio` : ''}${d.prestamosAtrasados ? `. ${d.prestamosAtrasados} con atraso.` : '.'}`
            : 'Su resumen de hoy.'}
        </p>

        {atrasados.length > 0 && (
          <Link to="/cobros?atrasados=1" className="alerta-mora" role="alert" style={{ textDecoration: 'none', marginBottom: 'var(--e-4)' }}>
            <strong>
              {atrasados.length === 1 ? '1 cliente atrasado' : `${atrasados.length} clientes atrasados`}
            </strong>
            <span className="num">
              Deben {dinero(debenTotal)} para ponerse al día{moraTotal > 0 ? `, de eso ${dinero(moraTotal)} es mora` : ''}. Toque para verlos.
            </span>
          </Link>
        )}

        {dash.isLoading && <Cargando filas={6} />}
        <AvisoError error={dash.error} reintentar={() => dash.refetch()} />
        {d && (
          <>
            <PilaResumen d={d} />
            <p className="texto-suave" style={{ fontSize: 'var(--t-xs)', marginTop: 'var(--e-3)' }}>Toque una cifra para ver de dónde sale.</p>
          </>
        )}
      </section>

      <div className="inicio-lado">
      <section className="seccion" aria-labelledby="titulo-proximos">
        <div className="seccion-cabeza">
          <h2 id="titulo-proximos">Próximos cobros</h2>
          <Link to="/cobros">Ver todos</Link>
        </div>
        {agenda.isLoading && <Cargando />}
        <AvisoError error={agenda.error} reintentar={() => agenda.refetch()} />
        {agenda.data && proximos.length === 0 && (
          <div className="lista">
            <Vacio titulo="No hay cobros pendientes"
              accion={<Link className="boton boton-secundario" to="/prestamos/nuevo">Registrar un préstamo</Link>}>
              Cuando registre un préstamo, aquí verá cuándo le toca cobrar.
            </Vacio>
          </div>
        )}
        {proximos.length > 0 && (
          <ul className="lista">
            {proximos.map((i) => <FilaAgenda key={i.idPrestamo} item={i} />)}
          </ul>
        )}
        {esAdmin && (
          <p style={{ marginTop: 'var(--e-4)', fontSize: 'var(--t-s)' }}>
            <Link to="/admin" className="texto-suave">Ver el resumen de toda la familia</Link>
          </p>
        )}
      </section>
      <GraficoCobros titulo="Lo que cobró por mes" />
      </div>
    </div>
  )
}
