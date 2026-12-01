# FASE 2 (v2): Modelado de la base de datos
## Sistema de Préstamos Familiar · base `prestamos_familiar`

Este modelo reemplaza al de la fase 2 anterior. El cambio de fondo es cómo funcionan los préstamos compartidos. **El socio no le presta al cliente, le presta al titular.** Por eso el titular le debe al socio su interés y su capital pase lo que pase con el cliente, y se queda con la diferencia de interés.

Scripts: `database_v2/00_script_unico_prestamos.sql` (crea todo) y `database_v2/01_datos_prueba.sql` (casos reales con 43 comprobaciones automáticas).

---

## A. Reglas de negocio que implementa

| Código | Regla | Dónde se cumple |
|---|---|---|
| RN-01 | El interés mensual se calcula sobre el capital pendiente. | `spi_devengar_periodo` |
| RN-02 | Si se cambia la fecha de cobro, se cobran los días extra (tasa / 30 por día). | `sp_cambiar_fecha_cobro` |
| RN-03 | El atraso genera mora diaria (tasa / 30) sobre el capital pendiente. | `sp_registrar_pago`, `fn_mora_proyectada` |
| RN-04 | Se aceptan pagos parciales; el interés no pagado se acumula. | `sp_registrar_pago` |
| RN-05 | El préstamo termina cuando capital e interés llegan a 0. | `sp_registrar_pago` |
| RN-06 | El interés nunca se suma al capital. | El capital solo baja con `pago_aplicacion` de tipo CAPITAL |
| RN-08 | Cada pago va primero al interés más antiguo y luego al capital. | `sp_registrar_pago` |
| RN-10 | La tasa del cliente se define por préstamo. | `prestamo.tasa_cliente` |
| RS-01 | En un préstamo compartido el socio le presta al titular. | `fondeo_socio` |
| RS-02 | Cada mes el titular le debe al socio su tasa sobre el capital que el socio tiene en el préstamo, pague o no el cliente. | `obligacion_socio` (INTERES_MENSUAL) |
| RS-03 | La mora y los días extra son solo del titular. | No generan obligación al socio |
| RS-04 | El capital que devuelve el cliente va primero a los socios (en proporción entre ellos). | `obligacion_socio` (DEVOLUCION_CAPITAL) |
| RS-05 | La pérdida la asume el titular: al declararlo INCOBRABLE le debe al socio todo su capital, y el socio deja de ganar interés desde ese día. | `sp_declarar_incobrable` |
| RS-06 | La tasa del socio sale por defecto de la tasa de esa persona y no puede ser mayor que la del cliente. | `trg_fondeo_bi` |

Ejemplo de Jeremy, verificado en el caso A de las pruebas. Préstamo de 200 al 15 %, con Roxana de titular y Jhon de socio con 100 al 10 %:

| Momento | Cliente | Jhon (socio) | Roxana (titular) |
|---|---|---|---|
| Mes 1 | Debe 30 y paga solo 20 | Roxana le debe 10 igual | Cobró 20, le debe 10 a Jhon, le faltan 10 |
| Paga 60 | 10 al interés, 50 al capital | Los 50 son suyos; le quedan 50 en el préstamo | Recupera sus 10 de interés |
| Mes 2 | Debe 150 × 15 % = 22.50 | Gana 50 × 10 % = 5.00 | Gana 17.50 |

---

## B. Modelo conceptual

