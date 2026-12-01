# Backend · Sistema de Préstamos Familiar

API REST en **Spring Boot 4.1 (Java 21)** sobre la base MariaDB `prestamos_familiar`
(scripts en `../database_v2/`). El frontend en React la consumirá con un token JWT.

La base es la que manda: los intereses, la mora, el reparto a los socios y el incobrable los
calculan sus procedimientos y vistas. El backend se encarga del login, de quién puede hacer qué,
de los mensajes claros y del devengo diario.

## Requisitos

- **JDK 21** (por ejemplo Eclipse Temurin 21). Compruebe con `java -version`.
- MariaDB de XAMPP encendido, con la base creada:
  `mysql -u root < "database_v2/00_script_unico_prestamos.sql"` (o phpMyAdmin > Importar).
- No hace falta instalar Maven: se usa `mvnw.cmd` (Windows) o `./mvnw`.

## Arrancar

```bat
cd backend
mvnw.cmd spring-boot:run
```

Queda en `http://localhost:8080`. Si existe `../frontend/dist` (tras `npm run build`), el backend
también sirve la aplicación web en esa misma dirección. Lo más simple es usar `..\scripts\iniciar.bat`.
La instalación completa está en `../GUIA-INSTALACION.md`.

Documentación interactiva: arranque con `set PRESTAMOS_SWAGGER=true` y abra
`http://localhost:8080/swagger-ui.html` (haga login, copie el `token` y péguelo en **Authorize**).

La configuración con claves se lee de `%USERPROFILE%\.prestamos\application.yml` (la crea
`scripts\configurar.bat`), fuera de OneDrive.

Configuración por variables de entorno (valores por defecto entre paréntesis):

| Variable | Para qué |
|---|---|
| `PRESTAMOS_DB_URL` (`jdbc:mariadb://localhost:3306/prestamos_familiar`) | Conexión |
| `PRESTAMOS_DB_USER` (`root`) / `PRESTAMOS_DB_PASSWORD` (vacía) | Usuario de MariaDB (XAMPP viene con root sin clave) |
| `PRESTAMOS_JWT_SECRET` (vacío) | Secreto de los tokens, mínimo 32 caracteres. Si falta, se genera uno aleatorio en `%USERPROFILE%\.prestamos\jwt-secreto.txt` |
| `PRESTAMOS_CORS` (`http://localhost:5173`) | Solo para `npm run dev`; la app servida en 8080 no lo necesita |
| `PRESTAMOS_PORT` (`8080`) / `PRESTAMOS_DIRECCION` (`0.0.0.0`) | Puerto e interfaz |
| `PRESTAMOS_SWAGGER` (`false`) | Activa Swagger |

## Usuarios

Los 4 usuarios del script: correos y clave temporal, ver administrador (piden cambiar la clave al primer ingreso).
Mientras no la cambien, toda llamada (salvo `/api/auth/**`) responde 403 con `"codigo": "DEBE_CAMBIAR_PASSWORD"`.
Tras 5 intentos fallidos el usuario queda bloqueado 15 minutos, y tras 30 fallos desde una misma IP
esa IP espera 15 minutos (429). Cambiar la clave, desactivar a alguien o cambiarle
el rol invalida sus tokens anteriores (`usuario.token_valido_desde`).

## Quién puede hacer qué

| | Titular | Socio | Otro familiar | Administrador (Jeremy) |
|---|---|---|---|---|
| Ver el préstamo | Sí | Sí | No (404) | Sí |
| Cobrar, anular pago, cambiar fecha, incobrable, anular | Sí | No (403) | No | Sí |
| Registrar un préstamo | A su nombre | | | A nombre de cualquiera |
| Liquidar una deuda entre familiares (marcar "Recibido") | No | Sí (acreedor) | No | Sí |
| Descargar la hoja del préstamo en PDF | Sí | Sí | No | Sí |

