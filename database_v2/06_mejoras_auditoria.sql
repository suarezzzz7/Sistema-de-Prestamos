-- =====================================================================
-- SISTEMA DE PRÉSTAMOS FAMILIAR · 06_mejoras_auditoria.sql
-- Actualiza una base prestamos_familiar v2.3 EXISTENTE a la versión 2.4 SIN BORRAR DATOS.
-- Se puede ejecutar más de una vez. Haga antes un respaldo (scripts/respaldo.bat).
--
-- Cambios de la v2.4 (auditoría, 2026-12-01):
--   * TASA_MORA_FACTOR: la mora diaria se multiplica por este factor. Por defecto 1 = igual que antes
--     (capital × tasa ÷ DIAS_MES × días). No cambia tasas ni datos.
--   * Pago sin duplicados: columna pago.clave_idempotencia (única, opcional). La app manda una clave
--     por cada vez que se abre el formulario de pago; si llega dos veces, se devuelve el mismo pago.
--   * Refinanciar en UNA sola transacción: sp_refinanciar_prestamo hace el pago de cierre, verifica que
--     el original quede TERMINADO, crea el préstamo nuevo con sus socios, da por saldada la devolución
--     de capital a los socios y guarda el refinanciamiento. Si algo falla, no queda nada a medias.
--     Para eso el cuerpo de sp_registrar_pago pasa a spi_registrar_pago (sin START TRANSACTION), que
--     usan sp_registrar_pago, sp_registrar_pago_clave y sp_refinanciar_prestamo.
--   * Devolver excedente: tabla devolucion_excedente (lo que el cliente pagó de más y se le devolvió).
--
-- Uso:  mysql -u root < "database_v2/06_mejoras_auditoria.sql"   (o phpMyAdmin > Importar)
-- OJO: si la base ya tiene la v2.5, después de este ejecute también 07_interes_socios_refinanciado.sql
-- (07 redefine sp_refinanciar_prestamo; correr solo el 06 lo dejaría como en la v2.4).
-- =====================================================================
USE prestamos_familiar;
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

INSERT IGNORE INTO parametro_sistema (clave, valor, descripcion) VALUES
  ('TASA_MORA_FACTOR', '1', 'v2.4: la mora diaria es capital × tasa ÷ DIAS_MES × días × este factor (1 = igual que la tasa).');

ALTER TABLE pago ADD COLUMN IF NOT EXISTS clave_idempotencia VARCHAR(64) NULL AFTER observaciones;
ALTER TABLE pago ADD UNIQUE INDEX IF NOT EXISTS uq_pago_clave (clave_idempotencia);

CREATE TABLE IF NOT EXISTS devolucion_excedente (
  id_devolucion  INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  id_prestamo    INT UNSIGNED NOT NULL,
  monto          DECIMAL(12,2) NOT NULL,
  fecha          DATE NOT NULL,
  motivo         VARCHAR(300) NOT NULL,
  id_usuario     INT UNSIGNED NOT NULL,
  fecha_registro DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY ix_devexc_prestamo (id_prestamo),
  KEY ix_devexc_fecha (fecha),
  CONSTRAINT chk_devexc_monto CHECK (monto > 0),
  CONSTRAINT fk_devexc_prestamo FOREIGN KEY (id_prestamo) REFERENCES prestamo(id_prestamo),
  CONSTRAINT fk_devexc_usuario  FOREIGN KEY (id_usuario)  REFERENCES usuario(id_usuario)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT INTO parametro_sistema (clave, valor, descripcion) VALUES ('VERSION_ESQUEMA', '2.4', 'Versión de la base de datos.')
  ON DUPLICATE KEY UPDATE valor = '2.4';

DELIMITER $$

-- Las devoluciones de excedente no se editan ni se borran (quedan como historial).
CREATE OR REPLACE TRIGGER trg_devexc_bu BEFORE UPDATE ON devolucion_excedente
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Las devoluciones de excedente no se modifican.';
END$$

CREATE OR REPLACE TRIGGER trg_devexc_bd BEFORE DELETE ON devolucion_excedente
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Las devoluciones de excedente no se eliminan.';
END$$

-- Mora que se cobraría si el cliente pagara en p_fecha (v2.4: × TASA_MORA_FACTOR).
CREATE OR REPLACE FUNCTION fn_mora_proyectada(p_id_prestamo INT UNSIGNED, p_fecha DATE) RETURNS DECIMAL(12,2)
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
               / fn_param_decimal('DIAS_MES') * DATEDIFF(v_hasta, v_desde)
               * COALESCE(fn_param_decimal('TASA_MORA_FACTOR'), 1), 2);