```mermaid
erDiagram
    ROL ||--o{ USUARIO : tiene
    USUARIO ||--o{ CLIENTE : registra
    CLIENTE ||--o{ CLIENTE : recomienda
    CLIENTE ||--o{ PRESTAMO : recibe
    USUARIO ||--o{ PRESTAMO : "es titular de"
    ESTADO_PRESTAMO ||--o{ PRESTAMO : clasifica
    PRESTAMO ||--o{ FONDEO_SOCIO : "se financia con"
    USUARIO ||--o{ FONDEO_SOCIO : "aporta como socio"
    PRESTAMO ||--o{ PERIODO_COBRO : "se divide en"
    PERIODO_COBRO ||--o{ CARGO_INTERES : genera
    PRESTAMO ||--o{ PAGO : recibe
    PAGO ||--o{ PAGO_APLICACION : "se reparte en"
    CARGO_INTERES ||--o{ PAGO_APLICACION : "es pagado por"
    PAGO ||--o{ CARGO_INTERES : "origina mora"
    FONDEO_SOCIO ||--o{ OBLIGACION_SOCIO : "genera deudas del titular"
    PERIODO_COBRO ||--o{ OBLIGACION_SOCIO : "interés del mes"
    PAGO_APLICACION ||--o{ OBLIGACION_SOCIO : "capital devuelto"
    PRESTAMO ||--o{ HISTORIAL_ESTADO_PRESTAMO : registra
    USUARIO ||--o{ LOG_AUDITORIA : realiza
```

**Cómo leerlo:**
- El **préstamo** une a un cliente con un titular. Si hay socios, cada uno tiene un **fondeo** con su capital y su tasa.
- Cada mes del préstamo es un **período**. Cada período genera **cargos** de interés: el MENSUAL, la MORA y los días extra por CAMBIO_FECHA.
- Un **pago** del cliente se reparte en **aplicaciones**: interés (apuntando al cargo que paga), capital o excedente.
- Las **obligaciones** son lo que el titular le debe a cada socio, y cada una nace de una de tres cosas:
  - el interés del mes;
  - una devolución de capital del cliente;
  - la declaración de incobrable.

### Cardinalidades

| Relación | Tipo | Nota |
|---|---|---|
| rol → usuario | 1:N | |
| cliente → préstamo | 1:N | Un cliente puede tener varios préstamos activos. |
| usuario (titular) → préstamo | 1:N | Exactamente un titular por préstamo. |
| préstamo ↔ usuario (socio) | N:M | Se resuelve con `fondeo_socio`, una fila por socio y préstamo. |
| préstamo → período | 1:N | `(id_prestamo, numero)` es único. |
| período → cargo | 1:N | Un solo cargo MENSUAL vigente por período. |
| pago → aplicación | 1:N | La suma de las aplicaciones es igual al monto recibido. |
| fondeo → obligación | 1:N | Una obligación de interés vigente por socio y período. |

---

## C. Modelo lógico (14 tablas)

| Módulo | Tabla | Clave | Atributos principales |
|---|---|---|---|
| Catálogos | `rol` | id_rol | codigo, descripcion |
| | `estado_prestamo` | id_estado | codigo, permite_pagos, genera_intereses |
| | `parametro_sistema` | clave | valor (DIAS_MES = 30, …) |
| Usuarios | `usuario` | id_usuario | id_rol, codigo (YO/PA/MA/JA), email, password_hash, **tasa_default**, color, activo, token_valido_desde |
| Clientes | `cliente` | id_cliente | dni (opcional, único), nombres, apellidos, **apodo**, id_cliente_referente, telefono |
| Préstamos | `prestamo` | id_prestamo | id_cliente, **id_titular**, id_estado, capital_total, tasa_cliente, fecha_desembolso, fecha_primer_cobro, dia_cobro |
| | `fondeo_socio` | id_fondeo · único (id_prestamo, id_socio) | capital_aportado, tasa_socio |
| | `historial_estado_prestamo` | id_historial | estado anterior y nuevo, motivo, usuario, fecha |
| Intereses y pagos | `periodo_cobro` | id_periodo · único (id_prestamo, numero) | fecha_inicio, fecha_vencimiento |
| | `cargo_interes` | id_cargo | id_periodo, tipo, capital_base, tasa_mensual, fecha_desde, fecha_hasta, monto, id_pago_origen, estado |
| | `pago` | id_pago | id_prestamo, fecha_pago, monto_recibido, estado, datos de anulación |
| | `pago_aplicacion` | id_aplicacion | id_pago, concepto (INTERES/CAPITAL/EXCEDENTE), id_cargo, monto |
| Cuentas internas | `obligacion_socio` | id_obligacion | id_fondeo, origen, id_periodo / id_aplicacion, capital_base, monto, fecha_generacion, estado, fecha_liquidacion |
| Auditoría | `log_auditoria` | id_log | id_usuario, accion, entidad, id_entidad, detalle_json, fecha_hora |

