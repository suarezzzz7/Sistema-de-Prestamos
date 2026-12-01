-- =====================================================================
-- SISTEMA DE PRÉSTAMOS FAMILIAR  ·  BASE DE DATOS
-- 00_script_unico_prestamos.sql  ·  Script único de creación (versión 2)
-- Motor: MariaDB 10.4+ (XAMPP / phpMyAdmin) o MySQL 8 con ajustes menores
--
-- Crea la base prestamos_familiar desde cero: tablas normalizadas (3FN),
-- funciones, triggers que protegen las reglas de negocio, vistas para los
-- saldos calculados, procedimientos para las operaciones financieras y los
-- datos iniciales (roles, estados, parámetros y los 4 usuarios de la familia).
--
-- Reglas de negocio que implementa (ver fase2_modelado_v2.md):
--   RN-01  El interés mensual se calcula sobre el capital pendiente.
--   RN-02  Cambiar la fecha de cobro cobra los días extra (tasa / 30 por día).
--   RN-03  El atraso genera mora diaria (tasa / 30) sobre el capital pendiente.
--   RN-04  Se aceptan pagos parciales; el interés no pagado se acumula.
--   RN-05  El préstamo termina cuando capital e interés pendientes llegan a 0.
--   RN-06  El interés nunca se suma al capital.
--   RN-08  Cada pago va primero al interés (el más antiguo primero) y luego al capital.
--   RN-10  La tasa del cliente se define por préstamo.
--   RS-01  En un préstamo compartido el socio le presta al TITULAR, no al cliente.
--   RS-02  Cada mes el titular le debe al socio su tasa sobre el capital que el
--          socio tiene en el préstamo, pague o no pague el cliente.
--   RS-03  La mora y los días extra son solo para el titular.
--   RS-04  El capital que devuelve el cliente va primero a los socios.
--   RS-05  La pérdida la asume el titular: al declarar el préstamo INCOBRABLE,
--          el titular le debe al socio todo el capital que le queda.
--   RS-06  La tasa del socio no puede ser mayor que la tasa del cliente.
--
-- ATENCIÓN: ELIMINA la base prestamos_familiar si ya existe y la vuelve a crear.
-- No toca la base anterior "sistema_prestamos".
--
-- Uso:  mysql -u root < "database_v2/00_script_unico_prestamos.sql"
--       (o phpMyAdmin > Importar, sin elegir una base de datos)
-- =====================================================================

-- =====================================================================
-- 1. BASE DE DATOS
-- =====================================================================
-- PROTECCIÓN (v2.1): si la base ya tiene préstamos, el script se detiene para no borrarlos.
-- Para reinstalar a propósito (se pierde TODO), ejecute antes en la misma sesión:
--     SET @confirmar_borrado = 1;
-- Para actualizar una base con datos sin perderlos use 02_actualizacion_v2_1.sql.
DELIMITER $$
BEGIN NOT ATOMIC
  IF COALESCE(@confirmar_borrado, 0) <> 1 AND EXISTS (
       SELECT 1 FROM information_schema.tables
        WHERE table_schema = 'prestamos_familiar' AND table_name = 'prestamo') THEN
    IF (SELECT COUNT(*) FROM prestamos_familiar.prestamo) > 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT =
        'PROTECCION: prestamos_familiar ya tiene prestamos. Haga un respaldo y ejecute SET @confirmar_borrado = 1; antes de este script, o use 02_actualizacion_v2_1.sql.';
    END IF;
  END IF;
END$$
DELIMITER ;

DROP DATABASE IF EXISTS prestamos_familiar;
CREATE DATABASE prestamos_familiar
  CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

USE prestamos_familiar;
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
-- Las rutinas guardan el sql_mode vigente al crearse: se fuerza modo estricto
-- (XAMPP viene sin STRICT y aceptaría valores inválidos en silencio).
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

-- =====================================================================
-- 2. TABLAS
-- =====================================================================

-- =====================================================================
-- MÓDULO 1 · CATÁLOGOS Y CONFIGURACIÓN
-- =====================================================================

