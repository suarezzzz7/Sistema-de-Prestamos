-- =====================================================================
-- SISTEMA DE PRÉSTAMOS FAMILIAR · 04_interes_por_dias.sql
-- Actualiza una base prestamos_familiar v2.1 EXISTENTE a la versión 2.2 SIN BORRAR DATOS.
-- Se puede ejecutar más de una vez. Haga antes un respaldo (scripts/respaldo.bat).
--
-- Cambio de la v2.2 (pedido de Jeremy, 2026-11-30):
--   * El interés del mes se sigue mostrando completo desde que empieza el mes.
--   * Si el cliente CANCELA TODO antes de que se cumpla el mes, ese mes se cobra solo por los días
--     que tuvo el dinero: capital × tasa ÷ DIAS_MES × días. Si ya se cumplió el mes, se cobra completo.
--   * El interés de los socios de ese mes también baja a los mismos días (si aún no se les pagó).
--   * Nuevo tipo de cargo POR_DIAS; "Para cancelar todo" ya muestra el monto con el descuento.
--   * Anular el pago de cancelación devuelve el interés del mes completo.
--
-- Uso:  mysql -u root < "database_v2/04_interes_por_dias.sql"   (o phpMyAdmin > Importar)
-- =====================================================================
USE prestamos_familiar;
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

ALTER TABLE cargo_interes MODIFY tipo ENUM('MENSUAL','MORA','CAMBIO_FECHA','POR_DIAS') NOT NULL;

INSERT INTO parametro_sistema (clave, valor, descripcion) VALUES ('VERSION_ESQUEMA', '2.2', 'Versión de la base de datos.')
  ON DUPLICATE KEY UPDATE valor = '2.2';

DELIMITER $$

-- Mes que está corriendo en esa fecha (empezó y aún no vence) y que tiene su interés mensual vigente.
CREATE OR REPLACE FUNCTION fn_periodo_en_curso(p_id_prestamo INT UNSIGNED, p_fecha DATE) RETURNS INT UNSIGNED
READS SQL DATA
BEGIN
  RETURN (SELECT pc.id_periodo FROM periodo_cobro pc
           WHERE pc.id_prestamo = p_id_prestamo AND pc.fecha_inicio <= p_fecha AND p_fecha < pc.fecha_vencimiento
             AND EXISTS (SELECT 1 FROM cargo_interes c WHERE c.id_periodo = pc.id_periodo
                            AND c.tipo = 'MENSUAL' AND c.estado = 'VIGENTE')
           ORDER BY pc.numero DESC LIMIT 1);
END$$

-- Cuánto interés se le descuenta al cliente si cancela todo en esa fecha: lo que falta del mes en curso
-- menos lo que corresponde a los días que tuvo el dinero. 0 si no hay un mes a medias.
CREATE OR REPLACE FUNCTION fn_descuento_por_dias(p_id_prestamo INT UNSIGNED, p_fecha DATE) RETURNS DECIMAL(12,2)
READS SQL DATA
BEGIN
  DECLARE v_per INT UNSIGNED;
  DECLARE v_base DECIMAL(12,2);
  DECLARE v_tasa DECIMAL(6,4);
  DECLARE v_monto DECIMAL(12,2);
  DECLARE v_saldo DECIMAL(12,2);
  DECLARE v_ini DATE;
  DECLARE v_debe DECIMAL(12,2);

  IF NOT COALESCE((SELECT e.genera_intereses FROM prestamo p JOIN estado_prestamo e ON e.id_estado = p.id_estado
                    WHERE p.id_prestamo = p_id_prestamo), FALSE) THEN
    RETURN 0;
  END IF;
  SET v_per = fn_periodo_en_curso(p_id_prestamo, p_fecha);
  IF v_per IS NULL THEN RETURN 0; END IF;
  SELECT c.capital_base, c.tasa_mensual, c.monto, fn_saldo_cargo(c.id_cargo), pc.fecha_inicio
    INTO v_base, v_tasa, v_monto, v_saldo, v_ini
    FROM cargo_interes c JOIN periodo_cobro pc ON pc.id_periodo = c.id_periodo
   WHERE c.id_periodo = v_per AND c.tipo = 'MENSUAL' AND c.estado = 'VIGENTE' LIMIT 1;
  SET v_debe = GREATEST(LEAST(v_monto, ROUND(v_base * v_tasa / fn_param_decimal('DIAS_MES') * DATEDIFF(p_fecha, v_ini), 2))
                        - (v_monto - v_saldo), 0);
  RETURN GREATEST(v_saldo - v_debe, 0);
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
  -- v2.2: cancelación antes de cumplir el mes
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

  -- v2.2: si con este pago el cliente cancela todo antes de cumplir el mes en curso, el interés de ese
  -- mes se cobra solo por los días que tuvo el dinero (capital × tasa ÷ DIAS_MES × días). El interés
  -- completo se sigue mostrando desde el inicio del mes; solo cambia al cancelar.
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
  COMMIT;
  SET @sp_activo = v_prev;