**Lo que NO se guarda, porque se calcula:**

| Dato | Cálculo |
|---|---|
| Capital pendiente | capital_total − Σ aplicaciones CAPITAL de pagos vigentes |
| Interés pendiente | Σ (monto del cargo − Σ aplicaciones INTERES) de cargos vigentes |
| Capital propio del titular | capital_total − Σ capital_aportado de los socios |
| Capital del socio en el préstamo | capital_aportado − Σ obligaciones de capital no anuladas |
| Deudor y acreedor de una obligación | prestamo.id_titular y fondeo_socio.id_socio |
| Desglose de un pago | Σ de pago_aplicacion por concepto |
| Próximo cobro y días de atraso | Vista `v_prestamo_resumen` |

---

## D. Normalización

### 1FN
- Todos los atributos son atómicos y cada tabla tiene clave primaria.
- La lista de socios, que en el Excel eran notas como "700pa" o "300ma", deja de ser un grupo repetido dentro del préstamo y pasa a la tabla `fondeo_socio`.
- El desglose del pago deja de ser una serie de columnas (interés, capital, excedente) y pasa a filas de `pago_aplicacion`.

### 2FN
- La única tabla con clave candidata compuesta es `fondeo_socio (id_prestamo, id_socio)`.
- `capital_aportado` y `tasa_socio` dependen de la combinación completa: lo que aportó **ese** socio en **ese** préstamo. No dependen solo del préstamo ni solo del socio.
- La tasa por defecto de la persona vive en `usuario.tasa_default` y se copia al crear el fondeo. Así no se mezcla un dato de la persona con un dato de la participación.
- `periodo_cobro (id_prestamo, numero)`: las fechas dependen del período completo, no solo del préstamo.

### 3FN
No hay dependencias transitivas entre atributos no clave:
- **El nombre del estado y sus permisos** están en `estado_prestamo`, no en `prestamo`.
- **El deudor y el acreedor de una obligación** no se repiten: salen de `fondeo_socio` y `prestamo`.
- **El saldo de capital y el de interés** no son columnas, se calculan desde los movimientos. La versión anterior guardaba `interes_pendiente_acumulado` en `prestamo`, que podía desincronizarse; aquí no existe.
- **El porcentaje de participación** no se guarda.
- **`cargo_interes.dias`** es una columna generada (virtual), no un dato guardado.

**Excepción controlada (snapshot financiero).** En `cargo_interes.monto` y `obligacion_socio.monto`, el valor es calculable a partir de capital_base × tasa. Se guarda igual como foto inmutable del cobro, por tres razones:
1. Si mañana cambia la regla (por ejemplo, de /30 a días reales), lo ya cobrado no debe cambiar.
2. Permite auditar exactamente cuánto se cobró y cómo.
3. Es la práctica de los sistemas financieros, igual que el total de un recibo.

La misma decisión se tomó en el sistema de votación (actas con huella).

`prestamo.dia_cobro` no es redundante con `fecha_primer_cobro`. Es el día pactado vigente: cambia con RN-02 y permite volver al día 31 después de un febrero de 28 días.

---

## E. Cómo protege las reglas la base de datos (igual que en el sistema de votación)

- **Triggers con `SIGNAL 45000`.** Rechazan con un mensaje claro lo que viole una regla, aunque alguien escriba directo en phpMyAdmin:
  - un socio que sea el mismo titular;
  - aportes que superen el capital;
  - una tasa del socio mayor que la del cliente;
  - modificar o borrar pagos;
  - cambiar el estado a mano;
  - modificar fondeos cuando el préstamo ya generó intereses.
