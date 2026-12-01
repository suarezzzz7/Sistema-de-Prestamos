import { useState, type FormEvent } from 'react'
import { useClientes, useGuardarCliente } from '../api/consultas'
import type { Cliente, ClienteRequest } from '../api/types'
import { AvisoError, errorDeCampo } from './Estados'
import { Hoja } from './Hoja'
import { useAvisar } from './Notificacion'

interface Props {
  abierta: boolean
  alCerrar: () => void
  cliente?: Cliente
  alGuardar?: (c: Cliente) => void
}

const vacio = (s: string) => (s.trim() === '' ? undefined : s.trim())

export function HojaCliente({ abierta, alCerrar, cliente, alGuardar }: Props) {
  return (
    <Hoja abierta={abierta} alCerrar={alCerrar} titulo={cliente ? 'Editar cliente' : 'Nuevo cliente'}
      bajada={cliente ? undefined : 'Los clientes los ve toda la familia.'}>
      <FormCliente key={cliente?.idCliente ?? 'nuevo'} cliente={cliente} alListo={(c) => { alGuardar?.(c); alCerrar() }} />
    </Hoja>
  )
}

function FormCliente({ cliente, alListo }: { cliente?: Cliente; alListo: (c: Cliente) => void }) {
  const [f, setF] = useState({
    nombres: cliente?.nombres ?? '',
    apellidos: cliente?.apellidos ?? '',
    apodo: cliente?.apodo ?? '',
    dni: cliente?.dni ?? '',
    telefono: cliente?.telefono ?? '',
    direccion: cliente?.direccion ?? '',
    observaciones: cliente?.observaciones ?? '',
    idClienteReferente: cliente?.idClienteReferente ?? null as number | null,
  })
  const guardar = useGuardarCliente()
  const avisar = useAvisar()
  const otros = useClientes('')
  const poner = (k: keyof typeof f) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value })
  const err = (c: string) => errorDeCampo(guardar.error, c)

  async function enviar(e: FormEvent) {
    e.preventDefault()
    const datos: ClienteRequest = {
      nombres: f.nombres.trim(),
      apellidos: vacio(f.apellidos),
      apodo: vacio(f.apodo),
      dni: vacio(f.dni),
      telefono: vacio(f.telefono),
      direccion: vacio(f.direccion),
      observaciones: vacio(f.observaciones),
      idClienteReferente: f.idClienteReferente,
    }
    const c = await guardar.mutateAsync({ id: cliente?.idCliente, datos })
    avisar(cliente ? 'Cliente actualizado' : 'Cliente registrado')
    alListo(c)
  }

  return (
    <form className="formulario" onSubmit={enviar}>
      <div className="dos-columnas">
        <label className="campo">
          <span>Nombres</span>
          <input className="entrada" required maxLength={100} autoComplete="off" value={f.nombres} onChange={poner('nombres')}
            aria-invalid={!!err('nombres')} />
        </label>
        <label className="campo">
          <span>Apellidos</span>
          <input className="entrada" maxLength={100} autoComplete="off" value={f.apellidos} onChange={poner('apellidos')} />
        </label>
      </div>
      <div className="dos-columnas">
        <label className="campo">
          <span>Apodo</span>
          <input className="entrada" maxLength={100} value={f.apodo} onChange={poner('apodo')} placeholder="Como lo conocen" />
        </label>
        <label className="campo">
          <span>DNI</span>
          <input className="entrada num" inputMode="numeric" pattern="[0-9]{8}" maxLength={8} value={f.dni} onChange={poner('dni')}
            aria-invalid={!!err('dni')} />
          <small className={err('dni') ? 'error-campo' : undefined}>{err('dni') ?? 'Opcional, 8 dígitos.'}</small>
        </label>
      </div>
      <label className="campo">
        <span>Teléfono</span>
        <input className="entrada" type="tel" inputMode="tel" maxLength={20} value={f.telefono} onChange={poner('telefono')} />
      </label>
      <label className="campo">
        <span>Dirección</span>
        <input className="entrada" maxLength={255} value={f.direccion} onChange={poner('direccion')} />
      </label>
      <div className="campo">
        <span>Lo recomendó</span>
        <ElegirReferente
          opciones={(otros.data ?? []).filter((o) => o.idCliente !== cliente?.idCliente)}
          valor={f.idClienteReferente}
          alCambiar={(id) => setF({ ...f, idClienteReferente: id })} />
        <small>Opcional. Otro cliente que lo presentó.</small>
      </div>
      <label className="campo">
        <span>Notas</span>
        <textarea className="entrada" value={f.observaciones} onChange={poner('observaciones')} />
      </label>
      <AvisoError error={guardar.error} />
      <button className="boton boton-principal boton-ancho" disabled={guardar.isPending || !f.nombres.trim()}>
        {guardar.isPending ? 'Guardando…' : cliente ? 'Guardar cambios' : 'Registrar cliente'}
      </button>
    </form>
  )
}

/** Buscador con sugerencias, en lugar de una lista desplegable larga. */
function ElegirReferente({ opciones, valor, alCambiar }: {
  opciones: Cliente[]
  valor: number | null
  alCambiar: (id: number | null) => void
}) {
  const [texto, setTexto] = useState('')
  const elegido = opciones.find((o) => o.idCliente === valor)
  const nombre = (c: Cliente) => `${c.nombres} ${c.apellidos ?? ''}`.trim()

  if (elegido) {
    return (
      <div className="elegido">
        <span><strong>{nombre(elegido)}</strong>{elegido.apodo ? ` «${elegido.apodo}»` : ''}</span>
        <button type="button" className="boton boton-chico boton-borde" onClick={() => alCambiar(null)}>Quitar</button>
      </div>
    )
  }
  const t = texto.trim().toLowerCase()
  const coincidencias = t
    ? opciones.filter((o) => `${nombre(o)} ${o.apodo ?? ''}`.toLowerCase().includes(t)).slice(0, 5)
    : []
  return (
    <div className="sugerencias">
      <input className="entrada" type="search" placeholder="Escriba un nombre o apodo" value={texto}
        onChange={(e) => setTexto(e.target.value)} aria-label="Buscar quién lo recomendó" />
      {t && (
        <ul role="listbox">
          {coincidencias.map((o) => (
            <li key={o.idCliente}>
              <button type="button" role="option" aria-selected={false} onClick={() => { alCambiar(o.idCliente); setTexto('') }}>
                <strong>{nombre(o)}</strong>{o.apodo ? <span> «{o.apodo}»</span> : null}
              </button>
            </li>
          ))}
          {coincidencias.length === 0 && <li className="sin-resultado">Nadie con ese nombre.</li>}
        </ul>
      )}
    </div>
  )
}