END$$

-- Registra un pago SIN abrir transacción: lo llaman sp_registrar_pago, sp_registrar_pago_clave y
-- sp_refinanciar_prestamo, que abren la transacción y encienden @sp_activo. Es el mismo cuerpo de la
-- v2.2 (04_interes_por_dias.sql) con dos cambios: la mora × TASA_MORA_FACTOR y la clave de idempotencia.
CREATE OR REPLACE PROCEDURE spi_registrar_pago(IN p_id_prestamo INT UNSIGNED, IN p_fecha_pago DATE,
                                   IN p_monto DECIMAL(12,2), IN p_observaciones TEXT,
                                   IN p_id_usuario INT UNSIGNED, IN p_clave VARCHAR(64), OUT p_id_pago INT UNSIGNED)
BEGIN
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
  DECLARE v_desc DECIMAL(12,2);
  DECLARE v_per INT UNSIGNED;
  DECLARE v_cargo_m INT UNSIGNED;
  DECLARE v_capbase DECIMAL(12,2);
  DECLARE v_tasam DECIMAL(6,4);
  DECLARE v_monto_m DECIMAL(12,2);
  DECLARE v_pagado DECIMAL(12,2);
  DECLARE v_ini DATE;
  DECLARE v_dias INT;
  DECLARE v_debe DECIMAL(12,2);
  DECLARE v_motivo VARCHAR(300);
  DECLARE v_o INT UNSIGNED;
  DECLARE v_o_max INT UNSIGNED;
  DECLARE v_o_fondeo INT UNSIGNED;
  DECLARE v_o_base DECIMAL(12,2);
  DECLARE v_o_monto DECIMAL(12,2);
  DECLARE v_o_tasa DECIMAL(6,4);

  IF COALESCE(@sp_activo, 0) <> 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'spi_registrar_pago es interno: use sp_registrar_pago.';
  END IF;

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

  INSERT INTO pago (id_prestamo, fecha_pago, monto_recibido, observaciones, clave_idempotencia, id_usuario_registro)
  VALUES (p_id_prestamo, p_fecha_pago, p_monto, p_observaciones, NULLIF(TRIM(p_clave), ''), p_id_usuario);
  SET p_id_pago = LAST_INSERT_ID();

  -- RN-03: mora diaria desde el vencimiento atrasado (o desde la última mora cobrada), × TASA_MORA_FACTOR (v2.4)
  SET v_capital = fn_capital_pendiente(p_id_prestamo);
  IF v_genera AND v_capital > 0 THEN
    SET v_desde = fn_mora_desde(p_id_prestamo, p_fecha_pago);
    SET v_hasta = fn_mora_hasta(p_id_prestamo, p_fecha_pago);   -- v2.1: tope en la siguiente fecha de cobro
    IF v_desde IS NOT NULL AND v_hasta > v_desde THEN
      INSERT INTO cargo_interes (id_periodo, tipo, capital_base, tasa_mensual, fecha_desde, fecha_hasta,
                                 monto, id_pago_origen, id_usuario_registro)
      VALUES (fn_periodo_atrasado(p_id_prestamo, p_fecha_pago), 'MORA', v_capital, v_tasa, v_desde, v_hasta,
              ROUND(v_capital * v_tasa / fn_param_decimal('DIAS_MES') * DATEDIFF(v_hasta, v_desde)
                    * COALESCE(fn_param_decimal('TASA_MORA_FACTOR'), 1), 2),
              p_id_pago, p_id_usuario);
    END IF;
  END IF;

  -- v2.2: si con este pago el cliente cancela todo antes de cumplir el mes en curso, el interés de ese
  -- mes se cobra solo por los días que tuvo el dinero (capital × tasa ÷ DIAS_MES × días).
  SET v_desc = fn_descuento_por_dias(p_id_prestamo, p_fecha_pago);
  IF v_genera AND v_desc > 0
     AND p_monto >= fn_capital_pendiente(p_id_prestamo) + fn_interes_pendiente(p_id_prestamo) - v_desc THEN
    SET v_per = fn_periodo_en_curso(p_id_prestamo, p_fecha_pago);
    SELECT c.id_cargo, c.capital_base, c.tasa_mensual, c.monto, c.monto - fn_saldo_cargo(c.id_cargo), pc.fecha_inicio
      INTO v_cargo_m, v_capbase, v_tasam, v_monto_m, v_pagado, v_ini
      FROM cargo_interes c JOIN periodo_cobro pc ON pc.id_periodo = c.id_periodo
     WHERE c.id_periodo = v_per AND c.tipo = 'MENSUAL' AND c.estado = 'VIGENTE';
    SET v_dias = DATEDIFF(p_fecha_pago, v_ini);
    SET v_debe = GREATEST(LEAST(v_monto_m, ROUND(v_capbase * v_tasam / fn_param_decimal('DIAS_MES') * v_dias, 2)) - v_pagado, 0);
    SET v_motivo = CONCAT('Cancelación anticipada (pago ', p_id_pago, '): se cobran ', v_dias, ' días.');

    UPDATE cargo_interes SET estado = 'ANULADO', motivo_anulacion = v_motivo WHERE id_cargo = v_cargo_m;
    IF v_debe > 0 AND v_dias > 0 THEN
      INSERT INTO cargo_interes (id_periodo, tipo, capital_base, tasa_mensual, fecha_desde, fecha_hasta,
                                 monto, id_pago_origen, id_usuario_registro)
      VALUES (v_per, 'POR_DIAS', v_capbase, v_tasam, v_ini, p_fecha_pago, v_debe, p_id_pago, p_id_usuario);
    END IF;

    -- El interés de los socios de ese mes también se cobra por días (solo el que aún no se les pagó)
    SET v_o = 0;
    SET v_o_max = (SELECT MAX(id_obligacion) FROM obligacion_socio);
    socios_dias: LOOP
      SET v_o = (SELECT MIN(o.id_obligacion) FROM obligacion_socio o
                  WHERE o.id_periodo = v_per AND o.origen = 'INTERES_MENSUAL' AND o.estado = 'PENDIENTE'
                    AND o.id_obligacion > v_o AND o.id_obligacion <= v_o_max);
      IF v_o IS NULL THEN LEAVE socios_dias; END IF;
      SELECT o.id_fondeo, o.capital_base, o.monto, f.tasa_socio INTO v_o_fondeo, v_o_base, v_o_monto, v_o_tasa
        FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo WHERE o.id_obligacion = v_o;
      UPDATE obligacion_socio SET estado = 'ANULADA', motivo_anulacion = v_motivo WHERE id_obligacion = v_o;
      SET v_o_monto = LEAST(v_o_monto, ROUND(v_o_base * v_o_tasa / fn_param_decimal('DIAS_MES') * v_dias, 2));
      IF v_o_monto > 0 THEN
        INSERT INTO obligacion_socio (id_fondeo, origen, id_periodo, capital_base, monto, fecha_generacion)
        VALUES (v_o_fondeo, 'INTERES_MENSUAL', v_per, v_o_base, v_o_monto, p_fecha_pago);
      END IF;
    END LOOP socios_dias;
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
END$$

