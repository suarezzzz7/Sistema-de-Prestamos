import { useId, useState } from 'react'
import { useCobrosPorMes } from '../api/consultas'
import type { CobroMensual, DashboardUsuario, Periodo } from '../api/types'
import { dinero, dineroCorto, fecha, hoyISO } from '../lib/formato'
import { AvisoError } from './Estados'
import { Familiar } from './Familiar'

// Gráficos hechos con HTML y CSS (sin librerías): se adaptan solos al ancho y se leen con lector de pantalla.
// Colores de serie validados para daltonismo: --serie-1 (interés) y --serie-2 (capital), ver app.css.

const nombreMes = new Intl.DateTimeFormat('es-PE', { month: 'short' })
const nombreMesLargo = new Intl.DateTimeFormat('es-PE', { month: 'long', year: 'numeric' })
const aMes = (m: string) => new Date(Number(m.slice(0, 4)), Number(m.slice(5, 7)) - 1, 1)
const mesCorto = (m: string) => nombreMes.format(aMes(m)).replace('.', '')
const mesLargo = (m: string) => { const t = nombreMesLargo.format(aMes(m)); return t.charAt(0).toUpperCase() + t.slice(1) }

/** Techo "redondo" para el eje: 0, 50, 100, 200, 250, 500, 1000... */
function techo(n: number) {
  if (n <= 0) return 100
  const p = 10 ** Math.floor(Math.log10(n))
  for (const f of [1, 2, 2.5, 5, 10]) if (f * p >= n) return f * p
  return 10 * p
}

/** Barras apiladas de lo cobrado cada mes: interés abajo, capital devuelto arriba. */
export function GraficoCobros({ familia = false, titulo }: { familia?: boolean; titulo?: string }) {
  const q = useCobrosPorMes({ meses: 6, familia: familia || undefined })
  const [activo, setActivo] = useState<string | null>(null)
  const idTitulo = useId()
  const datos: CobroMensual[] = q.data ?? []
  const total = (d: CobroMensual) => d.interes + d.capital
  const max = techo(Math.max(0, ...datos.map(total)))
  const sumaInteres = datos.reduce((s, d) => s + d.interes, 0)
  const sumaCapital = datos.reduce((s, d) => s + d.capital, 0)
  const ultimo = datos[datos.length - 1]

  return (
    <section className="bloque grafico" aria-labelledby={idTitulo}>
      <div className="grafico-cabeza">
        <div>
          <h2 id={idTitulo}>{titulo ?? 'Lo cobrado por mes'}</h2>
          <p className="texto-suave">
            {datos.length ? `Últimos ${datos.length} meses: ${dinero(sumaInteres + sumaCapital)} en total` : 'Últimos 6 meses'}
          </p>
        </div>
        <ul className="leyenda" aria-label="Leyenda">
          <li><span className="muestra serie-1" />Interés y mora</li>
          <li><span className="muestra serie-2" />Capital devuelto</li>
        </ul>
      </div>

      <AvisoError error={q.error} reintentar={() => q.refetch()} />
      {q.isLoading && <div className="grafico-cargando" aria-hidden="true" />}

      {datos.length > 0 && (
        <>
          <div className="columnas" onMouseLeave={() => setActivo(null)}>
            <div className="eje" aria-hidden="true">
              {[max, max / 2, 0].map((v) => <span key={v}>{dineroCorto(v)}</span>)}
            </div>
            <div className="area">
              <div className="rejilla" aria-hidden="true"><i /><i /><i /></div>
              {datos.map((d) => {
                const t = total(d)
                const esUltimo = d === ultimo
                return (
                  <button key={d.mes} type="button" className="columna" aria-pressed={activo === d.mes}
                    aria-label={`${mesLargo(d.mes)}: interés ${dinero(d.interes)}, capital ${dinero(d.capital)}, total ${dinero(t)}`}
                    onMouseEnter={() => setActivo(d.mes)} onFocus={() => setActivo(d.mes)} onBlur={() => setActivo(null)}
                    onClick={() => setActivo(activo === d.mes ? null : d.mes)}>
                    <span className="grafico-pila" style={{ height: `${(t / max) * 100}%` }}>
                      {esUltimo && t > 0 && <span className="valor-columna num">{dineroCorto(t)}</span>}
                      {d.capital > 0 && <span className="grafico-segmento serie-2" style={{ flexGrow: d.capital }} />}
                      {d.interes > 0 && <span className="grafico-segmento serie-1" style={{ flexGrow: d.interes }} />}
                    </span>
                    <span className={`mes-etiqueta${esUltimo ? ' actual' : ''}`}>{mesCorto(d.mes)}</span>
                    {activo === d.mes && (
                      <span className="globo" role="tooltip">
                        <strong>{mesLargo(d.mes)}</strong>
                        <span><i className="muestra serie-1" />Interés y mora <b className="num">{dinero(d.interes)}</b></span>
                        <span><i className="muestra serie-2" />Capital <b className="num">{dinero(d.capital)}</b></span>
                        <span className="globo-total">Total <b className="num">{dinero(t)}</b></span>
                      </span>
                    )}
                  </button>
                )
              })}
            </div>
          </div>
          <details className="ver-tabla">
            <summary>Ver como tabla</summary>
            <table className="tabla num">
              <thead><tr><th>Mes</th><th>Interés y mora</th><th>Capital</th><th>Total</th></tr></thead>
              <tbody>
                {datos.map((d) => (
                  <tr key={d.mes}><td>{mesLargo(d.mes)}</td><td>{dinero(d.interes)}</td><td>{dinero(d.capital)}</td><td>{dinero(total(d))}</td></tr>
                ))}
              </tbody>
            </table>
          </details>
        </>
      )}
    </section>
  )
}