- **Movimientos solo por procedimientos.** Períodos, cargos, pagos, aplicaciones y obligaciones solo se insertan desde los procedimientos, que encienden `@sp_activo`. Así ningún pago queda sin desglose ni sin reparto.
- **Inmutabilidad.** Los pagos y cargos solo se **anulan**, nunca se borran. Las obligaciones solo pasan de PENDIENTE a LIQUIDADA o ANULADA. El historial de estados y la bitácora no se pueden modificar.
- **Unicidad con columnas generadas.** Un solo interés mensual vigente por período, y una sola obligación de interés por socio y período.

### Procedimientos que usará el backend

| Procedimiento | Para qué |
|---|---|
| `sp_devengar_intereses(fecha, usuario)` | Una vez al día: abre los meses que empezaron y genera el interés del cliente y la deuda del titular con cada socio. |
| `sp_registrar_pago(prestamo, fecha, monto, obs, usuario, OUT id)` | Calcula la mora, aplica el pago (interés primero, luego capital), devuelve el capital primero a los socios y cierra el préstamo si queda en 0. |
| `sp_anular_pago(pago, motivo, usuario)` | Anula el último pago y deshace su efecto. |
| `sp_cambiar_fecha_cobro(prestamo, nueva_fecha, motivo, usuario)` | RN-02: cobra los días extra y mueve la fecha. |
| `sp_declarar_incobrable(prestamo, motivo, usuario)` | RS-05. |
| `sp_liquidar_obligacion` / `sp_liquidar_cuenta` | Marca como pagado lo que un familiar le debía a otro. |
| `sp_anular_prestamo(prestamo, motivo, usuario)` | Préstamo registrado por error, sin pagos. |

El préstamo, sus socios y los clientes se insertan con `INSERT` normal (validados por triggers), dentro de una transacción del backend.

### Vistas

| Vista | Para qué pantalla |
|---|---|
| `v_prestamo_resumen` | Detalle y lista de préstamos: capital, interés y mora a hoy, próximo cobro y días de atraso. |
| `v_fondeo_saldo` | Parte de cada socio en un préstamo. |
| `v_participante_prestamo` | Filtro de visibilidad: cada familiar ve los préstamos donde es titular o socio. |
| `v_obligacion_detalle`, `v_cuenta_entre_familiares` | Cuánto se deben entre ustedes. |
| `v_historial_pagos` | Historial con desglose. |
| `v_agenda_cobros`, `v_cartera_morosa` | Cobros del día y atrasados. |
| `v_dashboard_usuario`, `v_dashboard_global` | Dashboards personal y del administrador. |

---

## F. Decisiones tomadas por mí (revisar)

1. **El interés del mes se devenga al empezar el mes.**
   - Si el cliente paga antes de su fecha, el pago cubre primero ese interés, no el capital.
   - Si devuelve todo el capital en su fecha de cobro, no se le cobra el mes siguiente.
2. **Entre varios socios, el capital devuelto se reparte en proporción a lo que cada uno tiene.**
3. **Solo se anula el último pago, y antes de que empiece otro período.** Así los saldos nunca quedan inconsistentes. Un error antiguo se corrige con un pago nuevo o con una nota.
4. **Los pagos se registran en orden de fecha.**
5. **El DNI es opcional** (8 dígitos si se ingresa). El cliente puede tener apodo y quién lo recomendó.
6. **Los clientes son de la familia**, no de una sola persona: así se ve cuánto debe alguien en total.
7. **Tasas por defecto:** Jhon 10 %, y los demás 15 % mientras no se indique otra cosa.

## G. Pregunta abierta importante: ¿la mora tiene tope?

Hoy la mora corre todos los días mientras haya interés vencido sin pagar, **además** del interés de cada mes nuevo. Un cliente que se atrasa un mes completo paga el 15 % del mes más otro 15 % de mora, es decir 30 % ese mes. En las pruebas, un préstamo de 200 atrasado 9 meses acumula 201.75 de mora.

¿Así lo cobran? Las alternativas son:
- que la mora se detenga cuando empieza el mes siguiente;
- que tenga un máximo de días;
- que solo corra sobre el interés atrasado, no sobre todo el capital.
