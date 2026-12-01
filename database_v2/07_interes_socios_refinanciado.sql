-- =====================================================================
-- SISTEMA DE PRÉSTAMOS FAMILIAR · 07_interes_socios_refinanciado.sql
-- Actualiza una base prestamos_familiar v2.4 EXISTENTE a la versión 2.5 SIN BORRAR DATOS.
-- Se puede ejecutar más de una vez. Haga antes un respaldo (scripts/respaldo.bat).
--
-- Cambio de la v2.5 (decisión de Jeremy, 2026-12-01): al REFINANCIAR, el interés que el titular aún
-- le debe a cada socio (deudas INTERES_MENSUAL PENDIENTES del préstamo original) pasa al préstamo nuevo
-- como CAPITAL del socio:
--   * esas deudas quedan LIQUIDADAS en la fecha del refinanciamiento, marcadas con
--     obligacion_socio.id_refinanciamiento_capitaliza (no es dinero pagado en efectivo al socio);
--   * su suma se agrega al capital_aportado del socio en el préstamo nuevo. El capital total del préstamo
--     nuevo no cambia (ya incluye el interés capitalizado): solo baja la parte propia del titular;
--   * refinanciamiento.interes_socios_capitalizado guarda el total movido.
--   No se tocan las deudas ya liquidadas ni las de devolución de capital (esas siguen el flujo de la v2.3).
--
-- Uso:  mysql -u root < "database_v2/07_interes_socios_refinanciado.sql"   (o phpMyAdmin > Importar)
-- =====================================================================
USE prestamos_familiar;
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

ALTER TABLE refinanciamiento ADD COLUMN IF NOT EXISTS interes_socios_capitalizado DECIMAL(12,2) NOT NULL DEFAULT 0
  AFTER monto_adicional;
ALTER TABLE obligacion_socio ADD COLUMN IF NOT EXISTS id_refinanciamiento_capitaliza INT UNSIGNED NULL AFTER id_usuario_liquida;
ALTER TABLE obligacion_socio ADD INDEX IF NOT EXISTS ix_obligacion_refi (id_refinanciamiento_capitaliza);
ALTER TABLE obligacion_socio ADD FOREIGN KEY IF NOT EXISTS fk_obligacion_refi (id_refinanciamiento_capitaliza)
  REFERENCES refinanciamiento(id_refinanciamiento);

INSERT INTO parametro_sistema (clave, valor, descripcion) VALUES ('VERSION_ESQUEMA', '2.5', 'Versión de la base de datos.')
  ON DUPLICATE KEY UPDATE valor = '2.5';

-- Lo "cobrado al titular" es dinero que el socio recibió: no incluye el interés que pasó a su capital.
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
                  WHERE o.id_fondeo = f.id_fondeo AND o.estado = 'LIQUIDADA'
                    AND o.id_refinanciamiento_capitaliza IS NULL), 0)
                                                      AS cobrado_al_titular
  FROM fondeo_socio f
  JOIN usuario u ON u.id_usuario = f.id_socio;

-- v2.5: capitalizado_en_prestamo = préstamo nuevo al que pasó esta deuda de interés como capital del socio.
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
       o.fecha_liquidacion,
       r.id_prestamo_nuevo             AS capitalizado_en_prestamo
  FROM obligacion_socio o
  JOIN fondeo_socio f      ON f.id_fondeo   = o.id_fondeo
  JOIN prestamo p          ON p.id_prestamo = f.id_prestamo
  JOIN cliente c           ON c.id_cliente  = p.id_cliente
  JOIN usuario d           ON d.id_usuario  = p.id_titular
  JOIN usuario a           ON a.id_usuario  = f.id_socio
  LEFT JOIN periodo_cobro pc ON pc.id_periodo = o.id_periodo
  LEFT JOIN refinanciamiento r ON r.id_refinanciamiento = o.id_refinanciamiento_capitaliza;

DELIMITER $$

