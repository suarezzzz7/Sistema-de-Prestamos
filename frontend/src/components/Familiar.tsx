import { useUsuarios } from '../api/consultas'

/** Círculo con el código del familiar (YO, PA, MA, JA) pintado con su color. */
export function Familiar({ codigo, chico, titulo }: { codigo: string; chico?: boolean; titulo?: string }) {
  const { data } = useUsuarios(false)
  const u = data?.find((x) => x.codigo === codigo)
  const nombre = titulo ?? (u ? `${u.nombres} ${u.apellidos}` : codigo)
  return (
    <span
      className={`familiar${chico ? ' familiar-chico' : ''}`}
      style={u?.color ? { background: u.color } : undefined}
      title={nombre}
      aria-label={nombre}
    >
      {codigo}
    </span>
  )
}

/** Nombre corto de un familiar a partir de su código. */
export function useNombreFamiliar() {
  const { data } = useUsuarios(false)
  return (codigo: string) => data?.find((u) => u.codigo === codigo)?.nombres ?? codigo
}
