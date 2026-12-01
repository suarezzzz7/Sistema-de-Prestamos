-- =====================================================================
-- SISTEMA DE PRÉSTAMOS FAMILIAR · 02_actualizacion_v2_1.sql
-- Actualiza una base prestamos_familiar EXISTENTE a la versión 2.1 SIN BORRAR DATOS.
-- Se puede ejecutar más de una vez. Haga antes un respaldo (scripts/respaldo.bat).
--
-- Cambios de la v2.1:
--   * Mora con tope: la mora de un mes atrasado corre como máximo hasta la siguiente fecha de cobro.
--   * El primer cobro debe caer como máximo 45 días después del desembolso (MAX_DIAS_PRIMER_COBRO).
--   * Las deudas entre familiares las marca como pagadas quien recibe el dinero o el administrador,
--     con una fecha que no puede ser futura ni anterior a la deuda.
--   * El devengo diario procesa cada préstamo por separado y registra sus errores.
--   * Parámetros nuevos para los documentos PDF (EMPRESA_*).
--
-- Uso:  mysql -u root < "database_v2/02_actualizacion_v2_1.sql"   (o phpMyAdmin > Importar)
-- =====================================================================
USE prestamos_familiar;
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

INSERT IGNORE INTO parametro_sistema (clave, valor, descripcion) VALUES
  ('MAX_DIAS_PRIMER_COBRO', '45',    'v2.1: días máximos entre el desembolso y el primer cobro.'),
  ('EMPRESA_NOMBRE',       'Préstamos Familia Suárez', 'Nombre que aparece en los documentos PDF.'),
  ('EMPRESA_DOCUMENTO',    '',       'RUC o DNI que aparece en los documentos PDF (opcional).'),
  ('EMPRESA_TELEFONO',     '',       'Teléfono de contacto de los documentos PDF (opcional).'),
  ('EMPRESA_DIRECCION',    '',       'Dirección de los documentos PDF (opcional).');
INSERT INTO parametro_sistema (clave, valor, descripcion) VALUES ('VERSION_ESQUEMA', '2.1', 'Versión de la base de datos.')
  ON DUPLICATE KEY UPDATE valor = '2.1';

DELIMITER $$

CREATE OR REPLACE FUNCTION fn_mora_hasta(p_id_prestamo INT UNSIGNED, p_fecha DATE) RETURNS DATE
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
               / fn_param_decimal('DIAS_MES') * DATEDIFF(v_hasta, v_desde), 2);
END$$

CREATE OR REPLACE TRIGGER trg_prestamo_bi BEFORE INSERT ON prestamo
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

CREATE OR REPLACE PROCEDURE sp_registrar_pago(IN p_id_prestamo INT UNSIGNED, IN p_fecha_pago DATE,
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

CREATE OR REPLACE PROCEDURE sp_devengar_intereses(IN p_fecha_corte DATE, IN p_id_usuario INT UNSIGNED)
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

CREATE OR REPLACE PROCEDURE sp_liquidar_obligacion(IN p_id_obligacion INT UNSIGNED, IN p_fecha DATE, IN p_id_usuario INT UNSIGNED)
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

CREATE OR REPLACE PROCEDURE sp_liquidar_cuenta(IN p_id_deudor INT UNSIGNED, IN p_id_acreedor INT UNSIGNED,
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

DELIMITER ;

SELECT 'Base actualizada a la versión 2.1' AS resultado;
