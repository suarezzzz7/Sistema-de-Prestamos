# Guía de instalación y operación · versión 2.5

Esta guía deja el sistema funcionando como una aplicación de empresa: una sola dirección
(`http://IP-DE-LA-PC:8080`), claves propias de base de datos, respaldo diario y documentos PDF
para cada préstamo.

> Antes de empezar se guardó una copia del código anterior en
> `_respaldo_codigo_2026-11-28_antes_de_mejoras\`.

## 1. Requisitos

- XAMPP con MariaDB encendido.
- JDK 21 (`java -version`).
- Node 20 o superior (`node -v`).

## 2. Actualizar la base de datos a 2.1 (conserva los datos)

1. Haga un respaldo primero. Si aún no configuró los scripts, use phpMyAdmin > Exportar.
2. Ejecute la actualización:

   ```bat
   C:\xampp\mysql\bin\mysql -u root prestamos_familiar < "database_v2\02_actualizacion_v2_1.sql"
   ```

   O en phpMyAdmin: seleccione `prestamos_familiar` > Importar > `02_actualizacion_v2_1.sql`.

La actualización no borra nada. Agrega el tope de la mora, la validación del primer cobro,
los permisos de liquidación, el devengo con registro de errores y los datos de la empresa.
Se puede ejecutar dos veces sin problema.

### Actualizar de 2.1 a 2.5 (conserva los datos)

Con MariaDB encendido y **después de un respaldo** (`scripts\respaldo.bat`), ejecute en orden los que
falten (todos se pueden repetir sin problema; la versión actual sale en *Administración > Sistema*):

```bat
C:\xampp\mysql\bin\mysql -u root < "database_v2\04_interes_por_dias.sql"
C:\xampp\mysql\bin\mysql -u root < "database_v2\05_refinanciamiento.sql"
C:\xampp\mysql\bin\mysql -u root < "database_v2\06_mejoras_auditoria.sql"
C:\xampp\mysql\bin\mysql -u root < "database_v2\07_interes_socios_refinanciado.sql"
```

Luego reinicie el backend (`scripts\iniciar.bat`). El backend 2.5 necesita la base 2.5 (usa
`sp_registrar_pago_clave` y `sp_refinanciar_prestamo`).

> **Ojo:** `00_script_unico_prestamos.sql` **borra y recrea** la base. Ahora se niega a correr si
> hay préstamos registrados, salvo que antes ejecute `SET @confirmar_borrado = 1;`. Úselo solo
> en una instalación nueva.

## 3. Configuración segura (una sola vez)

```bat
scripts\configurar.bat
```

Este script:

- crea dos usuarios de MariaDB con claves aleatorias: `prestamos_app` para la aplicación, que no
  puede borrar tablas, y `prestamos_respaldo` para las copias;
- guarda la configuración en `%USERPROFILE%\.prestamos\`, fuera de OneDrive, para que las claves
  no se sincronicen a la nube;
- ofrece programar el respaldo diario a las 21:00 y hace el primero.

El secreto de las sesiones (JWT) se genera solo en `%USERPROFILE%\.prestamos\jwt-secreto.txt`.
**La primera vez todos tendrán que volver a iniciar sesión.**

## 4. Arrancar

```bat
scripts\iniciar.bat
```

Compila el frontend y arranca el backend, que sirve la aplicación completa:

- En la PC: `http://localhost:8080`
- En el celular, en la misma Wi-Fi: `http://IP-DE-LA-PC:8080` (vea la IP con `ipconfig`).

Ya no hace falta `npm run dev` ni el puerto 5173. Si el celular no abre la página, permita
**Java** en el Firewall de Windows, solo en *redes privadas*.

## 5. Acceso desde fuera de casa (opcional, recomendado con Tailscale)

> **Nuevo:** para tenerlo en internet sin depender de la PC (Oracle Cloud gratis, con HTTPS y
> respaldo diario), siga `servidor\GUIA-ORACLE-CLOUD.md`.

