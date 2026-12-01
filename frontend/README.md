# Frontend · Sistema de Préstamos Familiar

React 19 + TypeScript + Vite. Pensado primero para el celular, se adapta a la computadora.

## Uso normal

Para el uso diario no hace falta Vite: `..\scripts\iniciar.bat` compila esta app y el backend la
sirve en `http://IP-DE-LA-PC:8080`. Vea `../GUIA-INSTALACION.md`. Lo de abajo es para desarrollar.

## Arrancar (desarrollo)

Requisitos: Node 20 o superior y el backend encendido en `http://localhost:8080`.

```bat
cd frontend
npm install
npm run dev
```

- En la PC: `http://localhost:5173`
- En el celular (misma red Wi-Fi): `http://IP-DE-LA-PC:5173`. Vite muestra la dirección como `Network:` al arrancar.
  Si no abre, permita Node.js en el Firewall de Windows (redes privadas).

El navegador solo habla con Vite, y Vite reenvía `/api` al backend. Por eso el celular funciona
sin cambiar el CORS del backend. Si el backend está en otra máquina o puerto:
`set PRESTAMOS_API=http://192.168.1.50:8080` antes de `npm run dev`.

En el celular se puede usar "Agregar a pantalla de inicio" y se abre como una app.

Versión optimizada: `npm run build` y luego `npm run preview` (mismo puerto 5173 y mismo reenvío de `/api`).

## Usuarios

Los del script de la base, con clave temporal `Cambiar.2026`. En el primer ingreso la app pide cambiarla.

## Pantallas

| Ruta | Qué hace |
|---|---|
| `/ingresar`, `/cambiar-clave` | Login y cambio de clave obligatorio |
| `/` Inicio | Resumen personal (capital, interés, deudas familiares, ganancia neta) y próximos cobros |
| `/cobros` | Agenda de cobros y atrasados |
| `/prestamos`, `/prestamos/:id` | Lista con filtros y detalle: pagos, meses, socios, deudas con socios, historial y **hoja del préstamo en PDF** (descargar o compartir) |
| `/prestamos/nuevo` | Alta con socios y vista previa del reparto mensual |
| `/clientes`, `/clientes/:id` | Clientes de la familia |
| `/cuentas` | Lo que se deben entre familiares; el acreedor marca "Recibido" |
| `/reportes` | Reporte de cartera del mes en PDF y exportación a Excel |
| `/perfil` | Teléfono, color y contraseña |
| `/admin` | Solo administrador: resumen global, familia, generar intereses, bitácora y **Sistema** (respaldos, devengo, datos de la empresa) |

Permisos: la app oculta los botones que el backend rechazaría (`puedoOperar`), pero quien decide
siempre es el backend. El socio ve el préstamo y el titular o el administrador lo operan.

## Estructura

```
src/
  api/         cliente.ts (fetch + token + errores), types.ts, consultas.ts (React Query)
  auth/        Sesion.tsx (login, cambio de clave, 401 y DEBE_CAMBIAR_PASSWORD)
  components/  Marco (barra inferior en celular, lateral en PC), Hoja (panel modal), filas, estados
  pages/       una por pantalla
  styles/      tokens.css (paleta y escala), base.css, app.css
  lib/         formatos de soles, fechas de Lima y tasas
```

## Sistema de diseño

Paleta de la imagen, usada sobre fondo blanco: `#06141B` es el texto y el botón principal, `#4A5C6A` el texto
secundario, `#9BA8AB` los bordes, y `#11212D`/`#253745` quedan para los menús y la cabecera de cada préstamo, que van
en oscuro. Superficies en grises muy claros (`#F3F5F5`, `#E4E8E8`). Señales: atraso `#A8473A` y al día `#3B6E57`.
Tipografías: Bricolage Grotesque para títulos y montos, Atkinson Hyperlegible Next para el texto.
El resumen de inicio repite la pila de cápsulas de la imagen: cada cápsula es una cifra y la más clara es la ganancia neta.
