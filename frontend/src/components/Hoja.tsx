// Panel modal: sube desde abajo en el celular y es un diálogo centrado en la computadora.
// Usa <dialog> nativo para tener foco atrapado, Escape y fondo inerte sin librerías.
import { useEffect, useRef, type ReactNode } from 'react'
import { IconoCerrar } from './Iconos'

interface Props {
  abierta: boolean
  alCerrar: () => void
  titulo: string
  bajada?: ReactNode
  children: ReactNode
}

export function Hoja({ abierta, alCerrar, titulo, bajada, children }: Props) {
  const ref = useRef<HTMLDialogElement>(null)

  useEffect(() => {
    const d = ref.current
    if (!d) return
    if (abierta && !d.open) d.showModal()
    if (!abierta && d.open) d.close()
  }, [abierta])

  return (
    <dialog
      ref={ref}
      className="hoja"
      onClose={alCerrar}
      onClick={(e) => {
        if (e.target === ref.current) alCerrar()
      }}
      aria-labelledby="hoja-titulo"
    >
      {abierta && (
        <div className="hoja-cuerpo">
          <div className="hoja-asa" />
          <div className="hoja-cabeza">
            <div>
              <h2 id="hoja-titulo">{titulo}</h2>
              {bajada && <p>{bajada}</p>}
            </div>
            <button type="button" className="cerrar" onClick={alCerrar} aria-label="Cerrar">
              <IconoCerrar />
            </button>
          </div>
          {children}
        </div>
      )}
    </dialog>
  )
}
