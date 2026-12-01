import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react'
import { useQueryClient } from '@tanstack/react-query'
import { alPerderSesion, api, ErrorApi, token } from '../api/cliente'
import type { LoginResponse, UsuarioSesion } from '../api/types'

interface ValorSesion {
  usuario: UsuarioSesion | null
  cargando: boolean
  sinConexion: boolean
  esAdmin: boolean
  ingresar: (email: string, password: string) => Promise<UsuarioSesion>
  cambiarClave: (actual: string, nueva: string) => Promise<void>
  salir: () => void
  refrescar: () => Promise<void>
}

const Ctx = createContext<ValorSesion | null>(null)

export function ProveedorSesion({ children }: { children: ReactNode }) {
  const qc = useQueryClient()
  const [usuario, setUsuario] = useState<UsuarioSesion | null>(null)
  const [cargando, setCargando] = useState(() => !!token.leer())
  const [sinConexion, setSinConexion] = useState(false)

  const salir = useCallback(() => {
    token.borrar()
    setUsuario(null)
    qc.clear()
  }, [qc])

  const refrescar = useCallback(async () => {
    if (!token.leer()) return
    try {
      setUsuario(await api.get<UsuarioSesion>('/auth/yo'))
      setSinConexion(false)
    } catch (e) {
      // Solo se cierra la sesión si el servidor rechaza el token; si no hay red, se conserva para reintentar.
      if (e instanceof ErrorApi && (e.estado === 0 || e.estado >= 500)) setSinConexion(true)
      else salir()
    }
  }, [salir])

  // Al abrir la app: si hay token guardado, se valida con /auth/yo.
  useEffect(() => {
    if (!token.leer()) return
    refrescar().finally(() => setCargando(false))
  }, [refrescar])

  // Al volver la conexión, se reintenta solo.
  useEffect(() => {
    if (!sinConexion) return
    const alVolver = () => { refrescar() }
    window.addEventListener('online', alVolver)
    return () => window.removeEventListener('online', alVolver)
  }, [sinConexion, refrescar])

  useEffect(() => {
    alPerderSesion((e) => {
      if (e === 'sin-sesion') salir()
      else setUsuario((u) => (u ? { ...u, debeCambiarPassword: true } : u))
    })
  }, [salir])

  const aplicar = (r: LoginResponse) => {
    token.guardar(r.token)
    setUsuario(r.usuario)
    return r.usuario
  }

  const valor = useMemo<ValorSesion>(
    () => ({
      usuario,
      cargando,
      sinConexion,
      esAdmin: usuario?.rol === 'ADMINISTRADOR',
      ingresar: async (email, password) => {
        qc.clear()
        return aplicar(await api.post<LoginResponse>('/auth/login', { email, password }))
      },
      cambiarClave: async (passwordActual, passwordNueva) => {
        aplicar(await api.post<LoginResponse>('/auth/cambiar-password', { passwordActual, passwordNueva }))
      },
      salir,
      refrescar,
    }),
    [usuario, cargando, sinConexion, salir, refrescar, qc],
  )

  return <Ctx.Provider value={valor}>{children}</Ctx.Provider>
}

export function useSesion() {
  const v = useContext(Ctx)
  if (!v) throw new Error('useSesion fuera de ProveedorSesion')
  return v
}