Los clientes son de toda la familia (decisión F.6): todos los ven y registran. Editar o desactivar
un cliente solo lo puede quien lo registró, un titular de sus préstamos o el administrador.

## Documentos y reportes

| Ruta | Qué devuelve |
|---|---|
| `GET /api/prestamos/{id}/documento.pdf` | Hoja del préstamo para el cliente (`?descargar=true` para adjunto) |
| `GET /api/reportes/cartera.pdf?mes=AAAA-MM&idTitular=` | Reporte de cartera del mes (cada uno ve el suyo; el admin elige) |
| `GET /api/reportes/cartera.xlsx?idTitular=` | Excel con préstamos, pagos y cuentas familiares |
| `GET /api/admin/estado` | Versión, último devengo y errores, último respaldo (solo admin) |
| `PUT /api/admin/parametros/{clave}` | Datos de la empresa y parámetros permitidos (solo admin) |

Los PDF se generan con OpenPDF (`reporte/`). Un pago igual (mismo préstamo, fecha y monto) en menos
de 10 minutos responde 409 `POSIBLE_DUPLICADO`, salvo que se envíe `confirmarDuplicado: true`.

## Endpoints

Todas las rutas empiezan con `/api`. Fechas `AAAA-MM-DD`, tasas como fracción (`0.15` = 15 %).

| Método y ruta | Qué hace |
|---|---|
| `POST /auth/login` | `{email, password}` → `{token, expira, usuario}` |
| `POST /auth/cambiar-password` | `{passwordActual, passwordNueva}` → token nuevo |
| `GET /auth/yo` | Usuario de la sesión |
| `GET /usuarios` | La familia (para elegir socios) · `PUT /usuarios/yo` nombres, apellidos, teléfono, color y tasa como socio (`tasaDefault`) |
| `GET/POST /clientes`, `GET/PUT /clientes/{id}`, `PATCH /clientes/{id}/activo` | Clientes (`?q=` busca por nombre, apodo, DNI, teléfono) |
| `GET /prestamos` | Lista visible (`?estado=`, `?rol=TITULAR\|SOCIO`, `?idCliente=`, `?q=`) |
| `POST /prestamos` | Crea préstamo con socios (ver ejemplo) |
| `GET /prestamos/{id}` | Detalle: resumen, socios, meses con cargos, pagos, deudas con socios, historial |
| `GET /prestamos/{id}/cotizacion?fecha=` | Cuánto pagaría el cliente en esa fecha (mora incluida) |
| `POST /prestamos/{id}/pagos` | `{monto, fechaPago?, observaciones?}` → desglose del pago |
| `POST /pagos/{idPago}/anular` | `{motivo}` (solo el último pago) |
| `POST /prestamos/{id}/cambiar-fecha` | `{nuevaFecha, motivo}` (RN-02: cobra los días extra) |
| `POST /prestamos/{id}/incobrable` | `{motivo}` (RS-05) |
| `POST /prestamos/{id}/anular` | `{motivo}` (registrado por error, sin pagos) |
| `POST /prestamos/{id}/corregir` | Mismo cuerpo que crear: registra el préstamo corregido y anula el original (solo sin pagos) |
| `PATCH /prestamos/{id}/observaciones` | Nota libre |
| `GET /agenda`, `GET /agenda/morosos` | Cobros pendientes y atrasados de mis préstamos |
| `GET /obligaciones` | Deudas entre familiares (`?rol=DEUDOR\|ACREEDOR`, `?estado=PENDIENTE`) |
| `GET /obligaciones/cuentas` | Saldo entre cada par de familiares |
| `POST /obligaciones/{id}/liquidar`, `POST /obligaciones/cuentas/liquidar` | Marcar como pagado |
| `GET /dashboard` | Mi resumen y ganancia neta |
| `GET /dashboard/cobros-por-mes?meses=6&familia=` | Lo cobrado por mes (interés y capital) para los gráficos; `familia=true` solo administrador |
| `GET /parametros` | Parámetros del sistema |
| `GET /admin/dashboard`, `GET /admin/auditoria` | Solo administrador |
| `POST /admin/usuarios`, `PUT /admin/usuarios/{id}`, `PATCH .../activo`, `POST .../restablecer-password` | Gestión de usuarios |
| `POST /admin/devengo?fecha=` | Ejecutar el devengo a mano |

