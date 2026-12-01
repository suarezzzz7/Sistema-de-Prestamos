import { useState } from 'react'
import { Link, useParams } from 'react-router'
import { useActivoCliente, useCliente, usePrestamos } from '../api/consultas'
import { useSesion } from '../auth/Sesion'
import { AvisoError, Cargando } from '../components/Estados'
import { FilaPrestamo } from '../components/Filas'
import { HojaCliente } from '../components/HojaCliente'
import { IconoAtras, IconoMasSimple, IconoTelefono } from '../components/Iconos'
import { useAvisar } from '../components/Notificacion'
import { dinero, fecha } from '../lib/formato'

export function ClienteDetalle() {
  const id = Number(useParams().id)
  const q = useCliente(id)
  const prestamos = usePrestamos({ idCliente: id })
  const activo = useActivoCliente()
  const { usuario, esAdmin } = useSesion()
  const avisar = useAvisar()
  const [editar, setEditar] = useState(false)

  if (q.isLoading) return <Cargando filas={4} />
  if (!q.data)
    return (
      <>
        <Link to="/clientes" className="volver"><IconoAtras />Clientes</Link>
        <AvisoError error={q.error ?? new Error('Cliente no encontrado.')} />
      </>
    )

  const c = q.data
  const puedeDesactivar = esAdmin || c.idUsuarioRegistro === usuario?.idUsuario

  return (
    <div style={{ maxWidth: '48rem' }}>
      <Link to="/clientes" className="volver"><IconoAtras />Clientes</Link>
      <header className="encabezado">
        <div>
          <h1>{c.nombres} {c.apellidos ?? ''}</h1>
          <p>{c.apodo ? `Le dicen «${c.apodo}». ` : ''}{c.activo ? '' : 'Desactivado.'}</p>
        </div>
      </header>

      <div className="acciones" style={{ marginBottom: 'var(--e-5)' }}>
        {c.activo && (
          <Link to={`/prestamos/nuevo?cliente=${c.idCliente}`} className="boton boton-principal"><IconoMasSimple />Prestarle</Link>
        )}
        {c.telefono && (
          <a href={`tel:${c.telefono}`} className="boton boton-secundario"><IconoTelefono />Llamar</a>
        )}
        <button type="button" className="boton boton-borde" onClick={() => setEditar(true)}>Editar</button>
      </div>

      <section className="bloque">
        <dl className="datos">
          <dt>Debe en total</dt><dd className="num"><strong>{dinero(c.capitalPendienteTotal)}</strong></dd>
          <dt>Préstamos activos</dt><dd>{c.prestamosActivos}</dd>
          <dt>DNI</dt><dd>{c.dni || '—'}</dd>
          <dt>Teléfono</dt><dd>{c.telefono || '—'}</dd>
          <dt>Dirección</dt><dd>{c.direccion || '—'}</dd>
          <dt>Lo recomendó</dt><dd>{c.referente || '—'}</dd>
          <dt>Registrado por</dt><dd>{c.registradoPor}, {fecha(c.fechaRegistro.slice(0, 10), true)}</dd>
          {c.observaciones && (<><dt>Notas</dt><dd>{c.observaciones}</dd></>)}
        </dl>
      </section>

      <section className="seccion" style={{ marginTop: 'var(--e-5)' }} aria-labelledby="t-prest">
        <h2 id="t-prest">Préstamos que usted puede ver</h2>
        {prestamos.isLoading && <Cargando filas={2} />}
        {prestamos.data?.length === 0 && <p className="bloque texto-suave">Ninguno.</p>}
        {!!prestamos.data?.length && (
          <ul className="lista">{prestamos.data.map((p) => <FilaPrestamo key={p.idPrestamo} p={p} />)}</ul>
        )}
      </section>

      {puedeDesactivar && (
        <section className="seccion" style={{ marginTop: 'var(--e-6)' }}>
          <AvisoError error={activo.error} />
          <button type="button" className={`boton ${c.activo ? 'boton-peligro' : 'boton-secundario'}`} disabled={activo.isPending}
            onClick={async () => {
              await activo.mutateAsync({ id: c.idCliente, activo: !c.activo })
              avisar(c.activo ? 'Cliente desactivado' : 'Cliente activado')
            }}>
            {c.activo ? 'Desactivar cliente' : 'Activar cliente'}
          </button>
          {c.activo && (
            <p className="texto-suave" style={{ fontSize: 'var(--t-s)', marginTop: 8 }}>
              Ya no aparecerá al registrar préstamos. Su historial se conserva.
            </p>
          )}
        </section>
      )}

      <HojaCliente abierta={editar} alCerrar={() => setEditar(false)} cliente={c} />
    </div>
  )
}
