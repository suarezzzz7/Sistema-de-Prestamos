import { Link } from 'react-router'
import { useSesion } from '../auth/Sesion'
import { Familiar } from '../components/Familiar'
import { IconoAdmin, IconoClientes, IconoCuentas, IconoPerfil, IconoReportes, IconoSalir } from '../components/Iconos'

/** Menú extra del celular (en computadora todo está en la barra lateral). */
export function Mas() {
  const { usuario, esAdmin, salir } = useSesion()
  return (
    <div className="menu-mas">
      <header className="encabezado" style={{ marginBottom: 0 }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: 14 }}>
          {usuario && <Familiar codigo={usuario.codigo} />}
          <div>
            <h1 style={{ fontSize: 'var(--t-2xl)' }}>{usuario?.nombres} {usuario?.apellidos}</h1>
            <p style={{ marginTop: 2 }}>{usuario?.rol === 'ADMINISTRADOR' ? 'Administrador' : 'Prestamista'}</p>
          </div>
        </div>
      </header>
      <ul className="lista">
        <li>
          <Link className="fila" to="/clientes">
            <IconoClientes width={22} />
            <div className="fila-texto">
              <div className="fila-titulo">Clientes</div>
              <div className="fila-detalle">Las personas a las que la familia les presta</div>
            </div>
            <span />
          </Link>
        </li>
        <li>
          <Link className="fila" to="/cuentas">
            <IconoCuentas width={22} />
            <div className="fila-texto">
              <div className="fila-titulo">Cuentas familiares</div>
              <div className="fila-detalle">Lo que se deben entre ustedes</div>
            </div>
            <span />
          </Link>
        </li>
        <li>
          <Link className="fila" to="/reportes">
            <IconoReportes width={22} />
            <div className="fila-texto">
              <div className="fila-titulo">Reportes</div>
              <div className="fila-detalle">Cartera del mes en PDF y exportación a Excel</div>
            </div>
            <span />
          </Link>
        </li>
        {esAdmin && (
          <li>
            <Link className="fila" to="/admin">
              <IconoAdmin width={22} />
              <div className="fila-texto">
                <div className="fila-titulo">Administración</div>
                <div className="fila-detalle">Toda la familia, usuarios, intereses y bitácora</div>
              </div>
              <span />
            </Link>
          </li>
        )}
        <li>
          <Link className="fila" to="/perfil">
            <IconoPerfil width={22} />
            <div className="fila-texto">
              <div className="fila-titulo">Mi perfil</div>
              <div className="fila-detalle">Datos, su porcentaje como socio y contraseña</div>
            </div>
            <span />
          </Link>
        </li>
        <li>
          <button type="button" className="fila" onClick={salir}>
            <IconoSalir width={22} />
            <div className="fila-texto"><div className="fila-titulo">Salir</div></div>
            <span />
          </button>
        </li>
      </ul>
    </div>
  )
}
