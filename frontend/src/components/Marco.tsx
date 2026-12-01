import { useEffect, useState } from 'react'
import { NavLink, Outlet, useLocation } from 'react-router'
import { EVENTO_RED } from '../api/cliente'
import { LimiteDeErrores } from './Falla'
import { useSesion } from '../auth/Sesion'
import { Familiar } from './Familiar'
import {
  IconoAdmin, IconoClientes, IconoReportes, IconoCobros, IconoCuentas, IconoInicio, IconoMas, IconoMasSimple, IconoPerfil, IconoPrestamos, IconoSalir,
} from './Iconos'

export function Marca() {
  return (
    <div className="marca">
      <svg viewBox="0 0 64 64" aria-hidden="true">
        <rect width="64" height="64" rx="14" fill="#CCD0CF" />
        <path d="M32 11 L53 22 L11 22 Z" fill="#06141B" />
        <rect x="12" y="24" width="40" height="3" rx="1" fill="#06141B" />
        <rect x="15" y="30" width="5" height="15" rx="1" fill="#253745" />
        <rect x="24.5" y="30" width="5" height="15" rx="1" fill="#253745" />
        <rect x="34.5" y="30" width="5" height="15" rx="1" fill="#253745" />
        <rect x="44" y="30" width="5" height="15" rx="1" fill="#253745" />
        <rect x="10" y="47" width="44" height="4" rx="1.5" fill="#06141B" />
      </svg>
      Préstamos
    </div>
  )
}

/** ¿Hay conexión? Sin red según el navegador, o porque la última llamada al servidor falló. */
function useEnLinea() {
  const [navegador, setNavegador] = useState(() => (typeof navigator === 'undefined' ? true : navigator.onLine))
  const [servidor, setServidor] = useState(true)
  useEffect(() => {
    const on = () => { setNavegador(true); setServidor(true) }
    const off = () => setNavegador(false)
    const red = (e: Event) => setServidor((e as CustomEvent<boolean>).detail)
    window.addEventListener('online', on)
    window.addEventListener('offline', off)
    window.addEventListener(EVENTO_RED, red)
    return () => {
      window.removeEventListener('online', on)
      window.removeEventListener('offline', off)
      window.removeEventListener(EVENTO_RED, red)
    }
  }, [])
  return navegador && servidor
}

export function Marco() {
  const { usuario, esAdmin, salir } = useSesion()
  const loc = useLocation()
  const enLinea = useEnLinea()
  return (
    <div className="marco">
      <a className="saltar" href="#contenido">Saltar al contenido</a>
      {!enLinea && (
        <div className="sin-conexion" role="alert">
          <strong>Sin conexión.</strong> Lo que ve puede no estar al día y no se pueden guardar cambios hasta que vuelva la señal.
        </div>
      )}
      <aside className="lateral" aria-label="Menú principal">
        <Marca />
        <NavLink to="/prestamos/nuevo" className="lateral-nuevo"><IconoMasSimple />Nuevo préstamo</NavLink>
        <NavLink to="/" end><IconoInicio />Inicio</NavLink>
        <NavLink to="/cobros"><IconoCobros />Cobros</NavLink>
        <NavLink to="/prestamos" end><IconoPrestamos />Préstamos</NavLink>
        <NavLink to="/clientes"><IconoClientes />Clientes</NavLink>
        <NavLink to="/cuentas"><IconoCuentas />Cuentas familiares</NavLink>
        <NavLink to="/reportes"><IconoReportes />Reportes</NavLink>
        {esAdmin && <NavLink to="/admin"><IconoAdmin />Administración</NavLink>}
        <div className="pie">
          <NavLink to="/perfil">
            {usuario && <Familiar codigo={usuario.codigo} chico />}
            {usuario?.nombres ?? <><IconoPerfil />Mi perfil</>}
          </NavLink>
          <a href="#" onClick={(e) => { e.preventDefault(); salir() }}><IconoSalir />Salir</a>
        </div>
      </aside>

      <main className="contenido" id="contenido" tabIndex={-1}>
        <LimiteDeErrores enLinea key={loc.pathname}><Outlet /></LimiteDeErrores>
      </main>

      <nav className="barra" aria-label="Menú principal">
        <NavLink to="/" end><IconoInicio />Inicio</NavLink>
        <NavLink to="/cobros"><IconoCobros />Cobros</NavLink>
        <NavLink to="/prestamos/nuevo" className="barra-nuevo"><IconoMasSimple />Nuevo préstamo</NavLink>
        <NavLink to="/prestamos" end><IconoPrestamos />Préstamos</NavLink>
        <NavLink to="/mas"><IconoMas />Más</NavLink>
      </nav>
    </div>
  )
}
