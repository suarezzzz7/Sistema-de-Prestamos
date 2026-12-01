// Botones para descargar o compartir los documentos que genera el backend (PDF y Excel).
import { useState } from 'react'
import { pedirArchivo } from '../api/cliente'
import { mensajeDe } from './Estados'
import { useAvisar } from './Notificacion'

type Params = Record<string, string | number | boolean | null | undefined>

/** ¿El navegador puede compartir archivos (WhatsApp, correo...)? Solo en celulares y con HTTPS. */
function puedeCompartir() {
  try {
    const prueba = new File(['x'], 'x.pdf', { type: 'application/pdf' })
    return typeof navigator !== 'undefined' && !!navigator.canShare && navigator.canShare({ files: [prueba] })
  } catch {
    return false
  }
}

function guardar(blob: Blob, nombre: string) {
  const enlace = document.createElement('a')
  const u = URL.createObjectURL(blob)
  enlace.href = u
  enlace.download = nombre
  document.body.appendChild(enlace)
  enlace.click()
  enlace.remove()
  setTimeout(() => URL.revokeObjectURL(u), 30_000)
}

export function BotonesDocumento({
  ruta, params, etiqueta, titulo, clase = 'boton boton-secundario', compartible = true,
}: {
  ruta: string
  params?: Params
  etiqueta: string
  /** Texto que acompaña al archivo al compartirlo. */
  titulo?: string
  clase?: string
  compartible?: boolean
}) {
  const [ocupado, setOcupado] = useState<null | 'bajar' | 'compartir'>(null)
  const avisar = useAvisar()
  const compartir = compartible && puedeCompartir()

  async function accion(modo: 'bajar' | 'compartir') {
    setOcupado(modo)
    try {
      const { blob, nombre } = await pedirArchivo(ruta, params)
      if (modo === 'compartir') {
        const archivo = new File([blob], nombre, { type: blob.type })
        try {
          await navigator.share({ files: [archivo], title: titulo ?? nombre, text: titulo })
        } catch (e) {
          if ((e as Error).name !== 'AbortError') guardar(blob, nombre)
        }
      } else {
        guardar(blob, nombre)
        avisar('Documento descargado')
      }
    } catch (e) {
      avisar(mensajeDe(e))
    } finally {
      setOcupado(null)
    }
  }

  return (
    <>
      <button type="button" className={clase} disabled={!!ocupado} onClick={() => accion('bajar')}>
        {ocupado === 'bajar' ? 'Generando…' : etiqueta}
      </button>
      {compartir && (
        <button type="button" className="boton boton-borde" disabled={!!ocupado} onClick={() => accion('compartir')}>
          {ocupado === 'compartir' ? 'Preparando…' : 'Compartir'}
        </button>
      )}
    </>
  )
}
