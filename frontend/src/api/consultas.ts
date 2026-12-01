// Una función por endpoint y los hooks de React Query que las usan.
// Las claves de caché se agrupan por recurso para invalidar fácil tras cada operación.
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query'
import { api } from './cliente'
import type * as T from './types'

export const claves = {
  dashboard: ['dashboard'] as const,
  panelAdmin: ['admin', 'panel'] as const,
  agenda: (morosos: boolean) => ['agenda', morosos] as const,
  prestamos: (f: FiltroPrestamos) => ['prestamos', f] as const,
  prestamo: (id: number) => ['prestamo', id] as const,
  cotizacion: (id: number, fecha: string) => ['cotizacion', id, fecha] as const,
  clientes: (q: string, inactivos: boolean) => ['clientes', q, inactivos] as const,
  cliente: (id: number) => ['cliente', id] as const,
  usuarios: (soloActivos: boolean) => ['usuarios', soloActivos] as const,
  cuentas: ['cuentas'] as const,
  obligaciones: (f: object) => ['obligaciones', f] as const,
  auditoria: (limite: number) => ['admin', 'auditoria', limite] as const,
  parametros: ['parametros'] as const,
  estadoSistema: ['admin', 'estado'] as const,
  cobrosPorMes: (f: object) => ['dashboard', 'cobros', f] as const,
  cambios: (f: object) => ['admin', 'cambios', f] as const,
  reporteMensual: (f: object) => ['reporte', 'mensual', f] as const,
}

export interface FiltroPrestamos {
  estado?: string
  rol?: string
  q?: string
  idCliente?: number
}

// ---------- lecturas ----------

export const useDashboard = () =>
  useQuery({ queryKey: claves.dashboard, queryFn: () => api.get<T.DashboardUsuario>('/dashboard') })

export const useCobrosPorMes = (f: { meses?: number; familia?: boolean; idTitular?: number }) =>
  useQuery({
    queryKey: claves.cobrosPorMes(f),
    queryFn: () => api.get<T.CobroMensual[]>('/dashboard/cobros-por-mes', f),
  })

export const usePanelAdmin = (activo: boolean) =>
  useQuery({
    queryKey: claves.panelAdmin,
    queryFn: () => api.get<T.PanelAdministrador>('/admin/dashboard'),
    enabled: activo,
  })

export const useAgenda = (morosos = false) =>
  useQuery({
    queryKey: claves.agenda(morosos),
    queryFn: () => api.get<T.AgendaItem[]>(morosos ? '/agenda/morosos' : '/agenda'),
  })

export const usePrestamos = (f: FiltroPrestamos) =>
  useQuery({
    queryKey: claves.prestamos(f),
    queryFn: () => api.get<T.PrestamoResumen[]>('/prestamos', { ...f }),
    placeholderData: (prev) => prev,
  })

export const usePrestamo = (id: number) =>
  useQuery({ queryKey: claves.prestamo(id), queryFn: () => api.get<T.PrestamoDetalle>(`/prestamos/${id}`) })

export const useCotizacion = (id: number, fecha: string, activo: boolean) =>
  useQuery({
    queryKey: claves.cotizacion(id, fecha),
    queryFn: () => api.get<T.Cotizacion>(`/prestamos/${id}/cotizacion`, { fecha }),
    enabled: activo && /^\d{4}-\d{2}-\d{2}$/.test(fecha),
  })

export const useClientes = (q: string, incluirInactivos = false) =>
  useQuery({
    queryKey: claves.clientes(q, incluirInactivos),
    queryFn: () => api.get<T.Cliente[]>('/clientes', { q, incluirInactivos }),
    placeholderData: (prev) => prev,
  })

export const useCliente = (id: number) =>
  useQuery({ queryKey: claves.cliente(id), queryFn: () => api.get<T.Cliente>(`/clientes/${id}`), enabled: id > 0 })

export const useUsuarios = (soloActivos = true) =>
  useQuery({
    queryKey: claves.usuarios(soloActivos),
    queryFn: () => api.get<T.Usuario[]>('/usuarios', { soloActivos }),
    staleTime: 5 * 60_000,
  })

export const useCuentas = () =>
  useQuery({ queryKey: claves.cuentas, queryFn: () => api.get<T.CuentaFamiliar[]>('/obligaciones/cuentas') })

export const useObligaciones = (f: { rol?: string; estado?: string }) =>
  useQuery({
    queryKey: claves.obligaciones(f),
    queryFn: () => api.get<T.Obligacion[]>('/obligaciones', f),
  })

export const useAuditoria = (limite: number) =>
  useQuery({
    queryKey: claves.auditoria(limite),
    queryFn: () => api.get<T.Auditoria[]>('/admin/auditoria', { limite }),
  })

export interface FiltroCambios {
  tipo?: string
  desde?: string
  hasta?: string
  idUsuario?: number
  limite?: number
}

export const useCambios = (f: FiltroCambios) =>
  useQuery({
    queryKey: claves.cambios(f),
    queryFn: () => api.get<T.Cambio[]>('/admin/cambios', { ...f }),
    placeholderData: (prev) => prev,
  })

export const useReporteMensual = (f: { mes: string; idTitular?: number }) =>
  useQuery({
    queryKey: claves.reporteMensual(f),
    queryFn: () => api.get<T.ReporteMensual>('/reportes/mensual', { ...f }),
    placeholderData: (prev) => prev,
  })

// ---------- escrituras ----------

/** Tras mover dinero, todo lo que muestra saldos queda viejo. */
function useInvalidarSaldos() {
  const qc = useQueryClient()
  return () =>
    Promise.all(
      ['dashboard', 'admin', 'agenda', 'prestamos', 'prestamo', 'cotizacion', 'clientes', 'cliente', 'cuentas', 'obligaciones', 'reporte'].map(
        (k) => qc.invalidateQueries({ queryKey: [k] }),
      ),
    )
}

