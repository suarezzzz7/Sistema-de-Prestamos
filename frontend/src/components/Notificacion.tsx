import { createContext, useCallback, useContext, useRef, useState, type ReactNode } from 'react'

const Ctx = createContext<(m: string) => void>(() => {})

export function ProveedorNotificacion({ children }: { children: ReactNode }) {
  const [mensaje, setMensaje] = useState<string | null>(null)
  const t = useRef<number | undefined>(undefined)
  const avisar = useCallback((m: string) => {
    setMensaje(m)
    window.clearTimeout(t.current)
    t.current = window.setTimeout(() => setMensaje(null), 3200)
  }, [])
  return (
    <Ctx.Provider value={avisar}>
      {children}
      <div aria-live="polite">{mensaje && <div className="notificacion">{mensaje}</div>}</div>
    </Ctx.Provider>
  )
}

export const useAvisar = () => useContext(Ctx)
