import { useState } from 'react'
import { Link } from 'react-router'
import { useReporteMensual, useUsuarios } from '../api/consultas'
import { useSesion } from '../auth/Sesion'
import { BotonesDocumento } from '../components/Documento'
import { AvisoError, Cargando } from '../components/Estados'
import { Familiar } from '../components/Familiar'
import { dinero, hoyISO } from '../lib/formato'

const nombreMes = (m: string) => {
  const t = new Intl.DateTimeFormat('es-PE', { month: 'long', year: 'numeric' }).format(new Date(Number(m.slice(0, 4)), Number(m.slice(5, 7)) - 1, 1))
  return t.charAt(0).toUpperCase() + t.slice(1)
}

/** Interés ganado y capital devuelto en el mes, con el detalle por préstamo y los últimos 6 meses. */
function ReporteDelMes({ mes, titular }: { mes: string; titular: string }) {
  const q = useReporteMensual({ mes, idTitular: titular ? Number(titular) : undefined })
  const r = q.data
  const familia = !titular && r?.paraQuien === 'Toda la familia'
  return (
    <section className="bloque formulario" aria-labelledby="t-mensual">
      <div>
        <h2 id="t-mensual" style={{ fontSize: 'var(--t-xl)' }}>Reporte mensual{r ? `: ${nombreMes(r.mes)}` : ''}</h2>
        <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 4 }}>
          Lo que entró en el mes según la fecha de cada pago{r ? `, ${r.paraQuien.toLowerCase() === 'toda la familia' ? 'de toda la familia' : `de ${r.paraQuien}`}` : ''}.
        </p>
      </div>
      {q.isLoading && <Cargando filas={3} />}
      <AvisoError error={q.error} reintentar={() => q.refetch()} />
      {r && (
        <>
          <div className="cifras">
            <div className="cifra">
              <span>{familia ? 'Interés ganado' : 'Ganancia en caja'}</span>
              <strong className="num">{dinero(r.gananciaEnCaja)}</strong>
            </div>
            <div className="cifra">
              <span>Capital devuelto</span>
              <strong className="num">{dinero(r.capitalDevuelto)}</strong>
            </div>
            <div className="cifra">
              <span>Pagos recibidos</span>
              <strong className="num">{r.pagos}</strong>
            </div>
            <div className="cifra">
              <span>Capital prestado</span>
              <strong className="num">{dinero(r.capitalPrestado)}</strong>
            </div>
          </div>
          <dl className="datos">
            <dt>Interés cobrado a clientes</dt>
            <dd className="num">{dinero(r.interesCobrado)}{r.moraCobrada > 0 ? ` (incluye ${dinero(r.moraCobrada)} de mora)` : ''}</dd>
            {familia ? (
              r.interesParaSocios > 0 && (
                <>
                  <dt>De eso, interés generado para los socios</dt>
                  <dd className="num">{dinero(r.interesParaSocios)}</dd>
                </>
              )
            ) : (
              <>
                {r.interesPagadoASocios > 0 && (
                  <><dt>Menos interés que pagó a sus socios en el mes</dt><dd className="num">− {dinero(r.interesPagadoASocios)}</dd></>
                )}
                {r.interesRecibidoComoSocio > 0 && (
                  <><dt>Más interés que cobró como socio en el mes</dt><dd className="num">+ {dinero(r.interesRecibidoComoSocio)}</dd></>
                )}
                <dt>Ganancia en caja</dt>
                <dd className="num"><strong>{dinero(r.gananciaEnCaja)}</strong> (lo que de verdad entró y salió)</dd>
                {(r.interesParaSocios > 0 || r.interesComoSocio > 0) && (
                  <>
                    <dt>Interés generado para socios en el mes</dt>
                    <dd className="num">
                      {dinero(r.interesParaSocios)}
                      {r.interesComoSocio > 0 ? `; generado a su favor como socio ${dinero(r.interesComoSocio)}` : ''}
                    </dd>
                    <dt>Ganancia contando lo generado</dt>
                    <dd className="num">{dinero(r.ganancia)} (incluye lo que se debe entre familiares aunque aún no se pague)</dd>
                  </>
                )}
              </>
            )}
            {r.excedente > 0 && (<><dt>Pagos de más (excedente)</dt><dd className="num">{dinero(r.excedente)}</dd></>)}
            {r.excedenteDevuelto > 0 && (<><dt>Excedente devuelto a clientes</dt><dd className="num">{dinero(r.excedenteDevuelto)}</dd></>)}
            <dt>Préstamos nuevos</dt><dd className="num">{r.prestamosNuevos}</dd>
            {r.refinanciamientos > 0 && (
              <>
                <dt>Refinanciamientos</dt>
                <dd className="num">
                  {r.refinanciamientos}{r.interesCapitalizado > 0 ? `, con ${dinero(r.interesCapitalizado)} de interés pasado al capital (no es dinero recibido)` : ''}
                </dd>
              </>
            )}
          </dl>
          {r.porPrestamo.length > 0 && (
            <div style={{ overflowX: 'auto' }}>
              <table className="tabla">
                <caption className="texto-suave" style={{ textAlign: 'left', fontSize: 'var(--t-s)', paddingBottom: 6 }}>Por préstamo</caption>
                <thead><tr><th>Cliente</th><th>Titular</th><th className="num">Interés</th><th className="num">Capital</th></tr></thead>
                <tbody>
                  {r.porPrestamo.map((f) => (
                    <tr key={f.idPrestamo}>
                      <td><Link to={`/prestamos/${f.idPrestamo}`}>{f.cliente}</Link></td>
                      <td>{f.titularCodigo}</td>
                      <td className="num">{dinero(f.interes)}</td>
                      <td className="num">{dinero(f.capital)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
          <div style={{ overflowX: 'auto' }}>
            <table className="tabla">
              <caption className="texto-suave" style={{ textAlign: 'left', fontSize: 'var(--t-s)', paddingBottom: 6 }}>Últimos 6 meses (cobrado)</caption>
              <thead><tr><th>Mes</th><th className="num">Interés</th><th className="num">Capital devuelto</th></tr></thead>
              <tbody>
                {[...r.ultimosMeses].reverse().map((m) => (
                  <tr key={m.mes} aria-current={m.mes === r.mes ? 'true' : undefined}>
                    <td>{nombreMes(m.mes)}</td>
                    <td className="num">{dinero(m.interes)}</td>
                    <td className="num">{dinero(m.capital)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </>
      )}
    </section>
  )
}

/** Reportes: el resumen del mes en pantalla, la cartera del mes en PDF y todo en Excel. */
export function Reportes() {
  const { esAdmin } = useSesion()
  const familia = useUsuarios()
  const [mes, setMes] = useState(hoyISO().slice(0, 7))
  const [titular, setTitular] = useState('')
  const params = { mes, idTitular: titular || undefined, descargar: true }

  return (
    <div style={{ maxWidth: '44rem' }}>
      <header className="encabezado">
        <div>
          <h1>Reportes</h1>
          <p>Documentos listos para imprimir, guardar o enviar.</p>
        </div>
      </header>

      <section className="bloque formulario" style={{ marginBottom: 'var(--e-4)' }}>
        <label className="campo">
          <span>Mes</span>
          <input className="entrada" type="month" required max={hoyISO().slice(0, 7)} value={mes} onChange={(e) => setMes(e.target.value || hoyISO().slice(0, 7))}
            style={{ maxWidth: '14rem' }} />
        </label>
        {esAdmin && (
          <div className="campo">
            <span id="t-de-quien">De quién</span>
            <div className="fichas" role="group" aria-labelledby="t-de-quien">
              <button type="button" className="ficha" aria-pressed={titular === ''} onClick={() => setTitular('')}>
                <span><strong>Toda la familia</strong></span>
              </button>
              {familia.data?.map((u) => (
                <button key={u.idUsuario} type="button" className="ficha" aria-pressed={titular === String(u.idUsuario)}
                  onClick={() => setTitular(String(u.idUsuario))}>
                  <Familiar codigo={u.codigo} />
                  <span><strong>{u.nombres}</strong></span>
                </button>
              ))}
            </div>
          </div>
        )}
      </section>

      <ReporteDelMes mes={mes} titular={titular} />

      <section className="bloque formulario" style={{ marginTop: 'var(--e-4)' }}>
        <div>
          <h2 style={{ fontSize: 'var(--t-xl)' }}>Reporte de cartera</h2>
          <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 4 }}>
            Resumen, cobros del mes elegido, préstamos activos con su atraso y lo que se deben entre familiares.
            {esAdmin ? ' Puede sacarlo de toda la familia o de una sola persona.' : ' Incluye los préstamos donde usted es titular.'}
          </p>
        </div>
        <div className="acciones">
          <BotonesDocumento ruta="/reportes/cartera.pdf" params={params} etiqueta="Descargar reporte PDF"
            clase="boton boton-principal" titulo={`Reporte de cartera ${mes}`} />
        </div>
      </section>

      <section className="bloque formulario" style={{ marginTop: 'var(--e-4)' }}>
        <div>
          <h2 style={{ fontSize: 'var(--t-xl)' }}>Exportar a Excel</h2>
          <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 4 }}>
            Un libro con tres hojas: préstamos, pagos y cuentas familiares, con filtros listos para sumar o hacer tablas dinámicas.
          </p>
        </div>
        <div className="acciones">
          <BotonesDocumento ruta="/reportes/cartera.xlsx" params={esAdmin ? { idTitular: titular || undefined } : undefined}
            etiqueta="Descargar Excel" compartible={false} />
        </div>
      </section>

      <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 'var(--e-4)' }}>
        La hoja de cada préstamo para el cliente está en el detalle del préstamo.
      </p>
    </div>
  )
}
