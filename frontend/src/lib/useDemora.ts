import { useEffect, useState } from 'react'

/** Devuelve el valor después de que deja de cambiar (para buscar mientras se escribe). */
export function useDemora<T>(valor: T, ms = 300) {
  const [v, setV] = useState(valor)
  useEffect(() => {
    const t = setTimeout(() => setV(valor), ms)
    return () => clearTimeout(t)
  }, [valor, ms])
  return v
}