-- v2.4 + v2.5: refinanciar en UNA transacción. Las validaciones de forma (tasa del socio, cliente activo,
-- fechas, que los socios no superen el capital nuevo) las hace antes el backend; aquí se repiten las que
-- protegen el dinero (y los triggers validan RS-01, RS-06 y la suma de aportes).
--   1) pago de cierre por p_monto_cierre (lo que faltaba para cancelar)  2) el original debe quedar TERMINADO
--   3) préstamo nuevo por cierre + adicional
--   4) cada socio pasa con: el capital que le devolvía el cierre + el interés que el titular aún le debía (v2.5)
--   5) la devolución de capital del cierre queda saldada (sigue prestada en el nuevo)
--   6) registro en refinanciamiento  7) las deudas de interés capitalizadas quedan LIQUIDADAS y marcadas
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
  DECLARE v_codigo VARCHAR(20);
  DECLARE v_tasa_socio DECIMAL(6,4);
  DECLARE v_dev DECIMAL(12,2);
  DECLARE v_int DECIMAL(12,2);
  DECLARE v_int_total DECIMAL(12,2) DEFAULT 0;
  DECLARE v_cant INT DEFAULT 0;
  DECLARE v_refi INT UNSIGNED;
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

  -- 4) Socios del original: capital devuelto por el cierre + interés pendiente (trg_fondeo_bi valida RS-01,
  --    RS-06 y que la suma de aportes no supere el capital del préstamo nuevo)
  socios: LOOP
    SET v_f = (SELECT MIN(id_fondeo) FROM fondeo_socio WHERE id_prestamo = p_id_prestamo AND id_fondeo > v_f);
    IF v_f IS NULL THEN LEAVE socios; END IF;
    SET v_dev = COALESCE((SELECT SUM(o.monto) FROM obligacion_socio o JOIN pago_aplicacion a ON a.id_aplicacion = o.id_aplicacion
                           WHERE a.id_pago = p_id_pago AND o.origen = 'DEVOLUCION_CAPITAL' AND o.estado = 'PENDIENTE'
                             AND o.id_fondeo = v_f), 0);
    SET v_int = COALESCE((SELECT SUM(o.monto) FROM obligacion_socio o
                           WHERE o.id_fondeo = v_f AND o.origen = 'INTERES_MENSUAL' AND o.estado = 'PENDIENTE'), 0);
    IF v_dev + v_int > 0 THEN
      SELECT f.id_socio, f.tasa_socio, u.codigo INTO v_socio, v_tasa_socio, v_codigo
        FROM fondeo_socio f JOIN usuario u ON u.id_usuario = f.id_socio WHERE f.id_fondeo = v_f;
      INSERT INTO fondeo_socio (id_prestamo, id_socio, capital_aportado, tasa_socio)
      VALUES (p_id_prestamo_nuevo, v_socio, v_dev + v_int, v_tasa_socio);
      IF v_int > 0 THEN
        SET v_int_total = v_int_total + v_int;
        CALL spi_auditoria(p_id_usuario, 'CAPITALIZAR_INTERES_SOCIO', 'prestamo', p_id_prestamo_nuevo,
             JSON_OBJECT('id_prestamo_original', p_id_prestamo, 'socio', v_codigo, 'monto', v_int));
      END IF;
    END IF;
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
                                interes_capitalizado, monto_adicional, interes_socios_capitalizado,
                                tasa_anterior, tasa_nueva, motivo, id_usuario)
  VALUES (p_id_prestamo, p_id_prestamo_nuevo, p_id_pago, p_fecha, v_capital_ant, v_interes, v_adicional, v_int_total,
          v_tasa_ant, p_tasa_nueva, TRIM(p_motivo), p_id_usuario);
  SET v_refi = LAST_INSERT_ID();

  -- 7) El interés pendiente de los socios ya es capital suyo en el nuevo: deuda saldada, sin dinero de por medio
  UPDATE obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo
     SET o.estado = 'LIQUIDADA', o.fecha_liquidacion = GREATEST(p_fecha, o.fecha_generacion),
         o.id_usuario_liquida = p_id_usuario, o.id_refinanciamiento_capitaliza = v_refi
   WHERE f.id_prestamo = p_id_prestamo AND o.origen = 'INTERES_MENSUAL' AND o.estado = 'PENDIENTE';

  COMMIT;
  SET @sp_activo = v_prev;
END$$

DELIMITER ;