function useEscritura<V, R>(fn: (v: V) => Promise<R>) {
  const invalidar = useInvalidarSaldos()
  return useMutation({ mutationFn: fn, onSuccess: () => invalidar() })
}

export const useRegistrarPago = (id: number) =>
  useEscritura(
    (b: { monto: number; fechaPago?: string; observaciones?: string; confirmarDuplicado?: boolean; claveIdempotencia?: string }) =>
      api.post<T.PagoRegistrado>(`/prestamos/${id}/pagos`, b),
  )

export const useDevolverExcedente = (id: number) =>
  useEscritura((b: { monto: number; fecha?: string; motivo: string }) =>
    api.post<T.PrestamoDetalle>(`/prestamos/${id}/devolver-excedente`, b),
  )

/** Cierra la sesión en todos los dispositivos (también en este). */
export const cerrarSesiones = () => api.post<void>('/auth/cerrar-sesiones')

export const useAnularPago = () =>
  useEscritura((v: { idPago: number; motivo: string }) =>
    api.post<T.PrestamoResumen>(`/pagos/${v.idPago}/anular`, { motivo: v.motivo }),
  )

export const useCambiarFecha = (id: number) =>
  useEscritura((b: { nuevaFecha: string; motivo: string }) => api.post<T.PrestamoDetalle>(`/prestamos/${id}/cambiar-fecha`, b))

export const useIncobrable = (id: number) =>
  useEscritura((motivo: string) => api.post<T.PrestamoDetalle>(`/prestamos/${id}/incobrable`, { motivo }))

export const useAnularPrestamo = (id: number) =>
  useEscritura((motivo: string) => api.post<T.PrestamoDetalle>(`/prestamos/${id}/anular`, { motivo }))

export const useObservaciones = (id: number) =>
  useEscritura((observaciones: string) => api.patch<T.PrestamoResumen>(`/prestamos/${id}/observaciones`, { observaciones }))

export const useCorregirPrestamo = (id: number) =>
  useEscritura((b: T.CrearPrestamoRequest) => api.post<T.PrestamoDetalle>(`/prestamos/${id}/corregir`, b))

export const useRefinanciar = (id: number) =>
  useEscritura((b: T.RefinanciarRequest) => api.post<T.PrestamoDetalle>(`/prestamos/${id}/refinanciar`, b))

export const useCrearPrestamo = () =>
  useEscritura((b: T.CrearPrestamoRequest) => api.post<T.PrestamoDetalle>('/prestamos', b))

export const useGuardarCliente = () =>
  useEscritura((v: { id?: number; datos: T.ClienteRequest }) =>
    v.id ? api.put<T.Cliente>(`/clientes/${v.id}`, v.datos) : api.post<T.Cliente>('/clientes', v.datos),
  )

export const useActivoCliente = () =>
  useEscritura((v: { id: number; activo: boolean }) => api.patch<T.Cliente>(`/clientes/${v.id}/activo`, { activo: v.activo }))

export const useLiquidarObligacion = () =>
  useEscritura((v: { id: number; fecha?: string }) => api.post<T.Obligacion>(`/obligaciones/${v.id}/liquidar`, { fecha: v.fecha }))

export const useLiquidarCuenta = () =>
  useEscritura((b: { idDeudor: number; idAcreedor: number; fechaCorte?: string }) =>
    api.post<T.ResultadoLiquidacion>('/obligaciones/cuentas/liquidar', b),
  )

export const useDevengo = () =>
  useEscritura((fecha?: string) => api.post<T.ResultadoDevengo>('/admin/devengo', undefined, { fecha }))

function useEscrituraUsuarios<V, R>(fn: (v: V) => Promise<R>) {
  const qc = useQueryClient()
  return useMutation({ mutationFn: fn, onSuccess: () => qc.invalidateQueries({ queryKey: ['usuarios'] }) })
}

export const usePerfil = () =>
  useEscrituraUsuarios(
    (b: { nombres?: string; apellidos?: string; telefono?: string; color?: string; tasaDefault?: number }) =>
      api.put<T.Usuario>('/usuarios/yo', b),
  )

export const useCrearUsuario = () =>
  useEscrituraUsuarios((b: Record<string, unknown>) => api.post<T.PasswordTemporal>('/admin/usuarios', b))

export const useActualizarUsuario = () =>
  useEscrituraUsuarios((v: { id: number; datos: Record<string, unknown> }) => api.put<T.Usuario>(`/admin/usuarios/${v.id}`, v.datos))

export const useActivoUsuario = () =>
  useEscrituraUsuarios((v: { id: number; activo: boolean }) => api.patch<T.Usuario>(`/admin/usuarios/${v.id}/activo`, { activo: v.activo }))

export const useRestablecerClave = () =>
  useEscrituraUsuarios((id: number) => api.post<T.PasswordTemporal>(`/admin/usuarios/${id}/restablecer-password`))

export const useParametros = () =>
  useQuery({
    queryKey: claves.parametros,
    queryFn: () => api.get<{ clave: string; valor: string | number; descripcion: string }[]>('/parametros'),
    staleTime: 30 * 60_000,
  })

export const useEstadoSistema = () =>
  useQuery({ queryKey: claves.estadoSistema, queryFn: () => api.get<T.EstadoSistema>('/admin/estado') })

export const useGuardarParametro = () => {
  const qc = useQueryClient()
  return useMutation({
    mutationFn: (v: { clave: string; valor: string }) => api.put<T.Parametro>(`/admin/parametros/${v.clave}`, { valor: v.valor }),
    onSuccess: () => qc.invalidateQueries({ queryKey: claves.parametros }),
  })
}
