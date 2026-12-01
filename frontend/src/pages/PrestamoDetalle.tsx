import { LineaMeses } from '../components/Graficos'
import { useState } from 'react'
import { Link, useNavigate, useParams, useSearchParams } from 'react-router'
import { useParametros, usePrestamo } from '../api/consultas'
import { useSesion } from '../auth/Sesion'
import { BotonesDocumento } from '../components/Documento'
import { AvisoError, Cargando } from '../components/Estados'
import { Familiar, useNombreFamiliar } from '../components/Familiar'
import { EtiquetaEstado } from '../components/Filas'
import { IconoAtras } from '../components/Iconos'
import { cuandoCobrar, diasHasta, dinero, fecha, fechaHora, nombreCargo, nombreEstado, nombreOrigen, tasa } from '../lib/formato'
import {
  HojaAnularPago, HojaAnularPrestamo, HojaCambiarFecha, HojaCobro, HojaDevolverExcedente, HojaEditar, HojaIncobrable, HojaObservaciones,
  HojaRefinanciar,
} from './HojasPrestamo'

type HojaAbierta = null | 'cobro' | 'editar' | 'fecha' | 'refinanciar' | 'incobrable' | 'anular' | 'anularPago' | 'notas' | 'excedente'

export function PrestamoDetalle() {
  const id = Number(useParams().id)
  const q = usePrestamo(id)
  const parametros = useParametros()
  const { usuario } = useSesion()
  const nombre = useNombreFamiliar()
  const nav = useNavigate()
  const [hoja, setHoja] = useState<HojaAbierta>(null)
  const [params] = useSearchParams()
  const recienCreado = params.get('nuevo') === '1'
  const cerrar = () => setHoja(null)

  if (q.isLoading) return <Cargando filas={5} />
  if (q.error || !q.data)
    return (
      <>
        <Link to="/prestamos" className="volver"><IconoAtras />Préstamos</Link>
        <AvisoError error={q.error ?? new Error('Préstamo no encontrado.')} reintentar={() => q.refetch()} />
      </>
    )

  const { resumen: p, socios, periodos, pagos, obligaciones, historial, refinanciadoA, vieneDe, cambios, excedente, interesSociosCapitalizado } = q.data
  const activo = p.estado === 'ACTIVO'
  const operar = p.puedoOperar && activo
  const pagosVigentes = pagos.filter((x) => x.estado !== 'ANULADO')
  const ultimoPago = pagosVigentes.length ? pagosVigentes.reduce((a, b) => (b.idPago > a.idPago ? b : a)) : null
  const avance = p.capitalTotal > 0 ? Math.min(100, (p.capitalPagado / p.capitalTotal) * 100) : 0
  const obligPendientes = obligaciones.filter((o) => o.estado === 'PENDIENTE')
  const atrasado = activo && p.diasAtraso > 0
  // La mora corre por día: capital pendiente × tasa ÷ 30 × TASA_MORA_FACTOR (como máximo hasta la siguiente fecha de cobro).
  const factorMora = Number(parametros.data?.find((x) => x.clave === 'TASA_MORA_FACTOR')?.valor ?? 1)
  const moraPorDia = Math.round(p.capitalPendiente * p.tasaCliente / 30 * (Number.isFinite(factorMora) ? factorMora : 1) * 100) / 100
  const hayExcedente = !!excedente && excedente.disponible > 0

  return (
    <>
      <Link to="/prestamos" className="volver"><IconoAtras />Préstamos</Link>

      <section className="cabeza-prestamo" aria-labelledby="titulo-prestamo">
        <div style={{ display: 'flex', justifyContent: 'space-between', gap: 12, alignItems: 'flex-start' }}>
          <div style={{ minWidth: 0 }}>
            <h1 id="titulo-prestamo" style={{ fontSize: 'var(--t-2xl)' }}>
              <Link to={`/clientes/${p.idCliente}`} style={{ textDecoration: 'none' }}>{p.cliente}</Link>
            </h1>
            <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 4 }}>
              {p.capitalSocios > 0 ? 'Préstamo familiar' : 'Préstamo personal'} de {dinero(p.capitalTotal)} al {tasa(p.tasaCliente)} mensual, desde el {fecha(p.fechaDesembolso, true)}
            </p>
          </div>
          <EtiquetaEstado p={p} />
        </div>

        {atrasado && (
          <div className="alerta-mora" role="alert">
            <strong>
              {p.diasAtraso === 1 ? '1 día de atraso' : `${p.diasAtraso} días de atraso`}
              {p.fechaProximoCobro ? `: el cobro venció el ${fecha(p.fechaProximoCobro, true)}` : ''}
            </strong>
            <span className="num">
              Mora acumulada a hoy {dinero(p.moraProyectada)}. Para ponerse al día debe {dinero(p.totalParaPonerseAlDia)}.
            </span>
            {moraPorDia > 0 && (
              <span className="num">Cada día más de atraso suma {dinero(moraPorDia)} de mora, hasta la siguiente fecha de cobro.</span>
            )}
          </div>
        )}

        {refinanciadoA && (
          <p className="aviso">
            Refinanciado el {fecha(refinanciadoA.fecha, true)}: el saldo pasó al{' '}
            <Link to={`/prestamos/${refinanciadoA.idPrestamoNuevo}`}>préstamo #{refinanciadoA.idPrestamoNuevo}</Link>
            {` (${refinanciadoA.motivo}).`}
          </p>
        )}
        {vieneDe && (
          <p className="aviso num">
            Viene del refinanciamiento del{' '}
            <Link to={`/prestamos/${vieneDe.idPrestamoOriginal}`}>préstamo #{vieneDe.idPrestamoOriginal}</Link>
            {` el ${fecha(vieneDe.fecha, true)}: capital ${dinero(vieneDe.capitalAnterior)}`}
            {vieneDe.interesCapitalizado > 0 ? ` + interés pendiente ${dinero(vieneDe.interesCapitalizado)}` : ''}
            {vieneDe.montoAdicional > 0 ? ` + dinero nuevo ${dinero(vieneDe.montoAdicional)}` : ''}
            {vieneDe.tasaNueva !== vieneDe.tasaAnterior ? `, tasa de ${tasa(vieneDe.tasaAnterior)} a ${tasa(vieneDe.tasaNueva)}` : ''}.
          </p>
        )}
        {interesSociosCapitalizado?.length > 0 && (refinanciadoA || vieneDe) && (
          <div className="aviso num">
            {interesSociosCapitalizado.map((s) => (
              <p key={s.socioCodigo}>
                {nombre(s.socioCodigo)}: {dinero(s.monto)} de interés pendiente pasó a su capital
                {vieneDe ? ' en este préstamo' : ` en el préstamo #${refinanciadoA?.idPrestamoNuevo}`} (no se le pagó en efectivo).
              </p>
            ))}
          </div>
        )}

        {hayExcedente && (
          <div className="aviso aviso-excedente" role="status">
            <p className="num">
              <strong>El cliente pagó {dinero(excedente.disponible)} de más.</strong>{' '}
              {excedente.devuelto > 0 ? `Ya se le devolvieron ${dinero(excedente.devuelto)}. ` : ''}
              Devuélvaselo y regístrelo aquí para que las cuentas cuadren.
            </p>
            {p.puedoOperar && (
              <div className="acciones" style={{ marginTop: 'var(--e-3)' }}>
                <button type="button" className="boton boton-principal boton-chico" onClick={() => setHoja('excedente')}>Devolver excedente</button>
              </div>
            )}
          </div>
        )}

        {activo ? (
          <div className="cifra cifra-grande">
            <span>{p.diasAtraso > 0 ? 'Debe ahora para ponerse al día' : 'Para ponerse al día'}</span>
            <strong className="num">{dinero(p.totalParaPonerseAlDia)}</strong>
            <span className={p.diasAtraso > 0 ? 'texto-atraso' : undefined}>
              {cuandoCobrar(p.fechaProximoCobro, p.diasAtraso)}
            </span>
          </div>
        ) : (
          <div className="cifra cifra-grande">
            <span>{nombreEstado[p.estado]}</span>
            <strong className="num">{dinero(p.estado === 'INCOBRABLE' ? p.capitalPendiente : p.capitalPagado)}</strong>
            <span>{p.estado === 'INCOBRABLE' ? 'de capital perdido' : 'de capital devuelto'}</span>
          </div>
        )}

        <div className="cifras">
          <div className="cifra"><span>Capital pendiente</span><strong className="num">{dinero(p.capitalPendiente)}</strong></div>
          <div className="cifra"><span>Interés pendiente</span><strong className="num">{dinero(p.interesPendiente)}</strong></div>
          <div className="cifra">
            <span>Mora a hoy</span>
            <strong className={`num${p.moraProyectada > 0 ? ' texto-atraso' : ''}`}>{dinero(p.moraProyectada)}</strong>
          </div>
          <div className="cifra"><span>Para cancelar todo</span><strong className="num">{dinero(p.totalParaCancelar)}</strong></div>
        </div>

        <div>
          <div className="barra-progreso" role="progressbar" aria-valuenow={Math.round(avance)} aria-valuemin={0} aria-valuemax={100}
            aria-label="Capital devuelto">
            <div style={{ width: `${avance}%` }} />
          </div>
          <p className="texto-suave num" style={{ fontSize: 'var(--t-xs)', marginTop: 6 }}>
            Devuelto {dinero(p.capitalPagado)} de {dinero(p.capitalTotal)}
          </p>
        </div>

        <LineaMeses periodos={periodos} alElegir={(idP) => {
          const el = document.getElementById(`mes-${idP}`) as HTMLDetailsElement | null
          if (!el) return
          el.open = true
          el.scrollIntoView({ behavior: 'smooth', block: 'center' })
          el.querySelector('summary')?.focus({ preventScroll: true })
        }} />

        {operar && (
          <div className="acciones">
            <button type="button" className="boton boton-principal" onClick={() => setHoja('cobro')}>Registrar pago</button>
            <button type="button" className="boton boton-secundario" onClick={() => setHoja('editar')}>Editar préstamo</button>
          </div>
        )}
        {!p.puedoOperar && (
          <p className="aviso" style={{ background: 'rgba(6,20,27,.5)' }}>
            Usted es socio en este préstamo: puede verlo, pero los pagos los registra {p.titularNombre}.
          </p>
        )}
      </section>

      <section className={`bloque documento${recienCreado ? ' documento-nuevo' : ''}`} aria-labelledby="t-documento">
        <div>
          <h2 id="t-documento" style={{ fontSize: 'var(--t-l)' }}>
            {recienCreado ? 'Préstamo registrado: entregue su hoja al cliente' : 'Hoja del préstamo para el cliente'}
          </h2>
          <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 4 }}>
            PDF con las condiciones, la situación a hoy, el cronograma de pagos, los pagos recibidos y espacio para firmas.
          </p>
        </div>
        <div className="acciones">
          <BotonesDocumento ruta={`/prestamos/${p.idPrestamo}/documento.pdf`} params={{ descargar: true }}
            etiqueta="Descargar PDF" clase={recienCreado ? 'boton boton-principal' : 'boton boton-secundario'}
            titulo={`Hoja de su préstamo de ${dinero(p.capitalTotal)}`} />
        </div>
      </section>

      <div className="detalle-columnas">
        <div>
          <section className="seccion" aria-labelledby="t-pagos">
            <h2 id="t-pagos">Pagos</h2>
            {pagos.length === 0 ? (
              <p className="bloque texto-suave">Todavía no hay pagos registrados.</p>
            ) : (
              <ul className="lista">
                {[...pagos].reverse().map((pg) => (
                  <li key={pg.idPago} className="fila fila-sin-icono">
                    <div className={`fila-texto${pg.estado === 'ANULADO' ? ' anulado' : ''}`}>
                      <div className="fila-titulo">{fecha(pg.fechaPago, true)}</div>
                      <div className="fila-detalle num">
                        {dinero(pg.aplicadoInteres)} a interés, {dinero(pg.aplicadoCapital)} a capital
                        {pg.excedente > 0 ? `, sobró ${dinero(pg.excedente)}` : ''}
                      </div>
                      {pg.estado === 'ANULADO' && pg.motivoAnulacion && (
                        <div className="fila-detalle">Anulado: {pg.motivoAnulacion}</div>
                      )}
                      {refinanciadoA?.idPagoCierre === pg.idPago && (
                        <div className="fila-detalle">Cierre por refinanciamiento: no es dinero recibido, el saldo pasó al préstamo #{refinanciadoA.idPrestamoNuevo}</div>
                      )}
                    </div>
                    <div className="fila-monto num">
                      <span className={pg.estado === 'ANULADO' ? 'anulado' : undefined}>{dinero(pg.montoRecibido)}</span>
                      {operar && ultimoPago?.idPago === pg.idPago && refinanciadoA?.idPagoCierre !== pg.idPago && (
                        <small>
                          <button type="button" className="boton boton-chico boton-borde" style={{ marginTop: 6 }}
                            onClick={() => setHoja('anularPago')}>Anular</button>
                        </small>
                      )}
                      {pg.estado !== 'ANULADO' && <small>por {pg.registradoPor}</small>}
                      {pg.estado !== 'ANULADO' && refinanciadoA?.idPagoCierre !== pg.idPago && (
                        <small className="acciones" style={{ marginTop: 6, justifyContent: 'flex-end' }}>
                          <BotonesDocumento ruta={`/pagos/${pg.idPago}/comprobante.pdf`} params={{ descargar: true }}
                            etiqueta="Comprobante" clase="boton boton-chico boton-secundario"
                            titulo={`Comprobante de su pago de ${dinero(pg.montoRecibido)}`} />
                        </small>
                      )}
                    </div>
                  </li>
                ))}
              </ul>
            )}
          </section>

          {excedente && excedente.devoluciones.length > 0 && (
            <section className="seccion" aria-labelledby="t-devoluciones">
              <h2 id="t-devoluciones">Excedente devuelto</h2>
              <ul className="lista">
                {[...excedente.devoluciones].reverse().map((d) => (
                  <li key={d.idDevolucion} className="fila fila-sin-icono">
                    <div className="fila-texto">
                      <div className="fila-titulo">{fecha(d.fecha, true)}</div>
                      <div className="fila-detalle">{d.motivo}</div>
                    </div>
                    <div className="fila-monto num">{dinero(d.monto)}<small>por {d.usuario}</small></div>
                  </li>
                ))}
              </ul>
            </section>
          )}

          <section className="seccion" aria-labelledby="t-meses">
            <h2 id="t-meses">Meses</h2>
            {periodos.length === 0 ? (
              <p className="bloque texto-suave">El primer mes empieza el {fecha(p.fechaDesembolso, true)}.</p>
            ) : (
              <div className="lista">
                {[...periodos].reverse().map((m, i) => {
                  const vigentes = m.cargos.filter((c) => c.estado !== 'ANULADO')
                  const total = vigentes.reduce((s, c) => s + c.monto, 0)
                  const saldo = vigentes.reduce((s, c) => s + c.saldo, 0)
                  // Mes que todavía no vence: no es deuda atrasada. Se muestra lo que va por los días transcurridos.
                  const faltan = diasHasta(m.fechaVencimiento)
                  const van = -diasHasta(m.fechaInicio)
                  const mensual = vigentes.find((c) => c.tipo === 'MENSUAL')
                  const enCurso = faltan > 0 && van >= 0 && !!mensual && saldo > 0
                  const vanMonto = mensual ? Math.min(mensual.monto, Math.round(mensual.capitalBase * mensual.tasaMensual / 30 * van * 100) / 100) : 0
                  return (
                    <details key={m.idPeriodo} id={`mes-${m.idPeriodo}`} className="mes" open={i === 0} style={i ? { borderTop: '1px solid var(--borde)' } : undefined}>
                      <summary>
                        <span>
                          <strong>Mes {m.numero}</strong>
                          <span className="texto-suave" style={{ fontSize: 'var(--t-s)' }}> vence el {fecha(m.fechaVencimiento)}</span>
                        </span>
                        <span className="num">
                          {saldo > 0 && faltan > 0
                            ? <span className="etiqueta">Por cobrar {dinero(saldo)}</span>
                            : saldo > 0
                            ? <span className="etiqueta etiqueta-atraso">{faltan === 0 ? 'Cobrar hoy' : 'Debe'} {dinero(saldo)}</span>
                            : <span className="etiqueta etiqueta-al-dia">Pagado {dinero(total)}</span>}
                        </span>
                      </summary>
                      <ul>
                        {m.cargos.map((c) => (
                          <li key={c.idCargo} className={c.estado === 'ANULADO' ? 'anulado' : undefined}>
                            <span>
                              {nombreCargo[c.tipo] ?? c.tipo}
                              <span className="texto-suave">
                                {c.tipo === 'MENSUAL'
                                  ? ` sobre ${dinero(c.capitalBase)}`
                                  : c.dias ? `, ${c.dias} días` : ''}
                              </span>
                            </span>
                            <span className="num">{dinero(c.monto)}</span>
                          </li>
                        ))}
                        {enCurso && (
                          <li>
                            <span className="texto-suave">
                              Van {van === 1 ? '1 día' : `${van} días`} de este mes; faltan {faltan === 1 ? '1 día' : `${faltan} días`} para que venza
                            </span>
                            <span className="num">{dinero(vanMonto)}</span>
                          </li>
                        )}
                      </ul>
                    </details>
                  )
                })}
              </div>
            )}
          </section>
        </div>

        <div>
          <section className="seccion" aria-labelledby="t-quien">
            <h2 id="t-quien">Quién puso el dinero</h2>
            <ul className="lista">
              <li className="fila">
                <Familiar codigo={p.titularCodigo} />
                <div className="fila-texto">
                  <div className="fila-titulo">{p.titularNombre}{p.idTitular === usuario?.idUsuario ? ' (usted)' : ''}</div>
                  <div className="fila-detalle">Titular, se queda con la diferencia de interés</div>
                </div>
                <div className="fila-monto num">{dinero(p.capitalPropioTitular)}</div>
              </li>
              {socios.map((s) => (
                <li key={s.idFondeo} className="fila">
                  <Familiar codigo={s.socioCodigo} />
                  <div className="fila-texto">
                    <div className="fila-titulo">{s.socioNombre}{s.idSocio === usuario?.idUsuario ? ' (usted)' : ''}</div>
                    <div className="fila-detalle num">
                      Socio al {tasa(s.tasaSocio)}, ha ganado {dinero(s.interesGanado)}
                    </div>
                    {s.pendienteDeCobrarAlTitular > 0 && (
                      <div className="fila-detalle num">Le falta cobrar {dinero(s.pendienteDeCobrarAlTitular)} al titular</div>
                    )}
                  </div>
                  <div className="fila-monto num">
                    {dinero(s.capitalAportado)}
                    {s.capitalEnPrestamo !== s.capitalAportado && <small>quedan {dinero(s.capitalEnPrestamo)}</small>}
                  </div>
                </li>
              ))}
            </ul>
          </section>

          {obligaciones.length > 0 && (
            <section className="seccion" aria-labelledby="t-oblig">
              <div className="seccion-cabeza">
                <h2 id="t-oblig">Lo que el titular debe a sus socios</h2>
              </div>
              <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginBottom: 'var(--e-3)' }}>
                {obligPendientes.length
                  ? `${obligPendientes.length} pendientes por ${dinero(obligPendientes.reduce((s, o) => s + o.monto, 0))}. Se marcan como pagadas en `
                  : 'Todo pagado. El detalle está en '}
                <Link to="/cuentas">Cuentas familiares</Link>.
              </p>
              <ul className="lista">
                {[...obligaciones].reverse().slice(0, 8).map((o) => (
                  <li key={o.idObligacion} className="fila fila-sin-icono">
                    <div className={`fila-texto${o.estado === 'ANULADA' ? ' anulado' : ''}`}>
                      <div className="fila-titulo">
                        {nombre(o.deudorCodigo)} le debe a {nombre(o.acreedorCodigo)}
                      </div>
                      <div className="fila-detalle">
                        {nombreOrigen[o.origen] ?? o.origen}{o.numeroPeriodo ? ` ${o.numeroPeriodo}` : ''}, {fecha(o.fechaGeneracion)}
                      </div>
                    </div>
                    <div className="fila-monto num">
                      {dinero(o.monto)}
                      <small>
                        {o.estado === 'PENDIENTE' ? 'Pendiente'
                          : o.estado === 'LIQUIDADA' && o.capitalizadoEnPrestamo ? `Pasó a su capital en el #${o.capitalizadoEnPrestamo}`
                          : o.estado === 'LIQUIDADA' && refinanciadoA && o.origen === 'DEVOLUCION_CAPITAL' && o.fechaGeneracion === refinanciadoA.fecha
                            ? `Sigue prestado en el #${refinanciadoA.idPrestamoNuevo}`
                          : o.estado === 'LIQUIDADA' ? `Pagado ${fecha(o.fechaLiquidacion)}` : 'Anulada'}
                      </small>
                    </div>
                  </li>
                ))}
              </ul>
            </section>
          )}

          <section className="seccion bloque" aria-labelledby="t-datos">
            <h2 id="t-datos">Datos</h2>
            <dl className="datos">
              <dt>Desembolso</dt><dd>{fecha(p.fechaDesembolso, true)}</dd>
              <dt>Primer cobro</dt><dd>{fecha(p.fechaPrimerCobro, true)}</dd>
              <dt>Día de cobro</dt><dd>Cada {p.diaCobro}</dd>
              <dt>Tasa del cliente</dt><dd>{tasa(p.tasaCliente)} mensual</dd>
              <dt>Interés cobrado</dt><dd className="num">{dinero(p.interesPagado)} de {dinero(p.interesGenerado)}</dd>
              <dt>Notas</dt><dd>{p.observaciones || '—'}</dd>
            </dl>
          </section>

          {historial.length > 0 && (
            <section className="seccion" aria-labelledby="t-hist">
              <h2 id="t-hist">Historial</h2>
              <ul className="lista">
                {historial.map((h) => (
                  <li key={h.idHistorial} className="fila fila-sin-icono">
                    <div className="fila-texto">
                      <div className="fila-titulo">{nombreEstado[h.estadoNuevo] ?? h.estadoNuevo}</div>
                      <div className="fila-detalle">{h.motivo || 'Sin motivo'}</div>
                    </div>
                    <div className="fila-monto" style={{ fontSize: 'var(--t-s)' }}>
                      {fechaHora(h.fechaCambio)}<small>{h.usuario}</small>
                    </div>
                  </li>
                ))}
              </ul>
            </section>
          )}

          {cambios.length > 0 && (
            <section className="seccion" aria-labelledby="t-cambios">
              <h2 id="t-cambios">Historial de cambios</h2>
              <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginBottom: 'var(--e-3)' }}>
                Quién registró, anuló o cambió algo en este préstamo. Solo lo ve el administrador.
              </p>
              <ul className="lista">
                {cambios.slice(0, 30).map((c) => (
                  <li key={c.idLog} className="fila fila-sin-icono">
                    <div className="fila-texto">
                      <div className="fila-titulo" style={{ fontSize: 'var(--t-s)' }}>{c.descripcion}</div>
                    </div>
                    <div className="fila-monto" style={{ fontSize: 'var(--t-s)' }}>
                      {fechaHora(c.fechaHora)}<small>{c.usuarioCodigo ?? 'Sistema'}</small>
                    </div>
                  </li>
                ))}
              </ul>
            </section>
          )}

          {operar && (
            <section className="seccion" aria-labelledby="t-otras">
              <h2 id="t-otras">Otras acciones</h2>
              <div className="acciones">
                <button type="button" className="boton boton-peligro" onClick={() => setHoja('incobrable')}>Declarar incobrable</button>
                {pagosVigentes.length === 0 && !vieneDe && (
                  <button type="button" className="boton boton-peligro" onClick={() => setHoja('anular')}>Anular préstamo</button>
                )}
              </div>
            </section>
          )}
        </div>
      </div>

      {p.puedoOperar && hayExcedente && hoja === 'excedente' && (
        <HojaDevolverExcedente p={p} excedente={excedente} abierta alCerrar={cerrar} />
      )}
      {operar && (
        <>
          <HojaCobro p={p} abierta={hoja === 'cobro'} alCerrar={cerrar} />
          <HojaEditar p={p} tienePagos={pagosVigentes.length > 0} abierta={hoja === 'editar'}
            alCerrar={() => setHoja((h) => (h === 'editar' ? null : h))}
            alElegir={(o) => (o === 'corregir' ? nav(`/prestamos/${p.idPrestamo}/corregir`) : setHoja(o))} />
          <HojaCambiarFecha p={p} abierta={hoja === 'fecha'} alCerrar={cerrar} />
          {hoja === 'refinanciar' && <HojaRefinanciar p={p} abierta alCerrar={cerrar} />}
          <HojaIncobrable p={p} abierta={hoja === 'incobrable'} alCerrar={cerrar} />
          <HojaAnularPrestamo p={p} abierta={hoja === 'anular'} alCerrar={cerrar} />
          <HojaAnularPago pago={ultimoPago} abierta={hoja === 'anularPago'} alCerrar={cerrar} />
          {hoja === 'notas' && <HojaObservaciones p={p} abierta alCerrar={cerrar} />}
        </>
      )}
    </>
  )
}