-- Igual que siempre (6 parámetros): una transacción alrededor de spi_registrar_pago.
CREATE OR REPLACE PROCEDURE sp_registrar_pago(IN p_id_prestamo INT UNSIGNED, IN p_fecha_pago DATE,
                                   IN p_monto DECIMAL(12,2), IN p_observaciones TEXT,
                                   IN p_id_usuario INT UNSIGNED, OUT p_id_pago INT UNSIGNED)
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
  CALL spi_registrar_pago(p_id_prestamo, p_fecha_pago, p_monto, p_observaciones, p_id_usuario, NULL, p_id_pago);
  COMMIT;
  SET @sp_activo = v_prev;
END$$

-- v2.4: lo mismo con la clave de idempotencia que manda la app (única en pago.clave_idempotencia).
CREATE OR REPLACE PROCEDURE sp_registrar_pago_clave(IN p_id_prestamo INT UNSIGNED, IN p_fecha_pago DATE,
                                   IN p_monto DECIMAL(12,2), IN p_observaciones TEXT,
                                   IN p_id_usuario INT UNSIGNED, IN p_clave VARCHAR(64), OUT p_id_pago INT UNSIGNED)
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
  CALL spi_registrar_pago(p_id_prestamo, p_fecha_pago, p_monto, p_observaciones, p_id_usuario, p_clave, p_id_pago);
  COMMIT;
  SET @sp_activo = v_prev;