No abra puertos en el router. Instale [Tailscale](https://tailscale.com) en la PC y en los
celulares de la familia, con la misma cuenta o invitándolos. Luego, en la PC:

```bat
tailscale serve --bg 8080
```

Tailscale da una dirección `https://NOMBRE-PC.xxxx.ts.net` con candado, visible solo para los
dispositivos de la familia. Si usa esta vía, puede limitar el backend a la PC con
`set PRESTAMOS_DIRECCION=127.0.0.1`.

## 6. Respaldos

- **Automático:** todos los días a las 21:00, en `respaldos\prestamos_AAAA-MM-DD_HHMM.sql`. Se
  guardan 30 días. La carpeta está en OneDrive, así que queda copia en la nube.
  - La tarea se llama **Prestamos - respaldo diario** (Programador de tareas). Corre solo con su sesión
    de Windows iniciada; si a las 21:00 la PC estaba apagada, **corre en cuanto la encienda** (opción
    *StartWhenAvailable*), también con batería, y reintenta 3 veces si falla.
  - Si MariaDB de XAMPP está apagado, el respaldo lo enciende antes de copiar.
  - Cada respaldo se verifica: si el archivo no termina con `Dump completed` se borra y se anota el
    error. Todos los intentos quedan en `respaldos\respaldo.log`.
  - Para revisar la tarea: `schtasks /query /tn "Prestamos - respaldo diario" /fo LIST /v`.
- **Manual:** `scripts\respaldo.bat`.
- **Restaurar:** `scripts\restaurar.bat respaldos\prestamos_....sql`. Pide confirmación y antes
  saca un respaldo del estado actual.
- En la app, **Administración > Sistema** muestra el último respaldo y avisa si tiene más de 2 días.

## 7. Novedades de la versión 2.4 (auditoría)

| Área | Cambio |
|---|---|
| Respaldo | Tarea diaria que corre al encender si se perdió la hora; verificación del archivo; registro `respaldo.log`. En el servidor, copia opcional fuera (rclone a OCI Object Storage) y cifrado con gpg. |
| Ingreso | El bloqueo por intentos fallidos es por **usuario + equipo** (IP), con espera de 1, 2, 4, 8 y hasta 15 minutos. Un extraño ya no puede bloquear a un familiar. Se mantiene el límite general por IP. |
| Mora | Parámetro **Factor de mora** (`TASA_MORA_FACTOR`, por defecto 1 = sin cambios) en *Administración > Sistema*. |
| Refinanciar | Se hace en una sola transacción de la base: si algo falla no queda nada a medias. **v2.5:** el interés que el titular aún debía a cada socio pasa a su capital en el préstamo nuevo (el capital total no cambia; baja la parte propia del titular). El detalle muestra "Socio: S/ X de interés pendiente pasó a su capital" y ese interés no cuenta como pagado en efectivo. |
| Reporte mensual | Para cada familiar muestra la **ganancia en caja** (interés cobrado − interés que pagó a sus socios + lo que cobró como socio, según lo marcado como pagado en el mes) y, aparte, la ganancia contando el interés generado para socios. También el excedente devuelto. |
| Excedente | Si el cliente pagó de más, el préstamo lo avisa y tiene **Devolver excedente** (monto, fecha, motivo; queda en el historial y en el reporte). |
| Pagos | Cada formulario de pago lleva una clave única: si el envío llega dos veces (doble toque, sin señal), se registra una sola vez. Debajo de la fecha se ve escrita en palabras ("sábado 28 de noviembre"). |
| Sin conexión | Aviso rojo "Sin conexión" arriba de la app cuando no hay red o el servidor no responde. |
| Sesiones | *Mi perfil > Cerrar sesión en todos mis dispositivos*. Cabecera Content-Security-Policy. |
| Monitoreo | `GET /api/salud` (público, sin datos): estado de la base y del cálculo diario de intereses. *Administración > Sistema* muestra en rojo si el cálculo está atrasado o falló. |
| Servidor | La imagen Docker corre las pruebas al compilar y `actualizar.sh` corre también las de integración con una MariaDB temporal antes de actualizar. |

## 8. Qué hubo de nuevo en la 2.1

| Área | Cambio |
|---|---|
| Documentos | Al crear un préstamo se ofrece la **hoja del préstamo en PDF** para el cliente: datos, condiciones, situación a la fecha, cronograma, pagos, condiciones generales y firmas. Se puede descargar o compartir por WhatsApp desde el celular. |
| Reportes | Nueva pantalla **Reportes**: reporte de cartera del mes en PDF y exportación a Excel con préstamos, pagos y cuentas familiares. |
| Mora | Regla 2.1: la mora de un mes vencido corre solo hasta el siguiente vencimiento (sobre capital). |
| Primer cobro | No puede ser más de 45 días después del desembolso. Se configura con `MAX_DIAS_PRIMER_COBRO`. |
| Pagos | Si registra el mismo monto el mismo día en menos de 10 minutos, la app pregunta si es otro pago. |
| Cuentas familiares | Solo el acreedor o el administrador marca "Recibido". |
| Clientes | Solo quien lo registró, un titular de sus préstamos o el administrador lo edita o desactiva. |
| Perfil | La tasa por defecto la cambia solo el administrador. |
| Seguridad | Límite de intentos por IP, mismo mensaje para cuenta desactivada y clave errada, cabeceras de seguridad, Swagger apagado, sin trazas de error al cliente, secretos fuera de OneDrive. |
| Auditoría | Se registra el ingreso, los intentos fallidos, los cambios de usuarios, clientes, préstamos y parámetros, y la generación de documentos. |
| Administración | Pestaña **Sistema**: versión, último devengo y sus errores, último respaldo, datos de la empresa que salen en los PDF. |

Los datos de la empresa (nombre, documento, teléfono, dirección) se editan en
**Administración > Sistema** y aparecen en el encabezado de todos los PDF.

## 9. Variables de entorno (opcionales)

| Variable | Por defecto | Para qué |
|---|---|---|
| `PRESTAMOS_DATOS` | `%USERPROFILE%\.prestamos` | Carpeta de configuración y secretos |
| `PRESTAMOS_DIRECCION` | `0.0.0.0` | Interfaz de red donde escucha |
| `PRESTAMOS_PORT` | `8080` | Puerto |
| `PRESTAMOS_FRONTEND` | `../frontend/dist` | Aplicación compilada que se sirve |
| `PRESTAMOS_RESPALDOS` | `../respaldos` | Carpeta que revisa la pestaña Sistema |
| `PRESTAMOS_SWAGGER` | `false` | `true` para ver `/swagger-ui.html` |

## 10. Pruebas

```bat
cd backend
mvnw -q -DskipTests package          :: compila
set PRESTAMOS_IT=1 && mvnw -q test   :: todas las pruebas; las de integración crean una base APARTE (prestamos_familiar_it)
```

Las de integración usan MariaDB local como `root` sin clave (XAMPP) y nunca tocan `prestamos_familiar`.
Incluyen el refinanciamiento atómico, la idempotencia del pago, el bloqueo por usuario + IP, la devolución
de excedente y el cierre de sesiones.