CREATE TABLE rol (
  id_rol      TINYINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  codigo      VARCHAR(20)  NOT NULL,             -- ADMINISTRADOR / PRESTAMISTA
  descripcion VARCHAR(200) NULL,
  UNIQUE KEY uq_rol_codigo (codigo)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Los permisos de cada estado son atributos del estado (dependen solo de su clave).
CREATE TABLE estado_prestamo (
  id_estado        TINYINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  codigo           VARCHAR(20)  NOT NULL,        -- ACTIVO / TERMINADO / INCOBRABLE / ANULADO
  descripcion      VARCHAR(200) NULL,
  permite_pagos    BOOLEAN NOT NULL,             -- ¿se pueden registrar pagos?
  genera_intereses BOOLEAN NOT NULL,             -- ¿se devengan intereses y mora?
  UNIQUE KEY uq_estado_codigo (codigo)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE parametro_sistema (
  clave       VARCHAR(60)  NOT NULL PRIMARY KEY,
  valor       VARCHAR(255) NOT NULL,
  descripcion VARCHAR(300) NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- =====================================================================
-- MÓDULO 2 · USUARIOS (la familia)
-- =====================================================================

-- Todos los usuarios prestan dinero; el ADMINISTRADOR además gestiona el sistema.
CREATE TABLE usuario (
  id_usuario            INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  id_rol                TINYINT UNSIGNED NOT NULL,
  codigo                VARCHAR(10)  NOT NULL,     -- leyenda del Excel: YO, PA, MA, JA
  nombres               VARCHAR(100) NOT NULL,
  apellidos             VARCHAR(100) NOT NULL,
  email                 VARCHAR(150) NOT NULL,     -- login
  password_hash         VARCHAR(255) NOT NULL,     -- BCrypt (lo genera el backend)
  telefono              VARCHAR(20)  NULL,
  tasa_default          DECIMAL(6,4) NOT NULL,     -- RS: tasa con la que presta esta persona (0.1500 = 15 %)
  color                 CHAR(7)      NULL,         -- color para identificarlo en pantalla (#RRGGBB)
  activo                BOOLEAN      NOT NULL DEFAULT TRUE,
  debe_cambiar_password BOOLEAN      NOT NULL DEFAULT TRUE,
  intentos_fallidos     TINYINT UNSIGNED NOT NULL DEFAULT 0,
  bloqueado_hasta       DATETIME     NULL,
  ultimo_acceso         DATETIME     NULL,
  -- Los JWT emitidos antes de esta fecha dejan de valer (cambio de clave o desactivación).
  token_valido_desde    DATETIME(3)  NULL,
  fecha_creacion        DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  fecha_actualizacion   DATETIME     NULL ON UPDATE CURRENT_TIMESTAMP,
  UNIQUE KEY uq_usuario_email (email),
  UNIQUE KEY uq_usuario_codigo (codigo),
  CONSTRAINT chk_usuario_tasa  CHECK (tasa_default > 0 AND tasa_default < 1),
  CONSTRAINT chk_usuario_color CHECK (color IS NULL OR color REGEXP '^#[0-9A-Fa-f]{6}$'),
  CONSTRAINT fk_usuario_rol FOREIGN KEY (id_rol) REFERENCES rol(id_rol)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- =====================================================================
-- MÓDULO 3 · CLIENTES
-- =====================================================================

-- Un cliente es de la familia (lo ven todos los que le prestan), no de un solo usuario.
CREATE TABLE cliente (
  id_cliente           INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  dni                  CHAR(8)      NULL,          -- opcional: muchos clientes se conocen por apodo
  nombres              VARCHAR(100) NOT NULL,
  apellidos            VARCHAR(100) NULL,
  apodo                VARCHAR(100) NULL,          -- "Mamá de Alessio", "Amiga de la Señora Mayra"
  id_cliente_referente INT UNSIGNED NULL,          -- quién lo recomendó (otro cliente)
  telefono             VARCHAR(20)  NULL,
  direccion            VARCHAR(255) NULL,
  observaciones        TEXT         NULL,
  activo               BOOLEAN      NOT NULL DEFAULT TRUE,
  id_usuario_registro  INT UNSIGNED NOT NULL,
  fecha_registro       DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_cliente_dni (dni),                 -- varios NULL permitidos
  KEY ix_cliente_nombre (nombres, apellidos),
  KEY ix_cliente_apodo (apodo),
  CONSTRAINT chk_cliente_dni CHECK (dni IS NULL OR dni REGEXP '^[0-9]{8}$'),
  CONSTRAINT fk_cliente_referente FOREIGN KEY (id_cliente_referente) REFERENCES cliente(id_cliente),
  CONSTRAINT fk_cliente_usuario   FOREIGN KEY (id_usuario_registro)  REFERENCES usuario(id_usuario)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- =====================================================================
-- MÓDULO 4 · PRÉSTAMOS Y FONDEO
-- =====================================================================

-- El préstamo tiene UN titular: cobra al cliente, se queda con la diferencia de
-- interés y asume la pérdida. El capital propio del titular es
-- capital_total − Σ fondeo_socio.capital_aportado (se calcula, no se guarda).
CREATE TABLE prestamo (
  id_prestamo         INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  id_cliente          INT UNSIGNED NOT NULL,
  id_titular          INT UNSIGNED NOT NULL,
  id_estado           TINYINT UNSIGNED NOT NULL,   -- lo pone el trigger (ACTIVO) y luego los procedimientos
  capital_total       DECIMAL(12,2) NOT NULL,      -- monto entregado al cliente
  tasa_cliente        DECIMAL(6,4)  NOT NULL,      -- RN-10: tasa mensual que paga el cliente
  fecha_desembolso    DATE NOT NULL,               -- día en que se entregó el dinero
  fecha_primer_cobro  DATE NOT NULL,               -- vencimiento del período 1
  dia_cobro           TINYINT UNSIGNED NOT NULL DEFAULT 0, -- día del mes pactado (lo pone el trigger; cambia con RN-02)
  observaciones       TEXT NULL,
  id_usuario_registro INT UNSIGNED NOT NULL,
  fecha_registro      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY ix_prestamo_cliente (id_cliente),
  KEY ix_prestamo_titular (id_titular, id_estado),
  KEY ix_prestamo_estado (id_estado),
  CONSTRAINT chk_prestamo_capital CHECK (capital_total > 0),
  CONSTRAINT chk_prestamo_tasa    CHECK (tasa_cliente > 0 AND tasa_cliente < 1),
  CONSTRAINT chk_prestamo_fechas  CHECK (fecha_primer_cobro > fecha_desembolso),
  CONSTRAINT chk_prestamo_dia     CHECK (dia_cobro BETWEEN 1 AND 31),
  CONSTRAINT fk_prestamo_cliente  FOREIGN KEY (id_cliente)          REFERENCES cliente(id_cliente),
  CONSTRAINT fk_prestamo_titular  FOREIGN KEY (id_titular)          REFERENCES usuario(id_usuario),
  CONSTRAINT fk_prestamo_estado   FOREIGN KEY (id_estado)           REFERENCES estado_prestamo(id_estado),
  CONSTRAINT fk_prestamo_usuario  FOREIGN KEY (id_usuario_registro) REFERENCES usuario(id_usuario)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- RS-01: dinero que un familiar (socio) le presta al titular para este préstamo.
CREATE TABLE fondeo_socio (
  id_fondeo        INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  id_prestamo      INT UNSIGNED NOT NULL,
  id_socio         INT UNSIGNED NOT NULL,
  capital_aportado DECIMAL(12,2) NOT NULL,
  tasa_socio       DECIMAL(6,4)  NOT NULL,         -- se copia de usuario.tasa_default y se puede ajustar
  fecha_registro   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_fondeo_prestamo_socio (id_prestamo, id_socio),
  KEY ix_fondeo_socio (id_socio),
  CONSTRAINT chk_fondeo_capital CHECK (capital_aportado > 0),
  CONSTRAINT chk_fondeo_tasa    CHECK (tasa_socio > 0 AND tasa_socio < 1),
  CONSTRAINT fk_fondeo_prestamo FOREIGN KEY (id_prestamo) REFERENCES prestamo(id_prestamo),
  CONSTRAINT fk_fondeo_socio    FOREIGN KEY (id_socio)    REFERENCES usuario(id_usuario)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Auditoría de cambios de estado (ACTIVO → TERMINADO, ACTIVO → INCOBRABLE, ...). Inmutable.
CREATE TABLE historial_estado_prestamo (
  id_historial       INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  id_prestamo        INT UNSIGNED NOT NULL,
  id_estado_anterior TINYINT UNSIGNED NULL,
  id_estado_nuevo    TINYINT UNSIGNED NOT NULL,
  motivo             VARCHAR(300) NULL,
  id_usuario         INT UNSIGNED NOT NULL,
  fecha_cambio       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY ix_historial_prestamo (id_prestamo, fecha_cambio),
  CONSTRAINT fk_historial_prestamo FOREIGN KEY (id_prestamo)        REFERENCES prestamo(id_prestamo),
  CONSTRAINT fk_historial_anterior FOREIGN KEY (id_estado_anterior) REFERENCES estado_prestamo(id_estado),
  CONSTRAINT fk_historial_nuevo    FOREIGN KEY (id_estado_nuevo)    REFERENCES estado_prestamo(id_estado),
  CONSTRAINT fk_historial_usuario  FOREIGN KEY (id_usuario)         REFERENCES usuario(id_usuario)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- =====================================================================
-- MÓDULO 5 · PERÍODOS, INTERESES Y PAGOS
-- =====================================================================

-- Cada mes del préstamo. El interés del período se devenga al empezar el período
-- y se cobra en su fecha de vencimiento ("fecha de cobro").
CREATE TABLE periodo_cobro (
  id_periodo        INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  id_prestamo       INT UNSIGNED NOT NULL,
  numero            SMALLINT UNSIGNED NOT NULL,    -- 1, 2, 3 ...
  fecha_inicio      DATE NOT NULL,
  fecha_vencimiento DATE NOT NULL,                 -- solo se mueve hacia adelante (RN-02)
  fecha_registro    DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_periodo_numero (id_prestamo, numero),
  KEY ix_periodo_vencimiento (fecha_vencimiento),
  CONSTRAINT chk_periodo_fechas CHECK (fecha_vencimiento > fecha_inicio),
  CONSTRAINT fk_periodo_prestamo FOREIGN KEY (id_prestamo) REFERENCES prestamo(id_prestamo)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Dinero que entrega el cliente. El desglose (interés, capital, excedente)
-- está en pago_aplicacion: aquí no se repite.
CREATE TABLE pago (
  id_pago              INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  id_prestamo          INT UNSIGNED NOT NULL,
  fecha_pago           DATE NOT NULL,
  monto_recibido       DECIMAL(12,2) NOT NULL,
  observaciones        TEXT NULL,
  estado               ENUM('VIGENTE','ANULADO') NOT NULL DEFAULT 'VIGENTE',
  motivo_anulacion     VARCHAR(300) NULL,
  id_usuario_anulacion INT UNSIGNED NULL,
  fecha_anulacion      DATETIME NULL,
  id_usuario_registro  INT UNSIGNED NOT NULL,
  fecha_registro       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY ix_pago_prestamo (id_prestamo, estado, fecha_pago),
  KEY ix_pago_fecha (fecha_pago),
  CONSTRAINT chk_pago_monto CHECK (monto_recibido > 0),
  CONSTRAINT chk_pago_anulacion CHECK (
       (estado = 'VIGENTE' AND motivo_anulacion IS NULL AND id_usuario_anulacion IS NULL AND fecha_anulacion IS NULL)
    OR (estado = 'ANULADO' AND motivo_anulacion IS NOT NULL AND id_usuario_anulacion IS NOT NULL AND fecha_anulacion IS NOT NULL)),
  CONSTRAINT fk_pago_prestamo   FOREIGN KEY (id_prestamo)          REFERENCES prestamo(id_prestamo),
  CONSTRAINT fk_pago_usuario    FOREIGN KEY (id_usuario_registro)  REFERENCES usuario(id_usuario),
  CONSTRAINT fk_pago_anulador   FOREIGN KEY (id_usuario_anulacion) REFERENCES usuario(id_usuario)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Cada interés que debe el cliente: el mensual (RN-01), la mora (RN-03) y los
-- días extra por cambio de fecha (RN-02). capital_base, tasa y monto son una
-- foto del cálculo (snapshot financiero, ver fase2_modelado_v2.md §C.3).
CREATE TABLE cargo_interes (
  id_cargo            INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  id_periodo          INT UNSIGNED NOT NULL,
  tipo                ENUM('MENSUAL','MORA','CAMBIO_FECHA') NOT NULL,
  capital_base        DECIMAL(12,2) NOT NULL,
  tasa_mensual        DECIMAL(6,4)  NOT NULL,
  fecha_desde         DATE NULL,                   -- MORA / CAMBIO_FECHA: días cobrados
  fecha_hasta         DATE NULL,
  dias                SMALLINT AS (DATEDIFF(fecha_hasta, fecha_desde)) VIRTUAL,
  monto               DECIMAL(12,2) NOT NULL,
  id_pago_origen      INT UNSIGNED NULL,           -- MORA calculada al registrar ese pago
  estado              ENUM('VIGENTE','ANULADO') NOT NULL DEFAULT 'VIGENTE',
  motivo_anulacion    VARCHAR(300) NULL,
  id_usuario_registro INT UNSIGNED NOT NULL,
  fecha_registro      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  -- un solo cargo MENSUAL vigente por período
  uq_mensual_vigente  INT UNSIGNED AS (IF(tipo = 'MENSUAL' AND estado = 'VIGENTE', id_periodo, NULL)) PERSISTENT,
  UNIQUE KEY uq_cargo_mensual (uq_mensual_vigente),
  KEY ix_cargo_periodo (id_periodo, estado),
  KEY ix_cargo_pago (id_pago_origen),
  CONSTRAINT chk_cargo_monto CHECK (monto >= 0 AND capital_base > 0),
  CONSTRAINT chk_cargo_rango CHECK (
       (tipo = 'MENSUAL' AND fecha_desde IS NULL AND fecha_hasta IS NULL)
    OR (tipo <> 'MENSUAL' AND fecha_desde IS NOT NULL AND fecha_hasta > fecha_desde)),
  CONSTRAINT chk_cargo_mora_pago CHECK (tipo <> 'MORA' OR id_pago_origen IS NOT NULL),
  CONSTRAINT fk_cargo_periodo FOREIGN KEY (id_periodo)          REFERENCES periodo_cobro(id_periodo),
  CONSTRAINT fk_cargo_pago    FOREIGN KEY (id_pago_origen)      REFERENCES pago(id_pago),
  CONSTRAINT fk_cargo_usuario FOREIGN KEY (id_usuario_registro) REFERENCES usuario(id_usuario)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- RN-08: cómo se repartió cada pago. INTERES apunta al cargo que paga.
CREATE TABLE pago_aplicacion (
  id_aplicacion INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  id_pago       INT UNSIGNED NOT NULL,
  concepto      ENUM('INTERES','CAPITAL','EXCEDENTE') NOT NULL,
  id_cargo      INT UNSIGNED NULL,
  monto         DECIMAL(12,2) NOT NULL,
  KEY ix_aplicacion_pago (id_pago, concepto),
  KEY ix_aplicacion_cargo (id_cargo),
  CONSTRAINT chk_aplicacion_monto CHECK (monto > 0),
  CONSTRAINT chk_aplicacion_cargo CHECK ((concepto = 'INTERES') = (id_cargo IS NOT NULL)),
  CONSTRAINT fk_aplicacion_pago  FOREIGN KEY (id_pago)  REFERENCES pago(id_pago),
  CONSTRAINT fk_aplicacion_cargo FOREIGN KEY (id_cargo) REFERENCES cargo_interes(id_cargo)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- =====================================================================
-- MÓDULO 6 · CUENTAS INTERNAS ENTRE FAMILIARES
-- =====================================================================

-- Lo que el titular le debe al socio (deudor = prestamo.id_titular,
-- acreedor = fondeo_socio.id_socio; se obtienen por las FK, no se repiten).
--   INTERES_MENSUAL     RS-02: nace con cada período, pague o no el cliente.
--   DEVOLUCION_CAPITAL  RS-04: el cliente devolvió capital y le toca al socio.
--   CAPITAL_INCOBRABLE  RS-05: el titular declaró que el cliente no pagará.
CREATE TABLE obligacion_socio (
  id_obligacion        INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  id_fondeo            INT UNSIGNED NOT NULL,
  origen               ENUM('INTERES_MENSUAL','DEVOLUCION_CAPITAL','CAPITAL_INCOBRABLE') NOT NULL,
  id_periodo           INT UNSIGNED NULL,          -- INTERES_MENSUAL
  id_aplicacion        INT UNSIGNED NULL,          -- DEVOLUCION_CAPITAL
  capital_base         DECIMAL(12,2) NULL,         -- INTERES_MENSUAL: capital del socio en ese mes (snapshot)
  monto                DECIMAL(12,2) NOT NULL,
  fecha_generacion     DATE NOT NULL,              -- desde cuándo el titular la debe
  estado               ENUM('PENDIENTE','LIQUIDADA','ANULADA') NOT NULL DEFAULT 'PENDIENTE',
  fecha_liquidacion    DATE NULL,
  id_usuario_liquida   INT UNSIGNED NULL,
  motivo_anulacion     VARCHAR(300) NULL,
  fecha_registro       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  -- una sola obligación de interés vigente por socio y período, y un solo cierre por incobrable
  uq_interes_vigente   VARCHAR(30) AS (IF(origen = 'INTERES_MENSUAL' AND estado <> 'ANULADA',
                                          CONCAT(id_fondeo, '-', id_periodo), NULL)) PERSISTENT,
  uq_incobrable_vigente INT UNSIGNED AS (IF(origen = 'CAPITAL_INCOBRABLE' AND estado <> 'ANULADA',
                                          id_fondeo, NULL)) PERSISTENT,
  UNIQUE KEY uq_obligacion_interes (uq_interes_vigente),
  UNIQUE KEY uq_obligacion_incobrable (uq_incobrable_vigente),
  KEY ix_obligacion_fondeo (id_fondeo, estado),
  KEY ix_obligacion_estado (estado, fecha_generacion),
  CONSTRAINT chk_obligacion_monto CHECK (monto > 0),
  CONSTRAINT chk_obligacion_origen CHECK (
       (origen = 'INTERES_MENSUAL'    AND id_periodo IS NOT NULL AND id_aplicacion IS NULL AND capital_base IS NOT NULL)
    OR (origen = 'DEVOLUCION_CAPITAL' AND id_periodo IS NULL AND id_aplicacion IS NOT NULL AND capital_base IS NULL)
    OR (origen = 'CAPITAL_INCOBRABLE' AND id_periodo IS NULL AND id_aplicacion IS NULL AND capital_base IS NULL)),
  CONSTRAINT chk_obligacion_liquidacion CHECK (
       (estado = 'LIQUIDADA') = (fecha_liquidacion IS NOT NULL AND id_usuario_liquida IS NOT NULL)),
  CONSTRAINT chk_obligacion_anulacion CHECK ((estado = 'ANULADA') = (motivo_anulacion IS NOT NULL)),
  CONSTRAINT fk_obligacion_fondeo     FOREIGN KEY (id_fondeo)          REFERENCES fondeo_socio(id_fondeo),
  CONSTRAINT fk_obligacion_periodo    FOREIGN KEY (id_periodo)         REFERENCES periodo_cobro(id_periodo),
  CONSTRAINT fk_obligacion_aplicacion FOREIGN KEY (id_aplicacion)      REFERENCES pago_aplicacion(id_aplicacion),
  CONSTRAINT fk_obligacion_liquida    FOREIGN KEY (id_usuario_liquida) REFERENCES usuario(id_usuario)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- =====================================================================
-- MÓDULO 7 · AUDITORÍA
-- =====================================================================

-- Bitácora inmutable (los triggers impiden UPDATE y DELETE).
CREATE TABLE log_auditoria (
  id_log       BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  id_usuario   INT UNSIGNED NULL,
  accion       VARCHAR(60)  NOT NULL,             -- REGISTRAR_PAGO, ANULAR_PAGO, ...
  entidad      VARCHAR(40)  NOT NULL,             -- prestamo, pago, obligacion_socio ...
  id_entidad   INT UNSIGNED NULL,
  detalle_json LONGTEXT     NULL,
  ip_origen    VARCHAR(45)  NULL,
  fecha_hora   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY ix_log_fecha (fecha_hora),
  KEY ix_log_entidad (entidad, id_entidad),
  KEY ix_log_usuario (id_usuario, fecha_hora),
  CONSTRAINT chk_log_json CHECK (detalle_json IS NULL OR JSON_VALID(detalle_json)),
  CONSTRAINT fk_log_usuario FOREIGN KEY (id_usuario) REFERENCES usuario(id_usuario)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- =====================================================================
-- 3. FUNCIONES
-- =====================================================================
-- Los saldos NO se guardan en columnas: se calculan siempre desde los
-- movimientos (pagos, cargos, obligaciones). Así nunca se desincronizan.
DELIMITER $$

CREATE FUNCTION fn_param_decimal(p_clave VARCHAR(60)) RETURNS DECIMAL(12,4)
READS SQL DATA
BEGIN
  RETURN (SELECT CAST(valor AS DECIMAL(12,4)) FROM parametro_sistema WHERE clave = p_clave);
END$$

CREATE FUNCTION fn_es_admin(p_id_usuario INT UNSIGNED) RETURNS BOOLEAN
READS SQL DATA
BEGIN
  RETURN EXISTS (SELECT 1 FROM usuario u JOIN rol r ON r.id_rol = u.id_rol
                  WHERE u.id_usuario = p_id_usuario AND u.activo AND r.codigo = 'ADMINISTRADOR');
END$$

-- Puede registrar pagos, cambiar fechas o declarar incobrable: el titular o el administrador.
CREATE FUNCTION fn_puede_operar(p_id_usuario INT UNSIGNED, p_id_prestamo INT UNSIGNED) RETURNS BOOLEAN
READS SQL DATA
BEGIN
  RETURN fn_es_admin(p_id_usuario)
      OR EXISTS (SELECT 1 FROM prestamo p JOIN usuario u ON u.id_usuario = p.id_titular
                  WHERE p.id_prestamo = p_id_prestamo AND p.id_titular = p_id_usuario AND u.activo);
END$$

-- Próximo vencimiento: mismo día pactado del mes siguiente; si el mes es más corto, su último día.
CREATE FUNCTION fn_siguiente_vencimiento(p_fecha DATE, p_dia TINYINT UNSIGNED) RETURNS DATE
DETERMINISTIC
BEGIN
  DECLARE v_mes DATE DEFAULT DATE_ADD(DATE_SUB(p_fecha, INTERVAL DAYOFMONTH(p_fecha) - 1 DAY), INTERVAL 1 MONTH);
  RETURN LEAST(LAST_DAY(v_mes), DATE_ADD(v_mes, INTERVAL p_dia - 1 DAY));
END$$

CREATE FUNCTION fn_estado_codigo(p_id_prestamo INT UNSIGNED) RETURNS VARCHAR(20)
READS SQL DATA
BEGIN
  RETURN (SELECT e.codigo FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
           WHERE p.id_prestamo = p_id_prestamo);
END$$

CREATE FUNCTION fn_id_estado(p_codigo VARCHAR(20)) RETURNS TINYINT UNSIGNED
READS SQL DATA
BEGIN
  RETURN (SELECT id_estado FROM estado_prestamo WHERE codigo = p_codigo);
END$$

-- RN-01: capital pendiente = capital entregado − capital devuelto en pagos vigentes.
CREATE FUNCTION fn_capital_pendiente(p_id_prestamo INT UNSIGNED) RETURNS DECIMAL(12,2)
READS SQL DATA
BEGIN
  RETURN (SELECT p.capital_total - COALESCE((
            SELECT SUM(a.monto) FROM pago pg JOIN pago_aplicacion a ON a.id_pago = pg.id_pago
             WHERE pg.id_prestamo = p.id_prestamo AND pg.estado = 'VIGENTE' AND a.concepto = 'CAPITAL'), 0)
            FROM prestamo p WHERE p.id_prestamo = p_id_prestamo);
END$$

-- Capital que el socio todavía tiene dentro del préstamo (aún no se le reconoce como devuelto).
CREATE FUNCTION fn_saldo_socio(p_id_fondeo INT UNSIGNED) RETURNS DECIMAL(12,2)
READS SQL DATA
BEGIN
  RETURN (SELECT f.capital_aportado - COALESCE((
            SELECT SUM(o.monto) FROM obligacion_socio o
             WHERE o.id_fondeo = f.id_fondeo AND o.estado <> 'ANULADA'
               AND o.origen IN ('DEVOLUCION_CAPITAL','CAPITAL_INCOBRABLE')), 0)
            FROM fondeo_socio f WHERE f.id_fondeo = p_id_fondeo);
END$$

-- Lo que falta pagar de un cargo de interés.
CREATE FUNCTION fn_saldo_cargo(p_id_cargo INT UNSIGNED) RETURNS DECIMAL(12,2)
READS SQL DATA
BEGIN
  RETURN (SELECT IF(c.estado = 'ANULADO', 0, c.monto - COALESCE((
            SELECT SUM(a.monto) FROM pago_aplicacion a JOIN pago pg ON pg.id_pago = a.id_pago
             WHERE a.id_cargo = c.id_cargo AND pg.estado = 'VIGENTE'), 0))
            FROM cargo_interes c WHERE c.id_cargo = p_id_cargo);
END$$

-- RN-04: interés generado y aún no pagado (mensual + mora + días extra).
CREATE FUNCTION fn_interes_pendiente(p_id_prestamo INT UNSIGNED) RETURNS DECIMAL(12,2)
READS SQL DATA
BEGIN
  RETURN COALESCE((SELECT SUM(fn_saldo_cargo(c.id_cargo))
                     FROM cargo_interes c JOIN periodo_cobro pc ON pc.id_periodo = c.id_periodo
                    WHERE pc.id_prestamo = p_id_prestamo AND c.estado = 'VIGENTE'), 0);
END$$

-- Período más antiguo vencido antes de p_fecha que todavía tiene interés por pagar.
CREATE FUNCTION fn_periodo_atrasado(p_id_prestamo INT UNSIGNED, p_fecha DATE) RETURNS INT UNSIGNED
READS SQL DATA
BEGIN
  RETURN (SELECT pc.id_periodo FROM periodo_cobro pc
           WHERE pc.id_prestamo = p_id_prestamo AND pc.fecha_vencimiento < p_fecha
             AND EXISTS (SELECT 1 FROM cargo_interes c
                          WHERE c.id_periodo = pc.id_periodo AND c.estado = 'VIGENTE'
                            AND fn_saldo_cargo(c.id_cargo) > 0)
           ORDER BY pc.numero LIMIT 1);
END$$

-- RN-03: día desde el que corre la mora (vencimiento atrasado o la última mora ya cobrada).
CREATE FUNCTION fn_mora_desde(p_id_prestamo INT UNSIGNED, p_fecha DATE) RETURNS DATE
READS SQL DATA
BEGIN
  DECLARE v_periodo INT UNSIGNED DEFAULT fn_periodo_atrasado(p_id_prestamo, p_fecha);
  DECLARE v_venc DATE;
  DECLARE v_ultima DATE;
  IF v_periodo IS NULL THEN
    RETURN NULL;
  END IF;
  SET v_venc = (SELECT fecha_vencimiento FROM periodo_cobro WHERE id_periodo = v_periodo);
  SET v_ultima = (SELECT MAX(c.fecha_hasta) FROM cargo_interes c
                    JOIN periodo_cobro pc ON pc.id_periodo = c.id_periodo
                   WHERE pc.id_prestamo = p_id_prestamo AND c.tipo = 'MORA' AND c.estado = 'VIGENTE');
  RETURN GREATEST(v_venc, COALESCE(v_ultima, v_venc));
END$$

-- RN-03 (v2.1, decisión de la familia): la mora de un mes atrasado corre como máximo hasta la
-- siguiente fecha de cobro. Después solo se acumulan los intereses normales de los meses nuevos.
CREATE FUNCTION fn_mora_hasta(p_id_prestamo INT UNSIGNED, p_fecha DATE) RETURNS DATE
READS SQL DATA
BEGIN
  DECLARE v_periodo INT UNSIGNED DEFAULT fn_periodo_atrasado(p_id_prestamo, p_fecha);
  DECLARE v_num SMALLINT UNSIGNED;
  DECLARE v_venc DATE;
  DECLARE v_tope DATE;
  IF v_periodo IS NULL THEN
    RETURN NULL;
  END IF;
  SELECT numero, fecha_vencimiento INTO v_num, v_venc FROM periodo_cobro WHERE id_periodo = v_periodo;
  SET v_tope = (SELECT fecha_vencimiento FROM periodo_cobro
                 WHERE id_prestamo = p_id_prestamo AND numero = v_num + 1);
  IF v_tope IS NULL THEN
    SET v_tope = fn_siguiente_vencimiento(v_venc, (SELECT dia_cobro FROM prestamo WHERE id_prestamo = p_id_prestamo));
  END IF;
  RETURN LEAST(p_fecha, v_tope);
END$$

-- Mora que se cobraría si el cliente pagara en p_fecha (para pantallas y reportes).
CREATE FUNCTION fn_mora_proyectada(p_id_prestamo INT UNSIGNED, p_fecha DATE) RETURNS DECIMAL(12,2)
READS SQL DATA
BEGIN
  DECLARE v_desde DATE;
  DECLARE v_hasta DATE;
  IF NOT (SELECT e.genera_intereses FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
           WHERE p.id_prestamo = p_id_prestamo) THEN
    RETURN 0;
  END IF;
  SET v_desde = fn_mora_desde(p_id_prestamo, p_fecha);
  SET v_hasta = fn_mora_hasta(p_id_prestamo, p_fecha);
  IF v_desde IS NULL OR v_hasta IS NULL OR v_hasta <= v_desde THEN
    RETURN 0;
  END IF;
  RETURN ROUND(fn_capital_pendiente(p_id_prestamo)
               * (SELECT tasa_cliente FROM prestamo WHERE id_prestamo = p_id_prestamo)
               / fn_param_decimal('DIAS_MES') * DATEDIFF(v_hasta, v_desde), 2);
END$$

-- =====================================================================
-- 4. TRIGGERS (protegen las reglas aunque alguien escriba directo en la BD)
-- =====================================================================
-- Las tablas de movimientos solo se escriben desde los procedimientos
-- (sección 6), que encienden @sp_activo = 1 mientras trabajan.

-- ---------------------------------------------------------------------
-- PRÉSTAMO
-- ---------------------------------------------------------------------
CREATE TRIGGER trg_prestamo_bi BEFORE INSERT ON prestamo
FOR EACH ROW
BEGIN
  DECLARE v_msg VARCHAR(200);
  IF NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = NEW.id_titular AND activo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El titular del préstamo debe ser un usuario activo.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM cliente WHERE id_cliente = NEW.id_cliente AND activo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El cliente no existe o está inactivo.';
  END IF;
  -- v2.1: el primer mes no puede durar más de MAX_DIAS_PRIMER_COBRO días (se cobra un solo mes de interés)
  IF DATEDIFF(NEW.fecha_primer_cobro, NEW.fecha_desembolso) > COALESCE(fn_param_decimal('MAX_DIAS_PRIMER_COBRO'), 45) THEN
    SET v_msg = CONCAT('El primer cobro debe ser como máximo ',
                       CAST(COALESCE(fn_param_decimal('MAX_DIAS_PRIMER_COBRO'), 45) AS UNSIGNED),
                       ' días después del desembolso.');
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;
  SET NEW.id_estado = fn_id_estado('ACTIVO');
  IF NEW.dia_cobro IS NULL OR NEW.dia_cobro = 0 THEN
    SET NEW.dia_cobro = DAYOFMONTH(NEW.fecha_primer_cobro);
  END IF;
END$$

CREATE TRIGGER trg_prestamo_ai AFTER INSERT ON prestamo
FOR EACH ROW
BEGIN
  INSERT INTO historial_estado_prestamo (id_prestamo, id_estado_anterior, id_estado_nuevo, motivo, id_usuario)
  VALUES (NEW.id_prestamo, NULL, NEW.id_estado, 'Préstamo registrado', NEW.id_usuario_registro);
END$$

CREATE TRIGGER trg_prestamo_bu BEFORE UPDATE ON prestamo
FOR EACH ROW
BEGIN
  DECLARE v_tiene_periodos BOOLEAN DEFAULT EXISTS (SELECT 1 FROM periodo_cobro WHERE id_prestamo = OLD.id_prestamo);
  DECLARE v_ant VARCHAR(20);
  DECLARE v_nue VARCHAR(20);

  IF NEW.id_cliente <> OLD.id_cliente OR NEW.id_titular <> OLD.id_titular
     OR NEW.id_usuario_registro <> OLD.id_usuario_registro OR NEW.fecha_registro <> OLD.fecha_registro THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No se puede cambiar el cliente ni el titular de un préstamo.';
  END IF;
  IF v_tiene_periodos AND (NEW.capital_total <> OLD.capital_total OR NEW.tasa_cliente <> OLD.tasa_cliente
       OR NEW.fecha_desembolso <> OLD.fecha_desembolso OR NEW.fecha_primer_cobro <> OLD.fecha_primer_cobro) THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'El préstamo ya generó intereses: el capital, la tasa y las fechas iniciales no se pueden cambiar.';
  END IF;
  IF NEW.dia_cobro <> OLD.dia_cobro AND v_tiene_periodos AND COALESCE(@sp_activo, 0) <> 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'RN-02: la fecha de cobro se cambia con sp_cambiar_fecha_cobro.';
  END IF;
  IF NEW.fecha_primer_cobro <> OLD.fecha_primer_cobro AND NOT v_tiene_periodos THEN
    SET NEW.dia_cobro = DAYOFMONTH(NEW.fecha_primer_cobro);
  END IF;

  IF NEW.id_estado <> OLD.id_estado THEN
    IF COALESCE(@sp_activo, 0) <> 1 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El estado del préstamo solo lo cambian los procedimientos del sistema.';
    END IF;
    SELECT codigo INTO v_ant FROM estado_prestamo WHERE id_estado = OLD.id_estado;
    SELECT codigo INTO v_nue FROM estado_prestamo WHERE id_estado = NEW.id_estado;
    IF NOT ((v_ant = 'ACTIVO'     AND v_nue IN ('TERMINADO','INCOBRABLE','ANULADO'))
         OR (v_ant = 'INCOBRABLE' AND v_nue = 'TERMINADO')
         OR (v_ant = 'TERMINADO'  AND v_nue IN ('ACTIVO','INCOBRABLE'))) THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cambio de estado del préstamo no permitido.';
    END IF;
  END IF;
END$$

CREATE TRIGGER trg_prestamo_bd BEFORE DELETE ON prestamo
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los préstamos no se eliminan: use sp_anular_prestamo.';
END$$

-- ---------------------------------------------------------------------
-- FONDEO DEL SOCIO (RS-01, RS-06)
-- ---------------------------------------------------------------------
CREATE TRIGGER trg_fondeo_bi BEFORE INSERT ON fondeo_socio
FOR EACH ROW
BEGIN
  DECLARE v_titular INT UNSIGNED;
  DECLARE v_capital DECIMAL(12,2);
  DECLARE v_tasa DECIMAL(6,4);
  SELECT id_titular, capital_total, tasa_cliente INTO v_titular, v_capital, v_tasa
    FROM prestamo WHERE id_prestamo = NEW.id_prestamo;

  IF EXISTS (SELECT 1 FROM periodo_cobro WHERE id_prestamo = NEW.id_prestamo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los socios se registran al crear el préstamo, antes de que genere intereses.';
  END IF;
  IF NEW.id_socio = v_titular THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'RS-01: el titular no puede ser socio de su propio préstamo.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = NEW.id_socio AND activo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El socio debe ser un usuario activo.';
  END IF;
  IF NEW.tasa_socio IS NULL THEN
    SET NEW.tasa_socio = (SELECT tasa_default FROM usuario WHERE id_usuario = NEW.id_socio);
  END IF;
  IF NEW.tasa_socio > v_tasa THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'RS-06: la tasa del socio no puede ser mayor que la tasa del cliente.';
  END IF;
  IF COALESCE((SELECT SUM(capital_aportado) FROM fondeo_socio WHERE id_prestamo = NEW.id_prestamo), 0)
     + NEW.capital_aportado > v_capital THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La suma de los aportes de los socios supera el capital del préstamo.';
  END IF;
END$$

CREATE TRIGGER trg_fondeo_bu BEFORE UPDATE ON fondeo_socio
FOR EACH ROW
BEGIN
  IF EXISTS (SELECT 1 FROM periodo_cobro WHERE id_prestamo = OLD.id_prestamo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El préstamo ya generó intereses: el fondeo no se puede modificar.';
  END IF;
  IF NEW.id_prestamo <> OLD.id_prestamo OR NEW.id_socio <> OLD.id_socio THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Para cambiar de socio elimine el fondeo y regístrelo de nuevo.';
  END IF;
  IF NEW.tasa_socio > (SELECT tasa_cliente FROM prestamo WHERE id_prestamo = NEW.id_prestamo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'RS-06: la tasa del socio no puede ser mayor que la tasa del cliente.';
  END IF;
  IF (SELECT SUM(capital_aportado) FROM fondeo_socio WHERE id_prestamo = NEW.id_prestamo AND id_fondeo <> OLD.id_fondeo)
     + NEW.capital_aportado > (SELECT capital_total FROM prestamo WHERE id_prestamo = NEW.id_prestamo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La suma de los aportes de los socios supera el capital del préstamo.';
  END IF;
END$$

CREATE TRIGGER trg_fondeo_bd BEFORE DELETE ON fondeo_socio
FOR EACH ROW
BEGIN
  IF EXISTS (SELECT 1 FROM periodo_cobro WHERE id_prestamo = OLD.id_prestamo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El préstamo ya generó intereses: el fondeo no se puede eliminar.';
  END IF;
END$$

-- ---------------------------------------------------------------------
-- PERÍODOS
-- ---------------------------------------------------------------------
CREATE TRIGGER trg_periodo_bi BEFORE INSERT ON periodo_cobro
FOR EACH ROW
BEGIN
  IF COALESCE(@sp_activo, 0) <> 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los períodos los genera sp_devengar_intereses.';
  END IF;
END$$

CREATE TRIGGER trg_periodo_bu BEFORE UPDATE ON periodo_cobro
FOR EACH ROW
BEGIN
  IF COALESCE(@sp_activo, 0) <> 1 OR NEW.id_prestamo <> OLD.id_prestamo OR NEW.numero <> OLD.numero
     OR NEW.fecha_inicio <> OLD.fecha_inicio OR NEW.fecha_vencimiento < OLD.fecha_vencimiento THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'RN-02: el vencimiento solo se mueve hacia adelante con sp_cambiar_fecha_cobro.';
  END IF;
END$$

CREATE TRIGGER trg_periodo_bd BEFORE DELETE ON periodo_cobro
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los períodos no se eliminan.';
END$$

-- ---------------------------------------------------------------------
-- PAGOS: solo se anulan, nunca se modifican ni se borran (RF-28)
-- ---------------------------------------------------------------------
CREATE TRIGGER trg_pago_bi BEFORE INSERT ON pago
FOR EACH ROW
BEGIN
  IF COALESCE(@sp_activo, 0) <> 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los pagos se registran con sp_registrar_pago.';
  END IF;
END$$

CREATE TRIGGER trg_pago_bu BEFORE UPDATE ON pago
FOR EACH ROW
BEGIN
  IF COALESCE(@sp_activo, 0) <> 1 OR OLD.estado <> 'VIGENTE' OR NEW.estado <> 'ANULADO'
     OR NEW.id_prestamo <> OLD.id_prestamo OR NEW.fecha_pago <> OLD.fecha_pago
     OR NEW.monto_recibido <> OLD.monto_recibido OR NEW.id_usuario_registro <> OLD.id_usuario_registro THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Un pago no se modifica: solo se anula con sp_anular_pago.';
  END IF;
END$$

CREATE TRIGGER trg_pago_bd BEFORE DELETE ON pago
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los pagos no se eliminan: use sp_anular_pago.';
END$$

CREATE TRIGGER trg_aplicacion_bi BEFORE INSERT ON pago_aplicacion
FOR EACH ROW
BEGIN
  IF COALESCE(@sp_activo, 0) <> 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El desglose del pago lo calcula sp_registrar_pago.';
  END IF;
END$$

CREATE TRIGGER trg_aplicacion_bu BEFORE UPDATE ON pago_aplicacion
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El desglose de un pago es inmutable.';
END$$

CREATE TRIGGER trg_aplicacion_bd BEFORE DELETE ON pago_aplicacion
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El desglose de un pago es inmutable.';
END$$

-- ---------------------------------------------------------------------
-- CARGOS DE INTERÉS: solo se anulan
-- ---------------------------------------------------------------------
CREATE TRIGGER trg_cargo_bi BEFORE INSERT ON cargo_interes
FOR EACH ROW
BEGIN
  IF COALESCE(@sp_activo, 0) <> 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los intereses los calcula el sistema (sp_devengar_intereses / sp_registrar_pago).';
  END IF;
END$$

CREATE TRIGGER trg_cargo_bu BEFORE UPDATE ON cargo_interes
FOR EACH ROW
BEGIN
  IF COALESCE(@sp_activo, 0) <> 1 OR OLD.estado <> 'VIGENTE' OR NEW.estado <> 'ANULADO'
     OR NEW.monto <> OLD.monto OR NEW.capital_base <> OLD.capital_base OR NEW.tasa_mensual <> OLD.tasa_mensual
     OR NEW.id_periodo <> OLD.id_periodo OR NEW.tipo <> OLD.tipo THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Un cargo de interés no se modifica: solo se anula.';
  END IF;
END$$

CREATE TRIGGER trg_cargo_bd BEFORE DELETE ON cargo_interes
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los cargos de interés no se eliminan.';
END$$

-- ---------------------------------------------------------------------
-- OBLIGACIONES ENTRE FAMILIARES
-- ---------------------------------------------------------------------
CREATE TRIGGER trg_obligacion_bi BEFORE INSERT ON obligacion_socio
FOR EACH ROW
BEGIN
  IF COALESCE(@sp_activo, 0) <> 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Las deudas entre familiares las genera el sistema.';
  END IF;
END$$

CREATE TRIGGER trg_obligacion_bu BEFORE UPDATE ON obligacion_socio
FOR EACH ROW
BEGIN
  IF COALESCE(@sp_activo, 0) <> 1 OR OLD.estado <> 'PENDIENTE' OR NEW.estado = 'PENDIENTE'
     OR NEW.monto <> OLD.monto OR NEW.id_fondeo <> OLD.id_fondeo OR NEW.origen <> OLD.origen
     OR NEW.fecha_generacion <> OLD.fecha_generacion THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Una deuda entre familiares solo pasa de PENDIENTE a LIQUIDADA o ANULADA.';
  END IF;
END$$

CREATE TRIGGER trg_obligacion_bd BEFORE DELETE ON obligacion_socio
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Las deudas entre familiares no se eliminan.';
END$$

-- ---------------------------------------------------------------------
-- HISTORIAL Y BITÁCORA: inmutables
-- ---------------------------------------------------------------------
CREATE TRIGGER trg_historial_bu BEFORE UPDATE ON historial_estado_prestamo
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El historial de estados es inmutable.';
END$$

CREATE TRIGGER trg_historial_bd BEFORE DELETE ON historial_estado_prestamo
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El historial de estados es inmutable.';
END$$

CREATE TRIGGER trg_log_bu BEFORE UPDATE ON log_auditoria
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La bitácora de auditoría es inmutable.';
END$$

CREATE TRIGGER trg_log_bd BEFORE DELETE ON log_auditoria
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La bitácora de auditoría es inmutable.';
END$$

DELIMITER ;

-- =====================================================================
-- 5. VISTAS (saldos y reportes calculados en tiempo real)
-- =====================================================================

-- Capital del socio dentro de cada préstamo y lo que el titular le debe.
CREATE OR REPLACE VIEW v_fondeo_saldo AS
SELECT f.id_fondeo,
       f.id_prestamo,
       f.id_socio,
       u.codigo                                       AS socio_codigo,
       CONCAT(u.nombres, ' ', u.apellidos)            AS socio_nombre,
       f.capital_aportado,
       f.tasa_socio,
       fn_saldo_socio(f.id_fondeo)                    AS capital_en_prestamo,
       f.capital_aportado - fn_saldo_socio(f.id_fondeo) AS capital_reconocido,
       COALESCE((SELECT SUM(o.monto) FROM obligacion_socio o
                  WHERE o.id_fondeo = f.id_fondeo AND o.origen = 'INTERES_MENSUAL' AND o.estado <> 'ANULADA'), 0)
                                                      AS interes_ganado,
       COALESCE((SELECT SUM(o.monto) FROM obligacion_socio o
                  WHERE o.id_fondeo = f.id_fondeo AND o.estado = 'PENDIENTE'), 0)
                                                      AS pendiente_de_cobrar_al_titular,
       COALESCE((SELECT SUM(o.monto) FROM obligacion_socio o
                  WHERE o.id_fondeo = f.id_fondeo AND o.estado = 'LIQUIDADA'), 0)
                                                      AS cobrado_al_titular
  FROM fondeo_socio f
  JOIN usuario u ON u.id_usuario = f.id_socio;

-- Vista principal del préstamo.
CREATE OR REPLACE VIEW v_prestamo_resumen AS
SELECT x.*,
       x.interes_pendiente + x.mora_proyectada                        AS total_para_ponerse_al_dia,
       x.capital_pendiente + x.interes_pendiente + x.mora_proyectada  AS total_para_cancelar
  FROM (
SELECT p.id_prestamo,
       p.id_cliente,
       COALESCE(c.apodo, CONCAT(c.nombres, ' ', COALESCE(c.apellidos, ''))) AS cliente,
       p.id_titular,
       t.codigo                                         AS titular_codigo,
       CONCAT(t.nombres, ' ', t.apellidos)              AS titular_nombre,
       e.codigo                                         AS estado,
       p.capital_total,
       p.tasa_cliente,
       p.fecha_desembolso,
       COALESCE((SELECT SUM(f.capital_aportado) FROM fondeo_socio f WHERE f.id_prestamo = p.id_prestamo), 0)
                                                        AS capital_socios,
       p.capital_total - COALESCE((SELECT SUM(f.capital_aportado) FROM fondeo_socio f WHERE f.id_prestamo = p.id_prestamo), 0)
                                                        AS capital_propio_titular,
       p.capital_total - fn_capital_pendiente(p.id_prestamo) AS capital_pagado,
       fn_capital_pendiente(p.id_prestamo)              AS capital_pendiente,
       COALESCE((SELECT SUM(ci.monto) FROM cargo_interes ci JOIN periodo_cobro pc ON pc.id_periodo = ci.id_periodo
                  WHERE pc.id_prestamo = p.id_prestamo AND ci.estado = 'VIGENTE'), 0) AS interes_generado,
       COALESCE((SELECT SUM(a.monto) FROM pago pg JOIN pago_aplicacion a ON a.id_pago = pg.id_pago
                  WHERE pg.id_prestamo = p.id_prestamo AND pg.estado = 'VIGENTE' AND a.concepto = 'INTERES'), 0)
                                                        AS interes_pagado,
       fn_interes_pendiente(p.id_prestamo)              AS interes_pendiente,
       fn_mora_proyectada(p.id_prestamo, CURDATE())     AS mora_proyectada,
       IF(e.genera_intereses, COALESCE(
         (SELECT MIN(pc.fecha_vencimiento) FROM periodo_cobro pc
           WHERE pc.id_prestamo = p.id_prestamo
             AND EXISTS (SELECT 1 FROM cargo_interes ci WHERE ci.id_periodo = pc.id_periodo
                            AND ci.estado = 'VIGENTE' AND fn_saldo_cargo(ci.id_cargo) > 0)),
         IF(EXISTS (SELECT 1 FROM periodo_cobro pc WHERE pc.id_prestamo = p.id_prestamo),
            fn_siguiente_vencimiento((SELECT MAX(pc.fecha_vencimiento) FROM periodo_cobro pc
                                       WHERE pc.id_prestamo = p.id_prestamo), p.dia_cobro),
            p.fecha_primer_cobro)), NULL)               AS fecha_proximo_cobro,
       IF(e.genera_intereses,
          COALESCE(DATEDIFF(CURDATE(), (SELECT pc.fecha_vencimiento FROM periodo_cobro pc
                                         WHERE pc.id_periodo = fn_periodo_atrasado(p.id_prestamo, CURDATE()))), 0),
          0)                                            AS dias_atraso,
       (SELECT COUNT(*) FROM periodo_cobro pc WHERE pc.id_prestamo = p.id_prestamo) AS periodos_generados
  FROM prestamo p
  JOIN cliente c         ON c.id_cliente = p.id_cliente
  JOIN usuario t         ON t.id_usuario = p.id_titular
  JOIN estado_prestamo e ON e.id_estado  = p.id_estado
) x;

-- Quién participa en cada préstamo (para filtrar lo que ve cada familiar).
CREATE OR REPLACE VIEW v_participante_prestamo AS
SELECT p.id_prestamo, p.id_titular AS id_usuario, 'TITULAR' AS rol_en_prestamo,
       p.capital_total - COALESCE((SELECT SUM(f.capital_aportado) FROM fondeo_socio f WHERE f.id_prestamo = p.id_prestamo), 0)
                     AS capital_aportado,
       p.tasa_cliente AS tasa
  FROM prestamo p
UNION ALL
SELECT f.id_prestamo, f.id_socio, 'SOCIO', f.capital_aportado, f.tasa_socio
  FROM fondeo_socio f;

-- Cada deuda entre familiares con su deudor (titular) y acreedor (socio).
CREATE OR REPLACE VIEW v_obligacion_detalle AS
SELECT o.id_obligacion,
       f.id_prestamo,
       COALESCE(c.apodo, CONCAT(c.nombres, ' ', COALESCE(c.apellidos, ''))) AS cliente,
       p.id_titular                    AS id_deudor,
       d.codigo                        AS deudor_codigo,
       f.id_socio                      AS id_acreedor,
       a.codigo                        AS acreedor_codigo,
       o.origen,
       pc.numero                       AS numero_periodo,
       o.capital_base,
       f.tasa_socio,
       o.monto,
       o.fecha_generacion,
       o.estado,
       o.fecha_liquidacion
  FROM obligacion_socio o
  JOIN fondeo_socio f      ON f.id_fondeo   = o.id_fondeo
  JOIN prestamo p          ON p.id_prestamo = f.id_prestamo
  JOIN cliente c           ON c.id_cliente  = p.id_cliente
  JOIN usuario d           ON d.id_usuario  = p.id_titular
  JOIN usuario a           ON a.id_usuario  = f.id_socio
  LEFT JOIN periodo_cobro pc ON pc.id_periodo = o.id_periodo;

-- Saldo pendiente entre cada par de familiares.
CREATE OR REPLACE VIEW v_cuenta_entre_familiares AS
SELECT id_deudor, deudor_codigo, id_acreedor, acreedor_codigo,
       SUM(IF(origen = 'INTERES_MENSUAL', monto, 0))  AS interes_pendiente,
       SUM(IF(origen <> 'INTERES_MENSUAL', monto, 0)) AS capital_pendiente,
       SUM(monto)                                      AS total_pendiente,
       MIN(fecha_generacion)                           AS deuda_mas_antigua
  FROM v_obligacion_detalle
 WHERE estado = 'PENDIENTE'
 GROUP BY id_deudor, deudor_codigo, id_acreedor, acreedor_codigo;

-- Historial de pagos con su desglose (RN-08).
CREATE OR REPLACE VIEW v_historial_pagos AS
SELECT pg.id_pago,
       pg.id_prestamo,
       pg.fecha_pago,
       pg.monto_recibido,
       COALESCE(SUM(IF(a.concepto = 'INTERES',   a.monto, 0)), 0) AS aplicado_interes,
       COALESCE(SUM(IF(a.concepto = 'CAPITAL',   a.monto, 0)), 0) AS aplicado_capital,
       COALESCE(SUM(IF(a.concepto = 'EXCEDENTE', a.monto, 0)), 0) AS excedente,
       pg.estado,
       pg.motivo_anulacion,
       u.codigo AS registrado_por,
       pg.fecha_registro
  FROM pago pg
  JOIN usuario u ON u.id_usuario = pg.id_usuario_registro
  LEFT JOIN pago_aplicacion a ON a.id_pago = pg.id_pago
 GROUP BY pg.id_pago, pg.id_prestamo, pg.fecha_pago, pg.monto_recibido, pg.estado,
          pg.motivo_anulacion, u.codigo, pg.fecha_registro;

-- Agenda: préstamos con interés por cobrar, del más urgente al menos urgente.
CREATE OR REPLACE VIEW v_agenda_cobros AS
SELECT id_prestamo, cliente, titular_codigo, id_titular, fecha_proximo_cobro, dias_atraso,
       capital_pendiente, interes_pendiente, mora_proyectada, total_para_ponerse_al_dia,
       ROUND(capital_pendiente * tasa_cliente, 2) AS interes_mes_siguiente
  FROM v_prestamo_resumen
 WHERE estado = 'ACTIVO';

-- RF-36: cartera morosa.
CREATE OR REPLACE VIEW v_cartera_morosa AS
SELECT * FROM v_agenda_cobros WHERE dias_atraso > 0;

-- Resumen de cada familiar: lo que tiene prestado, lo que ganó y lo que se deben entre ellos.
CREATE OR REPLACE VIEW v_resumen_usuario AS
SELECT u.id_usuario,
       u.codigo,
       CONCAT(u.nombres, ' ', u.apellidos) AS nombre,
       (SELECT COUNT(*) FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
         WHERE p.id_titular = u.id_usuario AND e.codigo = 'ACTIVO')                     AS prestamos_activos_titular,
       (SELECT COUNT(*) FROM fondeo_socio f JOIN prestamo p ON p.id_prestamo = f.id_prestamo
          JOIN estado_prestamo e ON e.id_estado = p.id_estado
         WHERE f.id_socio = u.id_usuario AND e.codigo = 'ACTIVO')                       AS prestamos_activos_socio,
       -- capital propio que el titular aún no recupera (lo que arriesga)
       COALESCE((SELECT SUM(GREATEST(fn_capital_pendiente(p.id_prestamo)
                     - COALESCE((SELECT SUM(fn_saldo_socio(f.id_fondeo)) FROM fondeo_socio f
                                  WHERE f.id_prestamo = p.id_prestamo), 0), 0))
                   FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
                  WHERE p.id_titular = u.id_usuario AND e.codigo IN ('ACTIVO','INCOBRABLE')), 0)
                                                                                         AS capital_propio_en_calle,
       COALESCE((SELECT SUM(fn_saldo_socio(f.id_fondeo)) FROM fondeo_socio f
                   JOIN prestamo p ON p.id_prestamo = f.id_prestamo
                   JOIN estado_prestamo e ON e.id_estado = p.id_estado
                  WHERE f.id_socio = u.id_usuario AND e.codigo = 'ACTIVO'), 0)           AS capital_en_prestamos_de_otros,
       COALESCE((SELECT SUM(a.monto) FROM prestamo p JOIN pago pg ON pg.id_prestamo = p.id_prestamo
                   JOIN pago_aplicacion a ON a.id_pago = pg.id_pago
                  WHERE p.id_titular = u.id_usuario AND pg.estado = 'VIGENTE' AND a.concepto = 'INTERES'), 0)
                                                                                         AS interes_cobrado_a_clientes,
       COALESCE((SELECT SUM(o.monto) FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
                   JOIN prestamo p ON p.id_prestamo = f.id_prestamo
                  WHERE p.id_titular = u.id_usuario AND o.origen = 'INTERES_MENSUAL' AND o.estado <> 'ANULADA'), 0)
                                                                                         AS interes_que_paga_a_socios,
       COALESCE((SELECT SUM(o.monto) FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
                  WHERE f.id_socio = u.id_usuario AND o.origen = 'INTERES_MENSUAL' AND o.estado <> 'ANULADA'), 0)
                                                                                         AS interes_ganado_como_socio,
       COALESCE((SELECT SUM(o.monto) FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
                  WHERE f.id_socio = u.id_usuario AND o.estado = 'PENDIENTE'), 0)        AS por_cobrar_a_familia,
       COALESCE((SELECT SUM(o.monto) FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
                   JOIN prestamo p ON p.id_prestamo = f.id_prestamo
                  WHERE p.id_titular = u.id_usuario AND o.estado = 'PENDIENTE'), 0)      AS por_pagar_a_familia
  FROM usuario u;

-- Ganancia neta = interés cobrado a clientes − interés que paga a socios + interés ganado como socio.
CREATE OR REPLACE VIEW v_dashboard_usuario AS
SELECT r.*,
       r.interes_cobrado_a_clientes - r.interes_que_paga_a_socios + r.interes_ganado_como_socio AS ganancia_neta,
       (SELECT COUNT(*) FROM v_cartera_morosa m WHERE m.id_titular = r.id_usuario)            AS prestamos_atrasados
  FROM v_resumen_usuario r;

-- RF-30: consolidado para el administrador.
CREATE OR REPLACE VIEW v_dashboard_global AS
SELECT SUM(estado = 'ACTIVO')                                AS prestamos_activos,
       SUM(estado = 'TERMINADO')                             AS prestamos_terminados,
       SUM(estado = 'INCOBRABLE')                            AS prestamos_incobrables,
       SUM(IF(estado = 'ACTIVO', capital_pendiente, 0))      AS capital_en_calle,
       SUM(IF(estado = 'ACTIVO', interes_pendiente, 0))      AS interes_por_cobrar,
       SUM(IF(estado = 'ACTIVO', mora_proyectada, 0))        AS mora_por_cobrar,
       SUM(IF(estado = 'INCOBRABLE', capital_pendiente, 0))  AS capital_perdido,
       SUM(interes_pagado)                                   AS interes_cobrado_total,
       SUM(estado = 'ACTIVO' AND dias_atraso > 0)            AS prestamos_atrasados
  FROM v_prestamo_resumen;

-- =====================================================================
-- 6. PROCEDIMIENTOS
-- =====================================================================
-- Los procedimientos públicos (sp_*) abren su propia transacción: el backend
-- los llama fuera de una transacción propia. Los internos (spi_*) trabajan
-- dentro de la transacción del procedimiento que los llama.
DELIMITER $$

-- ---------------------------------------------------------------------
-- A. INTERNOS
-- ---------------------------------------------------------------------
CREATE PROCEDURE spi_auditoria(IN p_id_usuario INT UNSIGNED, IN p_accion VARCHAR(60),
                               IN p_entidad VARCHAR(40), IN p_id_entidad INT UNSIGNED, IN p_detalle LONGTEXT)
BEGIN
  INSERT INTO log_auditoria (id_usuario, accion, entidad, id_entidad, detalle_json, ip_origen)
  VALUES (p_id_usuario, p_accion, p_entidad, p_id_entidad, p_detalle, @ip_origen);
END$$

CREATE PROCEDURE spi_cambiar_estado(IN p_id_prestamo INT UNSIGNED, IN p_codigo VARCHAR(20),
                                    IN p_motivo VARCHAR(300), IN p_id_usuario INT UNSIGNED)
BEGIN
  DECLARE v_ant TINYINT UNSIGNED;
  DECLARE v_nue TINYINT UNSIGNED DEFAULT fn_id_estado(p_codigo);
  SELECT id_estado INTO v_ant FROM prestamo WHERE id_prestamo = p_id_prestamo;
  IF v_ant <> v_nue THEN
    UPDATE prestamo SET id_estado = v_nue WHERE id_prestamo = p_id_prestamo;
    INSERT INTO historial_estado_prestamo (id_prestamo, id_estado_anterior, id_estado_nuevo, motivo, id_usuario)
    VALUES (p_id_prestamo, v_ant, v_nue, p_motivo, p_id_usuario);
  END IF;
END$$

-- RN-01 / RS-02: interés del mes para el cliente y, por cada socio, lo que el titular le debe.
CREATE PROCEDURE spi_devengar_periodo(IN p_id_periodo INT UNSIGNED, IN p_id_usuario INT UNSIGNED)
BEGIN
  DECLARE v_prestamo INT UNSIGNED;
  DECLARE v_tasa DECIMAL(6,4);
  DECLARE v_venc DATE;
  DECLARE v_capital DECIMAL(12,2);
  DECLARE v_f INT UNSIGNED DEFAULT 0;
  DECLARE v_saldo DECIMAL(12,2);
  DECLARE v_monto DECIMAL(12,2);

  SELECT pc.id_prestamo, p.tasa_cliente, pc.fecha_vencimiento INTO v_prestamo, v_tasa, v_venc
    FROM periodo_cobro pc JOIN prestamo p ON p.id_prestamo = pc.id_prestamo
   WHERE pc.id_periodo = p_id_periodo;
  SET v_capital = fn_capital_pendiente(v_prestamo);

  IF v_capital > 0 THEN
    INSERT INTO cargo_interes (id_periodo, tipo, capital_base, tasa_mensual, monto, id_usuario_registro)
    VALUES (p_id_periodo, 'MENSUAL', v_capital, v_tasa, ROUND(v_capital * v_tasa, 2), p_id_usuario);

    socios: LOOP
      SET v_f = (SELECT MIN(id_fondeo) FROM fondeo_socio WHERE id_prestamo = v_prestamo AND id_fondeo > v_f);
      IF v_f IS NULL THEN LEAVE socios; END IF;
      SET v_saldo = fn_saldo_socio(v_f);
      SET v_monto = ROUND(v_saldo * (SELECT tasa_socio FROM fondeo_socio WHERE id_fondeo = v_f), 2);
      IF v_saldo > 0 AND v_monto > 0 THEN
        INSERT INTO obligacion_socio (id_fondeo, origen, id_periodo, capital_base, monto, fecha_generacion)
        VALUES (v_f, 'INTERES_MENSUAL', p_id_periodo, v_saldo, v_monto, v_venc);
      END IF;
    END LOOP socios;
  END IF;
END$$

-- Deshace el interés de un período que todavía no recibió pagos (para recalcularlo).
CREATE PROCEDURE spi_revertir_devengo(IN p_id_periodo INT UNSIGNED, IN p_motivo VARCHAR(300))
BEGIN
  IF EXISTS (SELECT 1 FROM cargo_interes c JOIN pago_aplicacion a ON a.id_cargo = c.id_cargo
               JOIN pago pg ON pg.id_pago = a.id_pago
              WHERE c.id_periodo = p_id_periodo AND c.estado = 'VIGENTE' AND pg.estado = 'VIGENTE') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El período ya recibió pagos de interés: no se puede recalcular.';
  END IF;
  IF EXISTS (SELECT 1 FROM cargo_interes WHERE id_periodo = p_id_periodo AND estado = 'VIGENTE' AND tipo <> 'MENSUAL') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El período tiene mora o días extra cobrados: no se puede recalcular.';
  END IF;
  IF EXISTS (SELECT 1 FROM obligacion_socio WHERE id_periodo = p_id_periodo AND estado = 'LIQUIDADA') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El titular ya le pagó al socio el interés de ese período: no se puede recalcular.';
  END IF;
  UPDATE cargo_interes SET estado = 'ANULADO', motivo_anulacion = p_motivo
   WHERE id_periodo = p_id_periodo AND estado = 'VIGENTE';
  UPDATE obligacion_socio SET estado = 'ANULADA', motivo_anulacion = p_motivo
   WHERE id_periodo = p_id_periodo AND estado = 'PENDIENTE';
END$$

-- Crea los períodos que empezaron antes de p_fecha_corte y devenga su interés.
CREATE PROCEDURE spi_generar_periodos(IN p_id_prestamo INT UNSIGNED, IN p_fecha_corte DATE,
                                      IN p_id_usuario INT UNSIGNED)
BEGIN
  DECLARE v_genera BOOLEAN;
  DECLARE v_dia TINYINT UNSIGNED;
  DECLARE v_primer DATE;
  DECLARE v_desemb DATE;
  DECLARE v_num SMALLINT UNSIGNED;
  DECLARE v_ult DATE;
  DECLARE v_inicio DATE;
  DECLARE v_venc DATE;

  SELECT e.genera_intereses, p.dia_cobro, p.fecha_primer_cobro, p.fecha_desembolso
    INTO v_genera, v_dia, v_primer, v_desemb
    FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
   WHERE p.id_prestamo = p_id_prestamo;

  gen: WHILE v_genera DO
    SET v_num = (SELECT MAX(numero) FROM periodo_cobro WHERE id_prestamo = p_id_prestamo);
    IF v_num IS NULL THEN
      SET v_num = 1, v_inicio = v_desemb, v_venc = v_primer;
    ELSE
      SET v_ult = (SELECT fecha_vencimiento FROM periodo_cobro WHERE id_prestamo = p_id_prestamo AND numero = v_num);
      SET v_num = v_num + 1, v_inicio = v_ult, v_venc = fn_siguiente_vencimiento(v_ult, v_dia);
    END IF;
    IF v_inicio >= p_fecha_corte OR fn_capital_pendiente(p_id_prestamo) <= 0 THEN
      LEAVE gen;
    END IF;
    INSERT INTO periodo_cobro (id_prestamo, numero, fecha_inicio, fecha_vencimiento)
    VALUES (p_id_prestamo, v_num, v_inicio, v_venc);
    CALL spi_devengar_periodo(LAST_INSERT_ID(), p_id_usuario);
  END WHILE gen;
END$$

-- ---------------------------------------------------------------------
-- B. DEVENGO DIARIO (lo llama el backend una vez al día, o el EVENT de abajo)
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_devengar_intereses(IN p_fecha_corte DATE, IN p_id_usuario INT UNSIGNED)
BEGIN
  -- v2.1: cada préstamo en su propia transacción. Si uno falla, los demás avanzan igual y el error
  -- queda en la bitácora (DEVENGO_ERROR) y en el parámetro DEVENGO_ULTIMOS_ERRORES.
  DECLARE v_prev INT DEFAULT COALESCE(@sp_activo, 0);
  DECLARE v_p INT UNSIGNED DEFAULT 0;
  DECLARE v_errores INT DEFAULT 0;
  DECLARE v_msg TEXT;

  SET p_fecha_corte = COALESCE(p_fecha_corte, CURDATE());
  prestamos: LOOP
    SET v_p = (SELECT MIN(p.id_prestamo) FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
                WHERE e.genera_intereses AND p.id_prestamo > v_p);
    IF v_p IS NULL THEN LEAVE prestamos; END IF;
    uno: BEGIN
      DECLARE EXIT HANDLER FOR SQLEXCEPTION
      BEGIN
        GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
        ROLLBACK;
        SET @sp_activo = v_prev;
        SET v_errores = v_errores + 1;
        CALL spi_auditoria(p_id_usuario, 'DEVENGO_ERROR', 'prestamo', v_p,
             JSON_OBJECT('fecha_corte', p_fecha_corte, 'mensaje', v_msg));
      END;
      START TRANSACTION;
      SET @sp_activo = 1;
      CALL spi_generar_periodos(v_p, p_fecha_corte, p_id_usuario);
      COMMIT;
      SET @sp_activo = v_prev;
    END uno;
  END LOOP prestamos;
  SET @sp_activo = v_prev;

  INSERT INTO parametro_sistema (clave, valor, descripcion)
  VALUES ('DEVENGO_ULTIMA_EJECUCION', DATE_FORMAT(NOW(), '%Y-%m-%d %H:%i:%s'), 'Última vez que corrió el devengo diario.'),
         ('DEVENGO_ULTIMOS_ERRORES', v_errores, 'Préstamos que fallaron en el último devengo (ver bitácora DEVENGO_ERROR).')
  ON DUPLICATE KEY UPDATE valor = VALUES(valor);
END$$

-- ---------------------------------------------------------------------
-- C. REGISTRAR PAGO (RN-03, RN-04, RN-05, RN-08, RS-04)
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_registrar_pago(IN p_id_prestamo INT UNSIGNED, IN p_fecha_pago DATE,
                                   IN p_monto DECIMAL(12,2), IN p_observaciones TEXT,
                                   IN p_id_usuario INT UNSIGNED, OUT p_id_pago INT UNSIGNED)
BEGIN
  DECLARE v_prev INT DEFAULT COALESCE(@sp_activo, 0);
  DECLARE v_tasa DECIMAL(6,4);
  DECLARE v_desemb DATE;
  DECLARE v_genera BOOLEAN;
  DECLARE v_permite BOOLEAN;
  DECLARE v_ult_pago DATE;
  DECLARE v_regen INT UNSIGNED;
  DECLARE v_desde DATE;
  DECLARE v_hasta DATE;
  DECLARE v_capital DECIMAL(12,2);
  DECLARE v_rest DECIMAL(12,2);
  DECLARE v_cargo INT UNSIGNED;
  DECLARE v_aplica DECIMAL(12,2);
  DECLARE v_cap DECIMAL(12,2);
  DECLARE v_apl INT UNSIGNED;
  DECLARE v_total_socios DECIMAL(12,2);
  DECLARE v_a_socios DECIMAL(12,2);
  DECLARE v_asignado DECIMAL(12,2) DEFAULT 0;
  DECLARE v_f INT UNSIGNED DEFAULT 0;
  DECLARE v_saldo_f DECIMAL(12,2);
  DECLARE v_monto_f DECIMAL(12,2);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    SET @sp_activo = v_prev;
    RESIGNAL;
  END;

  START TRANSACTION;
  SET @sp_activo = 1;

  SELECT p.tasa_cliente, p.fecha_desembolso, e.genera_intereses, e.permite_pagos
    INTO v_tasa, v_desemb, v_genera, v_permite
    FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
   WHERE p.id_prestamo = p_id_prestamo FOR UPDATE;

  IF v_tasa IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El préstamo no existe.';
  END IF;
  IF NOT v_permite THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El préstamo no admite pagos en su estado actual.';
  END IF;
  IF NOT fn_puede_operar(p_id_usuario, p_id_prestamo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo el titular del préstamo o el administrador pueden registrar pagos.';
  END IF;
  IF p_monto IS NULL OR p_monto <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El monto del pago debe ser mayor que cero.';
  END IF;
  IF p_fecha_pago IS NULL OR p_fecha_pago > CURDATE() OR p_fecha_pago < v_desemb THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La fecha del pago debe estar entre el desembolso y hoy.';
  END IF;
  SET v_ult_pago = (SELECT MAX(fecha_pago) FROM pago WHERE id_prestamo = p_id_prestamo AND estado = 'VIGENTE');
  IF p_fecha_pago < v_ult_pago THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los pagos se registran en orden: ya existe un pago con fecha posterior.';
  END IF;

  -- Intereses de los meses que empezaron antes del pago
  CALL spi_generar_periodos(p_id_prestamo, p_fecha_pago, p_id_usuario);
  IF EXISTS (SELECT 1 FROM periodo_cobro WHERE id_prestamo = p_id_prestamo AND fecha_inicio > p_fecha_pago) THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Ya empezó un período posterior a esa fecha de pago: registre el pago con una fecha más reciente.';
  END IF;
  -- Si el período del día del pago ya se había generado, se recalcula con el capital que quede
  SET v_regen = (SELECT pc.id_periodo FROM periodo_cobro pc
                  WHERE pc.id_prestamo = p_id_prestamo AND pc.fecha_inicio = p_fecha_pago
                    AND EXISTS (SELECT 1 FROM cargo_interes c WHERE c.id_periodo = pc.id_periodo
                                   AND c.tipo = 'MENSUAL' AND c.estado = 'VIGENTE'));
  IF v_regen IS NOT NULL THEN
    CALL spi_revertir_devengo(v_regen, 'Recalculado: el cliente pagó el día en que empezaba el período.');
  END IF;

  INSERT INTO pago (id_prestamo, fecha_pago, monto_recibido, observaciones, id_usuario_registro)
  VALUES (p_id_prestamo, p_fecha_pago, p_monto, p_observaciones, p_id_usuario);
  SET p_id_pago = LAST_INSERT_ID();

  -- RN-03: mora diaria desde el vencimiento atrasado (o desde la última mora cobrada)
  SET v_capital = fn_capital_pendiente(p_id_prestamo);
  IF v_genera AND v_capital > 0 THEN
    SET v_desde = fn_mora_desde(p_id_prestamo, p_fecha_pago);
    SET v_hasta = fn_mora_hasta(p_id_prestamo, p_fecha_pago);   -- v2.1: tope en la siguiente fecha de cobro
    IF v_desde IS NOT NULL AND v_hasta > v_desde THEN
      INSERT INTO cargo_interes (id_periodo, tipo, capital_base, tasa_mensual, fecha_desde, fecha_hasta,
                                 monto, id_pago_origen, id_usuario_registro)
      VALUES (fn_periodo_atrasado(p_id_prestamo, p_fecha_pago), 'MORA', v_capital, v_tasa, v_desde, v_hasta,
              ROUND(v_capital * v_tasa / fn_param_decimal('DIAS_MES') * DATEDIFF(v_hasta, v_desde), 2),
              p_id_pago, p_id_usuario);
    END IF;
  END IF;

  -- RN-08: primero el interés, del más antiguo al más reciente
  SET v_rest = p_monto;
  interes: WHILE v_rest > 0 DO
    SET v_cargo = (SELECT c.id_cargo FROM cargo_interes c JOIN periodo_cobro pc ON pc.id_periodo = c.id_periodo
                    WHERE pc.id_prestamo = p_id_prestamo AND c.estado = 'VIGENTE' AND fn_saldo_cargo(c.id_cargo) > 0
                    ORDER BY pc.numero, FIELD(c.tipo, 'MENSUAL', 'CAMBIO_FECHA', 'MORA'), c.id_cargo
                    LIMIT 1);
    IF v_cargo IS NULL THEN LEAVE interes; END IF;
    SET v_aplica = LEAST(fn_saldo_cargo(v_cargo), v_rest);
    INSERT INTO pago_aplicacion (id_pago, concepto, id_cargo, monto) VALUES (p_id_pago, 'INTERES', v_cargo, v_aplica);
    SET v_rest = v_rest - v_aplica;
  END WHILE interes;

  -- Luego el capital
  SET v_cap = LEAST(v_rest, fn_capital_pendiente(p_id_prestamo));
  IF v_cap > 0 THEN
    INSERT INTO pago_aplicacion (id_pago, concepto, monto) VALUES (p_id_pago, 'CAPITAL', v_cap);
    SET v_apl = LAST_INSERT_ID();
    SET v_rest = v_rest - v_cap;

    -- RS-04: el capital devuelto es primero de los socios (en proporción a lo que cada uno tiene)
    SET v_total_socios = COALESCE((SELECT SUM(fn_saldo_socio(id_fondeo)) FROM fondeo_socio
                                    WHERE id_prestamo = p_id_prestamo), 0);
    SET v_a_socios = LEAST(v_cap, v_total_socios);
    socios: WHILE v_a_socios > v_asignado DO
      SET v_f = (SELECT MIN(id_fondeo) FROM fondeo_socio
                  WHERE id_prestamo = p_id_prestamo AND id_fondeo > v_f AND fn_saldo_socio(id_fondeo) > 0);
      IF v_f IS NULL THEN LEAVE socios; END IF;
      SET v_saldo_f = fn_saldo_socio(v_f);
      IF EXISTS (SELECT 1 FROM fondeo_socio WHERE id_prestamo = p_id_prestamo AND id_fondeo > v_f
                    AND fn_saldo_socio(id_fondeo) > 0) THEN
        SET v_monto_f = LEAST(ROUND(v_a_socios * v_saldo_f / v_total_socios, 2), v_saldo_f, v_a_socios - v_asignado);
      ELSE
        SET v_monto_f = LEAST(v_a_socios - v_asignado, v_saldo_f);   -- el último se lleva el redondeo
      END IF;
      IF v_monto_f > 0 THEN
        INSERT INTO obligacion_socio (id_fondeo, origen, id_aplicacion, monto, fecha_generacion)
        VALUES (v_f, 'DEVOLUCION_CAPITAL', v_apl, v_monto_f, p_fecha_pago);
        SET v_asignado = v_asignado + v_monto_f;
      END IF;
    END WHILE socios;
  END IF;

  -- RF-26: lo que sobra queda como excedente
  IF v_rest > 0 THEN
    INSERT INTO pago_aplicacion (id_pago, concepto, monto) VALUES (p_id_pago, 'EXCEDENTE', v_rest);
  END IF;

  IF v_regen IS NOT NULL AND fn_capital_pendiente(p_id_prestamo) > 0 THEN
    CALL spi_devengar_periodo(v_regen, p_id_usuario);
  END IF;

  -- RN-05: cierre automático
  IF fn_capital_pendiente(p_id_prestamo) = 0 AND fn_interes_pendiente(p_id_prestamo) = 0 THEN
    CALL spi_cambiar_estado(p_id_prestamo, 'TERMINADO', 'Cierre automático: capital e interés pagados.', p_id_usuario);
  END IF;

  CALL spi_auditoria(p_id_usuario, 'REGISTRAR_PAGO', 'pago', p_id_pago,
       JSON_OBJECT('id_prestamo', p_id_prestamo, 'fecha_pago', p_fecha_pago, 'monto', p_monto));
  COMMIT;
  SET @sp_activo = v_prev;
END$$

-- ---------------------------------------------------------------------
-- D. ANULAR PAGO (RF-28): solo el último pago, y antes de que empiece otro período
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_anular_pago(IN p_id_pago INT UNSIGNED, IN p_motivo VARCHAR(300), IN p_id_usuario INT UNSIGNED)
BEGIN
  DECLARE v_prev INT DEFAULT COALESCE(@sp_activo, 0);
  DECLARE v_prestamo INT UNSIGNED;
  DECLARE v_fecha DATE;
  DECLARE v_estado VARCHAR(10);
  DECLARE v_regen INT UNSIGNED;
  DECLARE v_volver VARCHAR(20);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    SET @sp_activo = v_prev;
    RESIGNAL;
  END;

  START TRANSACTION;
  SET @sp_activo = 1;

  SELECT id_prestamo, fecha_pago, estado INTO v_prestamo, v_fecha, v_estado
    FROM pago WHERE id_pago = p_id_pago FOR UPDATE;
  IF v_prestamo IS NULL OR v_estado <> 'VIGENTE' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El pago no existe o ya está anulado.';
  END IF;
  IF NOT fn_puede_operar(p_id_usuario, v_prestamo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo el titular del préstamo o el administrador pueden anular pagos.';
  END IF;
  IF p_motivo IS NULL OR TRIM(p_motivo) = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Indique el motivo de la anulación.';
  END IF;
  IF EXISTS (SELECT 1 FROM pago WHERE id_prestamo = v_prestamo AND estado = 'VIGENTE' AND id_pago > p_id_pago) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo se puede anular el último pago del préstamo.';
  END IF;
  IF EXISTS (SELECT 1 FROM periodo_cobro WHERE id_prestamo = v_prestamo AND fecha_inicio > v_fecha) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Después de este pago ya empezó otro período: el pago no se puede anular.';
  END IF;
  IF EXISTS (SELECT 1 FROM obligacion_socio o JOIN pago_aplicacion a ON a.id_aplicacion = o.id_aplicacion
              WHERE a.id_pago = p_id_pago AND o.estado = 'LIQUIDADA') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El titular ya le devolvió al socio el capital de este pago: no se puede anular.';
  END IF;

  UPDATE obligacion_socio o JOIN pago_aplicacion a ON a.id_aplicacion = o.id_aplicacion
     SET o.estado = 'ANULADA', o.motivo_anulacion = CONCAT('Pago ', p_id_pago, ' anulado')
   WHERE a.id_pago = p_id_pago AND o.estado = 'PENDIENTE';
  UPDATE cargo_interes SET estado = 'ANULADO', motivo_anulacion = CONCAT('Pago ', p_id_pago, ' anulado')
   WHERE id_pago_origen = p_id_pago AND estado = 'VIGENTE';
  UPDATE pago SET estado = 'ANULADO', motivo_anulacion = p_motivo,
                  id_usuario_anulacion = p_id_usuario, fecha_anulacion = NOW()
   WHERE id_pago = p_id_pago;

  IF fn_estado_codigo(v_prestamo) = 'TERMINADO' THEN
    SET v_volver = (SELECT e.codigo FROM historial_estado_prestamo h
                      JOIN estado_prestamo e ON e.id_estado = h.id_estado_anterior
                     WHERE h.id_prestamo = v_prestamo ORDER BY h.id_historial DESC LIMIT 1);
    CALL spi_cambiar_estado(v_prestamo, COALESCE(v_volver, 'ACTIVO'),
                            CONCAT('Reabierto por anulación del pago ', p_id_pago), p_id_usuario);
  END IF;

  -- El período que empezó el día del pago se recalcula con el capital restituido
  SET v_regen = (SELECT id_periodo FROM periodo_cobro WHERE id_prestamo = v_prestamo AND fecha_inicio = v_fecha);
  IF v_regen IS NOT NULL AND (SELECT e.genera_intereses FROM prestamo p JOIN estado_prestamo e
                                ON e.id_estado = p.id_estado WHERE p.id_prestamo = v_prestamo) THEN
    IF EXISTS (SELECT 1 FROM cargo_interes WHERE id_periodo = v_regen AND tipo = 'MENSUAL' AND estado = 'VIGENTE') THEN
      CALL spi_revertir_devengo(v_regen, CONCAT('Recalculado por anulación del pago ', p_id_pago));
    END IF;
    CALL spi_devengar_periodo(v_regen, p_id_usuario);
  END IF;

  CALL spi_auditoria(p_id_usuario, 'ANULAR_PAGO', 'pago', p_id_pago, JSON_OBJECT('motivo', p_motivo));
  COMMIT;
  SET @sp_activo = v_prev;
END$$

-- ---------------------------------------------------------------------
-- E. CAMBIAR FECHA DE COBRO (RN-02, RS-03): los días extra son del titular
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_cambiar_fecha_cobro(IN p_id_prestamo INT UNSIGNED, IN p_nueva_fecha DATE,
                                        IN p_motivo VARCHAR(300), IN p_id_usuario INT UNSIGNED)
BEGIN
  DECLARE v_prev INT DEFAULT COALESCE(@sp_activo, 0);
  DECLARE v_tasa DECIMAL(6,4);
  DECLARE v_codigo VARCHAR(20);
  DECLARE v_periodo INT UNSIGNED;
  DECLARE v_venc DATE;
  DECLARE v_capital DECIMAL(12,2);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    SET @sp_activo = v_prev;
    RESIGNAL;
  END;

  START TRANSACTION;
  SET @sp_activo = 1;

  SELECT p.tasa_cliente, e.codigo INTO v_tasa, v_codigo
    FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
   WHERE p.id_prestamo = p_id_prestamo FOR UPDATE;
  IF v_codigo IS NULL OR v_codigo <> 'ACTIVO' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo se cambia la fecha de cobro de un préstamo ACTIVO.';
  END IF;
  IF NOT fn_puede_operar(p_id_usuario, p_id_prestamo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo el titular del préstamo o el administrador pueden cambiar la fecha.';
  END IF;
  IF p_nueva_fecha IS NULL OR p_nueva_fecha <= CURDATE() THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La nueva fecha de cobro debe ser futura.';
  END IF;

  CALL spi_generar_periodos(p_id_prestamo, DATE_ADD(CURDATE(), INTERVAL 1 DAY), p_id_usuario);
  IF fn_periodo_atrasado(p_id_prestamo, CURDATE()) IS NOT NULL THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'El préstamo está atrasado: la demora se cobra como mora al registrar el pago.';
  END IF;
  SELECT id_periodo, fecha_vencimiento INTO v_periodo, v_venc
    FROM periodo_cobro WHERE id_prestamo = p_id_prestamo ORDER BY numero DESC LIMIT 1;
  IF v_periodo IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El préstamo no tiene un período abierto.';
  END IF;
  IF p_nueva_fecha <= v_venc THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'RN-02: la nueva fecha debe ser posterior a la fecha de cobro actual.';
  END IF;

  SET v_capital = fn_capital_pendiente(p_id_prestamo);
  INSERT INTO cargo_interes (id_periodo, tipo, capital_base, tasa_mensual, fecha_desde, fecha_hasta, monto, id_usuario_registro)
  VALUES (v_periodo, 'CAMBIO_FECHA', v_capital, v_tasa, v_venc, p_nueva_fecha,
          ROUND(v_capital * v_tasa / fn_param_decimal('DIAS_MES') * DATEDIFF(p_nueva_fecha, v_venc), 2), p_id_usuario);
  UPDATE periodo_cobro SET fecha_vencimiento = p_nueva_fecha WHERE id_periodo = v_periodo;
  UPDATE prestamo SET dia_cobro = DAYOFMONTH(p_nueva_fecha) WHERE id_prestamo = p_id_prestamo;

  CALL spi_auditoria(p_id_usuario, 'CAMBIAR_FECHA_COBRO', 'prestamo', p_id_prestamo,
       JSON_OBJECT('anterior', v_venc, 'nueva', p_nueva_fecha, 'motivo', p_motivo));
  COMMIT;
  SET @sp_activo = v_prev;
END$$

-- ---------------------------------------------------------------------
-- F. DECLARAR INCOBRABLE (RS-05): el titular asume la pérdida
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_declarar_incobrable(IN p_id_prestamo INT UNSIGNED, IN p_motivo VARCHAR(300),
                                        IN p_id_usuario INT UNSIGNED)
BEGIN
  DECLARE v_prev INT DEFAULT COALESCE(@sp_activo, 0);
  DECLARE v_codigo VARCHAR(20);
  DECLARE v_f INT UNSIGNED DEFAULT 0;
  DECLARE v_saldo DECIMAL(12,2);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    SET @sp_activo = v_prev;
    RESIGNAL;
  END;

  START TRANSACTION;
  SET @sp_activo = 1;

  SELECT e.codigo INTO v_codigo FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
   WHERE p.id_prestamo = p_id_prestamo FOR UPDATE;
  IF v_codigo IS NULL OR v_codigo <> 'ACTIVO' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo un préstamo ACTIVO se puede declarar incobrable.';
  END IF;
  IF NOT fn_puede_operar(p_id_usuario, p_id_prestamo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo el titular del préstamo o el administrador pueden declararlo incobrable.';
  END IF;
  IF p_motivo IS NULL OR TRIM(p_motivo) = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Indique el motivo.';
  END IF;

  -- los meses ya empezados se deben al socio; desde hoy el socio deja de ganar interés
  CALL spi_generar_periodos(p_id_prestamo, CURDATE(), p_id_usuario);
  socios: LOOP
    SET v_f = (SELECT MIN(id_fondeo) FROM fondeo_socio WHERE id_prestamo = p_id_prestamo AND id_fondeo > v_f);
    IF v_f IS NULL THEN LEAVE socios; END IF;
    SET v_saldo = fn_saldo_socio(v_f);
    IF v_saldo > 0 THEN
      INSERT INTO obligacion_socio (id_fondeo, origen, monto, fecha_generacion)
      VALUES (v_f, 'CAPITAL_INCOBRABLE', v_saldo, CURDATE());
    END IF;
  END LOOP socios;
  CALL spi_cambiar_estado(p_id_prestamo, 'INCOBRABLE', p_motivo, p_id_usuario);

  CALL spi_auditoria(p_id_usuario, 'DECLARAR_INCOBRABLE', 'prestamo', p_id_prestamo, JSON_OBJECT('motivo', p_motivo));
  COMMIT;
  SET @sp_activo = v_prev;
END$$

-- ---------------------------------------------------------------------
-- G. LIQUIDAR DEUDAS ENTRE FAMILIARES
-- ---------------------------------------------------------------------
-- Una deuda: la marca como pagada quien recibe el dinero (el socio acreedor) o el administrador (v2.1).
CREATE PROCEDURE sp_liquidar_obligacion(IN p_id_obligacion INT UNSIGNED, IN p_fecha DATE, IN p_id_usuario INT UNSIGNED)
BEGIN
  DECLARE v_prev INT DEFAULT COALESCE(@sp_activo, 0);
  DECLARE v_deudor INT UNSIGNED;
  DECLARE v_acreedor INT UNSIGNED;
  DECLARE v_estado VARCHAR(10);
  DECLARE v_generada DATE;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    SET @sp_activo = v_prev;
    RESIGNAL;
  END;

  START TRANSACTION;
  SET @sp_activo = 1;
  SELECT p.id_titular, f.id_socio, o.estado, o.fecha_generacion INTO v_deudor, v_acreedor, v_estado, v_generada
    FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
    JOIN prestamo p ON p.id_prestamo = f.id_prestamo
   WHERE o.id_obligacion = p_id_obligacion FOR UPDATE;
  IF v_estado IS NULL OR v_estado <> 'PENDIENTE' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La deuda no existe o ya no está pendiente.';
  END IF;
  IF p_id_usuario <> v_acreedor AND NOT fn_es_admin(p_id_usuario) THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Solo quien recibe el dinero (el socio) o el administrador pueden marcar esta deuda como pagada.';
  END IF;
  IF p_fecha > CURDATE() THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La fecha de pago no puede ser futura.';
  END IF;
  IF p_fecha < v_generada THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La fecha de pago no puede ser anterior a la fecha de la deuda.';
  END IF;
  UPDATE obligacion_socio SET estado = 'LIQUIDADA', fecha_liquidacion = COALESCE(p_fecha, CURDATE()),
                              id_usuario_liquida = p_id_usuario
   WHERE id_obligacion = p_id_obligacion;
  CALL spi_auditoria(p_id_usuario, 'LIQUIDAR_OBLIGACION', 'obligacion_socio', p_id_obligacion, NULL);
  COMMIT;
  SET @sp_activo = v_prev;
END$$

-- Todo lo que un familiar le debe a otro hasta una fecha (p. ej. "le pagué a papá lo de noviembre").
CREATE PROCEDURE sp_liquidar_cuenta(IN p_id_deudor INT UNSIGNED, IN p_id_acreedor INT UNSIGNED,
                                    IN p_fecha_corte DATE, IN p_id_usuario INT UNSIGNED,
                                    OUT p_cantidad INT, OUT p_total DECIMAL(12,2))
BEGIN
  DECLARE v_prev INT DEFAULT COALESCE(@sp_activo, 0);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    SET @sp_activo = v_prev;
    RESIGNAL;
  END;

  START TRANSACTION;
  SET @sp_activo = 1;
  IF p_id_usuario <> p_id_acreedor AND NOT fn_es_admin(p_id_usuario) THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Solo quien recibe el dinero (el acreedor) o el administrador pueden marcar la cuenta como pagada.';
  END IF;
  SET p_fecha_corte = COALESCE(p_fecha_corte, CURDATE());
  IF p_fecha_corte > CURDATE() THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La fecha de corte no puede ser futura.';
  END IF;
  SELECT COUNT(*), COALESCE(SUM(o.monto), 0) INTO p_cantidad, p_total
    FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
    JOIN prestamo p ON p.id_prestamo = f.id_prestamo
   WHERE p.id_titular = p_id_deudor AND f.id_socio = p_id_acreedor
     AND o.estado = 'PENDIENTE' AND o.fecha_generacion <= p_fecha_corte;
  UPDATE obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
    JOIN prestamo p ON p.id_prestamo = f.id_prestamo
     SET o.estado = 'LIQUIDADA', o.fecha_liquidacion = CURDATE(), o.id_usuario_liquida = p_id_usuario
   WHERE p.id_titular = p_id_deudor AND f.id_socio = p_id_acreedor
     AND o.estado = 'PENDIENTE' AND o.fecha_generacion <= p_fecha_corte;
  CALL spi_auditoria(p_id_usuario, 'LIQUIDAR_CUENTA', 'usuario', p_id_acreedor,
       JSON_OBJECT('deudor', p_id_deudor, 'acreedor', p_id_acreedor, 'hasta', p_fecha_corte,
                   'cantidad', p_cantidad, 'total', p_total));
  COMMIT;
  SET @sp_activo = v_prev;
END$$

-- ---------------------------------------------------------------------
-- H. ANULAR PRÉSTAMO (registrado por error, sin pagos)
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_anular_prestamo(IN p_id_prestamo INT UNSIGNED, IN p_motivo VARCHAR(300), IN p_id_usuario INT UNSIGNED)
BEGIN
  DECLARE v_prev INT DEFAULT COALESCE(@sp_activo, 0);
  DECLARE v_codigo VARCHAR(20);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    SET @sp_activo = v_prev;
    RESIGNAL;
  END;

  START TRANSACTION;
  SET @sp_activo = 1;
  SELECT e.codigo INTO v_codigo FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
   WHERE p.id_prestamo = p_id_prestamo FOR UPDATE;
  IF v_codigo IS NULL OR v_codigo <> 'ACTIVO' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo se anula un préstamo ACTIVO.';
  END IF;
  IF NOT fn_puede_operar(p_id_usuario, p_id_prestamo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo el titular del préstamo o el administrador pueden anularlo.';
  END IF;
  IF p_motivo IS NULL OR TRIM(p_motivo) = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Indique el motivo de la anulación.';
  END IF;
  IF EXISTS (SELECT 1 FROM pago WHERE id_prestamo = p_id_prestamo AND estado = 'VIGENTE') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El préstamo tiene pagos: anúlelos primero o declárelo incobrable.';
  END IF;
  IF EXISTS (SELECT 1 FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
              WHERE f.id_prestamo = p_id_prestamo AND o.estado = 'LIQUIDADA') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El titular ya le pagó intereses a un socio por este préstamo.';
  END IF;
  UPDATE cargo_interes c JOIN periodo_cobro pc ON pc.id_periodo = c.id_periodo
     SET c.estado = 'ANULADO', c.motivo_anulacion = 'Préstamo anulado'
   WHERE pc.id_prestamo = p_id_prestamo AND c.estado = 'VIGENTE';
  UPDATE obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
     SET o.estado = 'ANULADA', o.motivo_anulacion = 'Préstamo anulado'
   WHERE f.id_prestamo = p_id_prestamo AND o.estado = 'PENDIENTE';
  CALL spi_cambiar_estado(p_id_prestamo, 'ANULADO', p_motivo, p_id_usuario);
  CALL spi_auditoria(p_id_usuario, 'ANULAR_PRESTAMO', 'prestamo', p_id_prestamo, JSON_OBJECT('motivo', p_motivo));
  COMMIT;
  SET @sp_activo = v_prev;
END$$

DELIMITER ;

-- Devengo automático diario (opcional). En XAMPP el planificador viene apagado:
-- actívelo con SET GLOBAL event_scheduler = ON; o deje que el backend llame
-- sp_devengar_intereses(CURDATE(), <id del administrador>) cada mañana.
-- CREATE EVENT ev_devengo_diario ON SCHEDULE EVERY 1 DAY STARTS (CURDATE() + INTERVAL 1 DAY + INTERVAL 1 HOUR)
--   DO CALL sp_devengar_intereses(CURDATE(), 1);

-- =====================================================================
-- 7. DATOS INICIALES
-- =====================================================================
INSERT INTO rol (codigo, descripcion) VALUES
  ('ADMINISTRADOR', 'Gestiona usuarios y parámetros y ve toda la información. También presta dinero.'),
  ('PRESTAMISTA',   'Presta dinero: ve sus préstamos como titular y los préstamos donde es socio.');

INSERT INTO estado_prestamo (codigo, descripcion, permite_pagos, genera_intereses) VALUES
  ('ACTIVO',     'El cliente está pagando.',                                       TRUE,  TRUE),
  ('TERMINADO',  'Capital e interés pagados por completo (RN-05).',                FALSE, FALSE),
  ('INCOBRABLE', 'El titular declaró que el cliente no pagará y asume la pérdida.', TRUE,  FALSE),
  ('ANULADO',    'Registrado por error, sin pagos.',                               FALSE, FALSE);

INSERT INTO parametro_sistema (clave, valor, descripcion) VALUES
  ('DIAS_MES',             '30',     'RN-02 / RN-03: la tasa diaria es la tasa mensual entre estos días.'),
  ('TASA_CLIENTE_DEFAULT', '0.1500', 'Tasa sugerida al crear un préstamo si el titular no tiene otra.'),
  ('JWT_EXPIRACION_HORAS', '24',     'Duración de la sesión en el backend.'),
  ('MAX_DIAS_PRIMER_COBRO', '45',    'v2.1: días máximos entre el desembolso y el primer cobro.'),
  ('EMPRESA_NOMBRE',       'Préstamos Familia Suárez', 'Nombre que aparece en los documentos PDF.'),
  ('EMPRESA_DOCUMENTO',    '',       'RUC o DNI que aparece en los documentos PDF (opcional).'),
  ('EMPRESA_TELEFONO',     '',       'Teléfono de contacto de los documentos PDF (opcional).'),
  ('EMPRESA_DIRECCION',    '',       'Dirección de los documentos PDF (opcional).'),
  ('VERSION_ESQUEMA',      '2.1',    'Versión de la base de datos.');

-- Contraseña temporal de los 4 usuarios: Cambiar.2026 (el sistema obliga a cambiarla en el primer ingreso).
-- Las tasas son las que contó Jeremy (Jhon presta al 10 %); las demás se ajustan desde el sistema.
INSERT INTO usuario (id_rol, codigo, nombres, apellidos, email, password_hash, tasa_default, color) VALUES
  (1, 'YO', 'Jeremy', 'Suárez',          'jeremy@prestamos.local',  '$2a$10$QSqytgUv/pZpbUUq1t6g2.W3VqmWRpOM507f0MgEJ7SQ/VjHvyPJS', 0.1500, '#FFFFFF'),
  (2, 'PA', 'Jhon',   'Suárez',          'jhon@prestamos.local',    '$2a$10$QSqytgUv/pZpbUUq1t6g2.W3VqmWRpOM507f0MgEJ7SQ/VjHvyPJS', 0.1000, '#D9E1F2'),
  (2, 'MA', 'Roxana', '(por completar)', 'roxana@prestamos.local',  '$2a$10$QSqytgUv/pZpbUUq1t6g2.W3VqmWRpOM507f0MgEJ7SQ/VjHvyPJS', 0.1500, '#FCE4D6'),
  (2, 'JA', 'Jasmín', 'Suárez',          'jasmin@prestamos.local',  '$2a$10$QSqytgUv/pZpbUUq1t6g2.W3VqmWRpOM507f0MgEJ7SQ/VjHvyPJS', 0.1500, '#E2EFDA');

-- =====================================================================
-- FIN · Para probar las reglas con casos reales ejecute 01_datos_prueba.sql
-- =====================================================================