END$$

-- v2.4: refinanciar en UNA transacción. Las validaciones de forma (tasa del socio, cliente activo, fechas)
-- las hace antes el backend; aquí se repiten las que protegen el dinero.
--   1) pago de cierre por p_monto_cierre (lo que faltaba para cancelar)  2) el original debe quedar TERMINADO
--   3) préstamo nuevo por cierre + adicional  4) los socios pasan con el capital que les devolvía el cierre
--   5) esa devolución queda saldada (sigue prestada en el nuevo)  6) registro en refinanciamiento
CREATE OR REPLACE PROCEDURE sp_refinanciar_prestamo(IN p_id_prestamo INT UNSIGNED, IN p_fecha DATE,
                                   IN p_monto_cierre DECIMAL(12,2), IN p_monto_adicional DECIMAL(12,2),
                                   IN p_tasa_nueva DECIMAL(6,4), IN p_fecha_primer_cobro DATE,
                                   IN p_motivo VARCHAR(300), IN p_obs_pago TEXT, IN p_obs_prestamo TEXT,
                                   IN p_id_usuario INT UNSIGNED,
                                   OUT p_id_prestamo_nuevo INT UNSIGNED, OUT p_id_pago INT UNSIGNED)
BEGIN
  DECLARE v_prev INT DEFAULT COALESCE(@sp_activo, 0);
  DECLARE v_cliente INT UNSIGNED;
  DECLARE v_titular INT UNSIGNED;
  DECLARE v_tasa_ant DECIMAL(6,4);
  DECLARE v_estado VARCHAR(20);
  DECLARE v_capital_ant DECIMAL(12,2);
  DECLARE v_interes DECIMAL(12,2);
  DECLARE v_adicional DECIMAL(12,2) DEFAULT COALESCE(p_monto_adicional, 0);
  DECLARE v_f INT UNSIGNED DEFAULT 0;
  DECLARE v_socio INT UNSIGNED;
  DECLARE v_tasa_socio DECIMAL(6,4);
  DECLARE v_monto DECIMAL(12,2);
  DECLARE v_cant INT DEFAULT 0;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    SET @sp_activo = v_prev;
    RESIGNAL;
  END;

  START TRANSACTION;
  SET @sp_activo = 1;

  SELECT p.id_cliente, p.id_titular, p.tasa_cliente, e.codigo INTO v_cliente, v_titular, v_tasa_ant, v_estado
    FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
   WHERE p.id_prestamo = p_id_prestamo FOR UPDATE;
  IF v_cliente IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El préstamo no existe.';
  END IF;
  IF v_estado <> 'ACTIVO' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo se refinancian préstamos activos.';
  END IF;
  IF NOT fn_puede_operar(p_id_usuario, p_id_prestamo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo el titular del préstamo o el administrador pueden refinanciarlo.';
  END IF;
  IF p_monto_cierre IS NULL OR p_monto_cierre <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El préstamo no tiene saldo: no hay nada que refinanciar.';
  END IF;
  IF v_adicional < 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El dinero adicional no puede ser negativo.';
  END IF;
  IF p_motivo IS NULL OR TRIM(p_motivo) = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Indique el motivo del refinanciamiento.';
  END IF;
  SET v_capital_ant = fn_capital_pendiente(p_id_prestamo);

  -- 1) y 2) Cierre del original
  CALL spi_registrar_pago(p_id_prestamo, p_fecha, p_monto_cierre, p_obs_pago, p_id_usuario, NULL, p_id_pago);
  IF fn_estado_codigo(p_id_prestamo) <> 'TERMINADO' THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'No se pudo cerrar el préstamo con el refinanciamiento (el saldo cambió). No se cambió nada: intente de nuevo.';
  END IF;
  SET v_interes = COALESCE((SELECT SUM(monto) FROM pago_aplicacion WHERE id_pago = p_id_pago AND concepto = 'INTERES'), 0);

  -- 3) Préstamo nuevo (trg_prestamo_bi valida titular y cliente activos y el plazo del primer cobro)
  INSERT INTO prestamo (id_cliente, id_titular, capital_total, tasa_cliente, fecha_desembolso,
                        fecha_primer_cobro, observaciones, id_usuario_registro)
  VALUES (v_cliente, v_titular, p_monto_cierre + v_adicional, p_tasa_nueva, p_fecha,
          p_fecha_primer_cobro, p_obs_prestamo, p_id_usuario);
  SET p_id_prestamo_nuevo = LAST_INSERT_ID();

  -- 4) Socios: el capital que el cierre les devolvía sigue prestado en el nuevo (trg_fondeo_bi valida RS-01 y RS-06)
  socios: LOOP
    SET v_f = (SELECT MIN(o.id_fondeo) FROM obligacion_socio o JOIN pago_aplicacion a ON a.id_aplicacion = o.id_aplicacion
                WHERE a.id_pago = p_id_pago AND o.origen = 'DEVOLUCION_CAPITAL' AND o.estado = 'PENDIENTE'
                  AND o.id_fondeo > v_f);
    IF v_f IS NULL THEN LEAVE socios; END IF;
    SELECT f.id_socio, f.tasa_socio INTO v_socio, v_tasa_socio FROM fondeo_socio f WHERE f.id_fondeo = v_f;
    SET v_monto = (SELECT SUM(o.monto) FROM obligacion_socio o JOIN pago_aplicacion a ON a.id_aplicacion = o.id_aplicacion
                    WHERE a.id_pago = p_id_pago AND o.origen = 'DEVOLUCION_CAPITAL' AND o.estado = 'PENDIENTE'
                      AND o.id_fondeo = v_f);
    INSERT INTO fondeo_socio (id_prestamo, id_socio, capital_aportado, tasa_socio)
    VALUES (p_id_prestamo_nuevo, v_socio, v_monto, v_tasa_socio);
  END LOOP socios;

  -- 5) La devolución de capital del cierre queda saldada en la fecha del refinanciamiento
  UPDATE obligacion_socio o
    JOIN pago_aplicacion a ON a.id_aplicacion = o.id_aplicacion
     SET o.estado = 'LIQUIDADA', o.fecha_liquidacion = o.fecha_generacion, o.id_usuario_liquida = p_id_usuario
   WHERE a.id_pago = p_id_pago AND o.origen = 'DEVOLUCION_CAPITAL' AND o.estado = 'PENDIENTE';
  SET v_cant = ROW_COUNT();
  IF v_cant > 0 THEN
    CALL spi_auditoria(p_id_usuario, 'REFINANCIAR_SOCIOS', 'pago', p_id_pago,
         JSON_OBJECT('id_prestamo_nuevo', p_id_prestamo_nuevo, 'devoluciones_reinvertidas', v_cant));
  END IF;

  -- 6) Vínculo entre ambos préstamos
  INSERT INTO refinanciamiento (id_prestamo_original, id_prestamo_nuevo, id_pago_cierre, fecha, capital_anterior,
                                interes_capitalizado, monto_adicional, tasa_anterior, tasa_nueva, motivo, id_usuario)
  VALUES (p_id_prestamo, p_id_prestamo_nuevo, p_id_pago, p_fecha, v_capital_ant, v_interes, v_adicional,
          v_tasa_ant, p_tasa_nueva, TRIM(p_motivo), p_id_usuario);

  COMMIT;
  SET @sp_activo = v_prev;
END$$

DELIMITER ;
