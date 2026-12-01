import { BrowserRouter, Navigate, Route, Routes, useLocation } from 'react-router'
import type { ReactNode } from 'react'
import { ProveedorSesion, useSesion } from './auth/Sesion'
import { ProveedorNotificacion } from './components/Notificacion'
import { Marco } from './components/Marco'
import { Ingreso } from './pages/Ingreso'
import { CambiarClave } from './pages/CambiarClave'
import { Inicio } from './pages/Inicio'
import { Cobros } from './pages/Cobros'
import { Prestamos } from './pages/Prestamos'
import { PrestamoDetalle } from './pages/PrestamoDetalle'
import { CorregirPrestamo, NuevoPrestamo } from './pages/NuevoPrestamo'
import { Clientes } from './pages/Clientes'
import { ClienteDetalle } from './pages/ClienteDetalle'
import { Cuentas } from './pages/Cuentas'
import { Mas } from './pages/Mas'
import { Perfil } from './pages/Perfil'
import { Admin } from './pages/Admin'
import { Reportes } from './pages/Reportes'
import { Cargando, LimiteDeErrores, SinConexion } from './components/Falla'

function Protegida({ children, soloAdmin }: { children: ReactNode; soloAdmin?: boolean }) {
  const { usuario, cargando, sinConexion, esAdmin, refrescar } = useSesion()
  const loc = useLocation()
  if (cargando) return <Cargando />
  if (!usuario && sinConexion) return <SinConexion reintentar={() => { refrescar() }} />
  if (!usuario) return <Navigate to="/ingresar" replace state={{ desde: loc.pathname }} />
  if (usuario.debeCambiarPassword) return <Navigate to="/cambiar-clave" replace />
  if (soloAdmin && !esAdmin) return <Navigate to="/" replace />
  return <>{children}</>
}

export function App() {
  return (
    <LimiteDeErrores>
    <BrowserRouter>
      <ProveedorSesion>
        <ProveedorNotificacion>
          <Routes>
            <Route path="/ingresar" element={<Ingreso />} />
            <Route path="/cambiar-clave" element={<CambiarClave />} />
            <Route element={<Protegida><Marco /></Protegida>}>
              <Route index element={<Inicio />} />
              <Route path="cobros" element={<Cobros />} />
              <Route path="prestamos" element={<Prestamos />} />
              <Route path="prestamos/nuevo" element={<NuevoPrestamo />} />
              <Route path="prestamos/:id" element={<PrestamoDetalle />} />
              <Route path="prestamos/:id/corregir" element={<CorregirPrestamo />} />
              <Route path="clientes" element={<Clientes />} />
              <Route path="clientes/:id" element={<ClienteDetalle />} />
              <Route path="cuentas" element={<Cuentas />} />
              <Route path="mas" element={<Mas />} />
              <Route path="perfil" element={<Perfil />} />
              <Route path="reportes" element={<Reportes />} />
              <Route path="admin" element={<Protegida soloAdmin><Admin /></Protegida>} />
            </Route>
            <Route path="*" element={<Navigate to="/" replace />} />
          </Routes>
        </ProveedorNotificacion>
      </ProveedorSesion>
    </BrowserRouter>
    </LimiteDeErrores>
  )
}
