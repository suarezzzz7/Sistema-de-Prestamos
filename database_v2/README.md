# Base de Datos · Sistema de Préstamos Familiar (v2)

Scripts para MariaDB / MySQL (XAMPP). El modelo y la normalización están explicados en `../fase2_modelado_v2.md`.

| Archivo | Qué hace |
|---|---|
| `00_script_unico_prestamos.sql` | Crea la base `prestamos_familiar` completa. Tiene 14 tablas, 14 funciones, 26 triggers, 11 vistas y 13 procedimientos, más los datos iniciales: roles, estados, parámetros y los 4 usuarios. Hace `DROP DATABASE prestamos_familiar`, pero **no toca** la base anterior `sistema_prestamos`. |
| `01_datos_prueba.sql` | Carga 8 préstamos de ejemplo que prueban cada regla, con 43 comprobaciones automáticas. Si algo falla, se detiene con `FALLA: ...`. Para volver a una base vacía, ejecute otra vez el script 00. |

## Instalar

```bash
mysql -u root < "database_v2/00_script_unico_prestamos.sql"
mysql -u root --table < "database_v2/01_datos_prueba.sql"     # opcional
```

También se puede hacer desde phpMyAdmin: pestaña Importar, sin elegir base de datos, primero el 00 y después el 01.

## Usuarios iniciales

Correos y contraseña temporal: ver administrador. El sistema pide cambiar la contraseña en el primer ingreso.

| Código | Usuario | Rol | Tasa por defecto |
|---|---|---|---|
| YO | ver administrador | ADMINISTRADOR | 15 % |
| PA | ver administrador | PRESTAMISTA | 10 % |
| MA | ver administrador | PRESTAMISTA | 15 % |
| JA | ver administrador | PRESTAMISTA | 15 % |

## Devengo diario

Los intereses de cada mes se generan con `CALL sp_devengar_intereses(CURDATE(), 1);`. El backend lo ejecutará cada mañana. Mientras tanto, `sp_registrar_pago` lo hace solo antes de aplicar cada pago.

Probado en MariaDB 10.11. Usa solo funciones disponibles desde MariaDB 10.4 (la versión de XAMPP).

## 04_interes_por_dias.sql (v2.2, 2026-11-30)
Si el cliente cancela todo antes de cumplir el mes, ese mes se cobra solo por los días que tuvo el dinero
(capital × tasa ÷ 30 × días), y el interés de los socios de ese mes baja igual. El interés del mes se sigue
mostrando completo desde que empieza. Se aplica sobre una base v2.1 sin borrar datos y se puede repetir:
`mysql -u root < database_v2/04_interes_por_dias.sql`

## 05_refinanciamiento.sql (v2.3, 2026-12-01)
Refinanciar un préstamo sin borrarlo: el original se cierra con un pago de cierre (queda TERMINADO con su
historial) y se abre uno nuevo por el saldo (más el dinero adicional), con tasa y fechas nuevas. Los socios
pasan al nuevo con su capital. Tabla `refinanciamiento`, procedimiento `sp_refinanciar_socios` y un trigger
que impide anular el pago de cierre. Se aplica sobre una base v2.2 sin borrar datos y se puede repetir:
`mysql -u root < database_v2/05_refinanciamiento.sql`

## 06_mejoras_auditoria.sql (v2.4, 2026-12-01)
Mejoras de la auditoría, sobre una base v2.3, sin borrar datos y se puede repetir:
`mysql -u root < database_v2/06_mejoras_auditoria.sql`
* **Factor de mora** `TASA_MORA_FACTOR` (parámetro, por defecto `1` = igual que antes): la mora diaria es
  capital × tasa ÷ 30 × días × factor. Lo usan `spi_registrar_pago` y `fn_mora_proyectada`. Se cambia en
  *Administración > Sistema > Mora*. No cambia tasas ni datos.
* **Refinanciar en una sola transacción**: `sp_refinanciar_prestamo` hace el pago de cierre, verifica que el
  original quede TERMINADO, crea el préstamo nuevo con sus socios, da por saldada la devolución de capital a
  los socios y guarda el `refinanciamiento`. Si un paso falla no queda nada a medias. El cuerpo de
  `sp_registrar_pago` pasó a `spi_registrar_pago` (sin `START TRANSACTION`), que usan `sp_registrar_pago`
  (igual que antes, 6 parámetros), `sp_registrar_pago_clave` y `sp_refinanciar_prestamo`.
  `sp_refinanciar_socios` (v2.3) queda en la base pero el backend ya no lo usa.
* **Pago sin duplicados**: columna `pago.clave_idempotencia` (única, opcional). La app manda una clave por
  cada vez que se abre el formulario de pago; si llega dos veces se devuelve el mismo pago.
* **Devolver excedente**: tabla `devolucion_excedente` (monto, fecha, motivo, usuario). No se edita ni se borra.

## 07_interes_socios_refinanciado.sql (v2.5, 2026-12-01)
Decisión de Jeremy: al **refinanciar**, el interés que el titular aún le debe a cada socio (deudas
`INTERES_MENSUAL` PENDIENTES del préstamo original) pasa al préstamo nuevo como **capital del socio**.
Esas deudas quedan LIQUIDADAS en la fecha del refinanciamiento y marcadas con
`obligacion_socio.id_refinanciamiento_capitaliza` (no es dinero pagado al socio: no cuenta en
"cobrado al titular" ni en la "Ganancia en caja"). El capital total del préstamo nuevo no cambia; solo baja
la parte propia del titular. `refinanciamiento.interes_socios_capitalizado` guarda el total. Redefine
`sp_refinanciar_prestamo`, `v_fondeo_saldo` y `v_obligacion_detalle`. Sobre una base v2.4, se puede repetir:
`mysql -u root < database_v2/07_interes_socios_refinanciado.sql` (si alguna vez vuelve a correr el 06,
corra después el 07).
`mantenimiento/borrar_datos_prueba_2026-12-01.sql` borró una sola vez los datos de prueba del script 01
(préstamos y clientes 1 a 8). No repetir.