Ejemplo de préstamo (el caso de Jeremy: 200 al 15 %, Roxana titular, Jhon socio con 100 a su tasa de 10 %):

```json
POST /api/prestamos   (con el token de Roxana)
{ "idCliente": 1, "capitalTotal": 200, "tasaCliente": 0.15,
  "fechaDesembolso": "2026-01-05", "fechaPrimerCobro": "2026-02-05",
  "socios": [ { "idSocio": 2, "capitalAportado": 100 } ] }
```

`tasaSocio` es opcional (se usa la tasa por defecto del socio) y no puede superar la del cliente.
`fechaPrimerCobro` es opcional (el mismo día del mes siguiente). Si la fecha de desembolso es pasada,
los meses ya empezados se generan al crear el préstamo.

Los errores siempre vienen como `{estado, error, mensaje, campos}`. Las reglas que rechaza la base
llegan con su propio mensaje (por ejemplo `RS-06: la tasa del socio no puede ser mayor que la tasa del cliente.`).

## Devengo diario sin cobros duplicados

Cada día a las 00:05 (hora de Lima) y al arrancar, el backend llama a `sp_devengar_intereses`.
No se puede duplicar un cobro mensual porque:

1. un candado de MariaDB (`GET_LOCK`) impide dos ejecuciones simultáneas;
2. el procedimiento solo crea los meses que faltan, así que repetirlo no hace nada;
3. la base tiene índices únicos por (préstamo, número de mes), por interés MENSUAL vigente de cada mes
   y por deuda de interés de cada socio y mes.

La prueba automática lanza 6 devengos a la vez y comprueba que no aparece ningún duplicado.

## Pruebas

```bat
mvnw.cmd test
```

Sin configuración extra solo corre la prueba del lector de scripts. La prueba de punta a punta
(11 casos: el ejemplo de Jeremy, permisos, mora por días, anulación, devengo concurrente, cambio de
fecha, incobrable y liquidación, PDF y Excel, pago duplicado y primer cobro, bloqueo por intentos) necesita MariaDB encendido:

```bat
set PRESTAMOS_IT=1
mvnw.cmd test
```

Crea y usa una base aparte, `prestamos_familiar_it`, con el script de `../database_v2/`:
**no toca** `prestamos_familiar`.

## Estructura

```
src/main/java/com/familia/prestamos/
  auth/         login, cambio de clave
  seguridad/    JWT, validación de sesión vigente, filtro de clave temporal
  usuario/      la familia y su administración
  cliente/      clientes
  prestamo/     préstamos, pagos, agenda (lecturas desde las vistas)
  obligacion/   deudas entre titular y socios
  dashboard/    paneles y auditoría
  devengo/      devengo diario programado
  reporte/      PDF (hoja del préstamo, cartera) y Excel
  admin/        estado del sistema y parámetros
  config/       seguridad, secreto JWT, app web estática
  common/       llamadas a procedimientos, bitácora, errores, fecha de Lima
```

Acceso a datos con Spring JDBC (sin JPA) a propósito: los saldos no son columnas sino vistas y
funciones, y los movimientos solo se escriben con procedimientos protegidos por triggers. Un ORM
intentaría escribir esas tablas directamente y los triggers lo rechazarían.

## Mora (regla 2.1, decidida)

La mora de un mes vencido se calcula sobre el capital y corre por días desde su vencimiento solo
hasta el siguiente vencimiento (`fn_mora_hasta`). A partir de ahí, ese mes atrasado ya no suma mora
nueva; el mes siguiente genera la suya si también se atrasa.