/** Barras horizontales: cuánto capital tiene cada familiar prestado hoy (lo propio más lo puesto en préstamos de otros). */
export function BarrasFamilia({ familiares }: { familiares: DashboardUsuario[] }) {
  const idTitulo = useId()
  const filas = familiares
    .map((f) => ({ f, total: f.capitalPropioEnCalle + f.capitalEnPrestamosDeOtros }))
    .sort((a, b) => b.total - a.total)
  const max = Math.max(1, ...filas.map((x) => x.total))
  return (
    <section className="bloque grafico" aria-labelledby={idTitulo}>
      <div className="grafico-cabeza">
        <div>
          <h2 id={idTitulo}>Capital en la calle por familiar</h2>
          <p className="texto-suave">Lo propio más lo que puso en préstamos de otros.</p>
        </div>
      </div>
      <ul className="barras-h">
        {filas.map(({ f, total }) => (
          <li key={f.idUsuario} title={`Propio ${dinero(f.capitalPropioEnCalle)} · En préstamos de otros ${dinero(f.capitalEnPrestamosDeOtros)}`}>
            <span className="barras-h-nombre"><Familiar codigo={f.codigo} chico />{f.nombre}</span>
            <span className="barras-h-pista" aria-hidden="true">
              <span style={{ width: `${(total / max) * 100}%` }} />
            </span>
            <strong className="num">{dinero(total)}</strong>
          </li>
        ))}
      </ul>
    </section>
  )
}

type EstadoMes = 'pagado' | 'atrasado' | 'en-curso'
const textoEstado: Record<EstadoMes, string> = { pagado: 'Pagado', atrasado: 'Vencido sin pagar', 'en-curso': 'Por vencer' }
const plural: Record<EstadoMes, [string, string]> = {
  pagado: ['pagado', 'pagados'],
  atrasado: ['vencido sin pagar', 'vencidos sin pagar'],
  'en-curso': ['por vencer', 'por vencer'],
}

/** Una mes-celda por mes del préstamo: pagado, vencido o por vencer. Tocar una lleva a su detalle. */
export function LineaMeses({ periodos, alElegir }: { periodos: Periodo[]; alElegir?: (idPeriodo: number) => void }) {
  if (periodos.length === 0) return null
  const hoy = hoyISO()
  const meses = periodos.map((m) => {
    const saldo = m.cargos.filter((c) => c.estado !== 'ANULADO').reduce((s, c) => s + c.saldo, 0)
    const estado: EstadoMes = saldo <= 0 ? 'pagado' : m.fechaVencimiento < hoy ? 'atrasado' : 'en-curso'
    return { m, saldo, estado }
  })
  const cuenta = (e: EstadoMes) => meses.filter((x) => x.estado === e).length
  const presentes = (['pagado', 'atrasado', 'en-curso'] as EstadoMes[]).filter((e) => cuenta(e) > 0)
  return (
    <div className="linea-meses">
      <ol aria-label="Meses del préstamo">
        {meses.map(({ m, saldo, estado }) => (
          <li key={m.idPeriodo}>
            <button type="button" className={`mes-celda ${estado}`} onClick={() => alElegir?.(m.idPeriodo)}
              title={`Mes ${m.numero}, vence el ${fecha(m.fechaVencimiento)}: ${textoEstado[estado]}${saldo > 0 ? `, debe ${dinero(saldo)}` : ''}`}
              aria-label={`Mes ${m.numero}, vence el ${fecha(m.fechaVencimiento)}: ${textoEstado[estado]}${saldo > 0 ? `, debe ${dinero(saldo)}` : ''}`}>
              {estado === 'pagado' ? '✓' : estado === 'atrasado' ? '!' : ''}
            </button>
          </li>
        ))}
      </ol>
      <p className="linea-meses-leyenda">
        {presentes.map((e) => (
          <span key={e}><i className={`mes-celda mini ${e}`} aria-hidden="true">{e === 'pagado' ? '✓' : e === 'atrasado' ? '!' : ''}</i>{cuenta(e)} {plural[e][cuenta(e) === 1 ? 0 : 1]}</span>
        ))}
      </p>
    </div>
  )
}