END$$

CREATE OR REPLACE PROCEDURE sp_anular_pago(IN p_id_pago INT UNSIGNED, IN p_motivo VARCHAR(300), IN p_id_usuario INT UNSIGNED)
BEGIN
  DECLARE v_prev INT DEFAULT COALESCE(@sp_activo, 0);
  DECLARE v_prestamo INT UNSIGNED;
  DECLARE v_fecha DATE;
  DECLARE v_estado VARCHAR(10);
  DECLARE v_regen INT UNSIGNED;
  DECLARE v_volver VARCHAR(20);
  DECLARE v_marca VARCHAR(60);
  DECLARE v_pp INT UNSIGNED;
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
  -- v2.2: si este pago canceló el préstamo cobrando el mes por días, se deshace ese ajuste
  SET v_marca = CONCAT('Cancelación anticipada (pago ', p_id_pago, ')%');
  SET v_pp = (SELECT MAX(id_periodo) FROM cargo_interes
               WHERE tipo = 'MENSUAL' AND estado = 'ANULADO' AND motivo_anulacion LIKE v_marca);
  IF v_pp IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM cargo_interes c JOIN pago_aplicacion a ON a.id_cargo = c.id_cargo
                 JOIN pago pg ON pg.id_pago = a.id_pago
                WHERE c.id_periodo = v_pp AND c.tipo = 'MENSUAL' AND c.motivo_anulacion LIKE v_marca
                  AND pg.estado = 'VIGENTE') THEN
      SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Ese mes ya tenía un pago de interés antes de la cancelación: anule el pago con ayuda del administrador.';
    END IF;
    IF EXISTS (SELECT 1 FROM obligacion_socio o2
                WHERE o2.id_periodo = v_pp AND o2.origen = 'INTERES_MENSUAL' AND o2.estado = 'LIQUIDADA'
                  AND EXISTS (SELECT 1 FROM obligacion_socio o1 WHERE o1.id_periodo = v_pp AND o1.id_fondeo = o2.id_fondeo
                                 AND o1.estado = 'ANULADA' AND o1.motivo_anulacion LIKE v_marca)) THEN
      SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'El titular ya le pagó al socio el interés por días de este pago: no se puede anular.';
    END IF;
  END IF;


  UPDATE obligacion_socio o JOIN pago_aplicacion a ON a.id_aplicacion = o.id_aplicacion
     SET o.estado = 'ANULADA', o.motivo_anulacion = CONCAT('Pago ', p_id_pago, ' anulado')
   WHERE a.id_pago = p_id_pago AND o.estado = 'PENDIENTE';
  UPDATE cargo_interes SET estado = 'ANULADO', motivo_anulacion = CONCAT('Pago ', p_id_pago, ' anulado')
   WHERE id_pago_origen = p_id_pago AND estado = 'VIGENTE';
  IF v_pp IS NOT NULL THEN
    INSERT INTO cargo_interes (id_periodo, tipo, capital_base, tasa_mensual, monto, id_usuario_registro)
    SELECT id_periodo, 'MENSUAL', capital_base, tasa_mensual, monto, p_id_usuario
      FROM cargo_interes WHERE id_periodo = v_pp AND tipo = 'MENSUAL' AND motivo_anulacion LIKE v_marca
     ORDER BY id_cargo DESC LIMIT 1;
    UPDATE obligacion_socio o2
       SET o2.estado = 'ANULADA', o2.motivo_anulacion = CONCAT('Pago ', p_id_pago, ' anulado')
     WHERE o2.id_periodo = v_pp AND o2.origen = 'INTERES_MENSUAL' AND o2.estado = 'PENDIENTE'
       AND EXISTS (SELECT 1 FROM (SELECT id_fondeo FROM obligacion_socio
                                   WHERE id_periodo = v_pp AND estado = 'ANULADA' AND motivo_anulacion LIKE v_marca) o1
                    WHERE o1.id_fondeo = o2.id_fondeo);
    INSERT INTO obligacion_socio (id_fondeo, origen, id_periodo, capital_base, monto, fecha_generacion)
    SELECT id_fondeo, 'INTERES_MENSUAL', id_periodo, capital_base, monto, fecha_generacion
      FROM obligacion_socio
     WHERE id_periodo = v_pp AND origen = 'INTERES_MENSUAL' AND estado = 'ANULADA' AND motivo_anulacion LIKE v_marca;
  END IF;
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

DELIMITER ;

-- "Para cancelar todo" con el descuento por días del mes en curso.
CREATE OR REPLACE VIEW v_prestamo_resumen AS
SELECT x.*,
       x.interes_pendiente + x.mora_proyectada                        AS total_para_ponerse_al_dia,
       x.capital_pendiente + x.interes_pendiente + x.mora_proyectada
         - fn_descuento_por_dias(x.id_prestamo, CURDATE())            AS total_para_cancelar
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
