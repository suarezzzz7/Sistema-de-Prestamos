-- Borra los DATOS DE PRUEBA que cargó 01_datos_prueba.sql (préstamos 1 a 8 y clientes 1 a 8),
-- todos creados el 2026-11-28 22:18:55. Los préstamos reales (9 en adelante) no se tocan.
-- Se ejecutó una sola vez el 2026-12-01 con respaldo previo
-- (respaldos/prestamos_2026-12-01_antes_borrar_prueba.sql). No repetir.
SET NAMES utf8mb4;
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';
USE prestamos_familiar;

-- Seguridad: solo sigue si los 8 préstamos y sus clientes son exactamente los del script de prueba.
SET @ok = (SELECT COUNT(*) FROM prestamo WHERE id_prestamo BETWEEN 1 AND 8 AND fecha_registro = '2026-11-28 22:18:55')
        + (SELECT COUNT(*) FROM cliente  WHERE id_cliente  BETWEEN 1 AND 8 AND fecha_registro = '2026-11-28 22:18:55');
SET @otros = (SELECT COUNT(*) FROM prestamo WHERE id_cliente BETWEEN 1 AND 8 AND id_prestamo > 8)
           + (SELECT COUNT(*) FROM cliente WHERE id_cliente > 8 AND id_cliente_referente BETWEEN 1 AND 8);

DELIMITER $$
CREATE OR REPLACE PROCEDURE tmp_verificar() BEGIN
  IF @ok <> 16 OR @otros <> 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los datos no coinciden con los de prueba: no se borra nada.';
  END IF;
END$$
DELIMITER ;
CALL tmp_verificar();
DROP PROCEDURE tmp_verificar;

DROP TRIGGER IF EXISTS trg_obligacion_bd;
DROP TRIGGER IF EXISTS trg_aplicacion_bd;
DROP TRIGGER IF EXISTS trg_cargo_bd;
DROP TRIGGER IF EXISTS trg_pago_bd;
DROP TRIGGER IF EXISTS trg_periodo_bd;
DROP TRIGGER IF EXISTS trg_fondeo_bd;
DROP TRIGGER IF EXISTS trg_historial_bd;
DROP TRIGGER IF EXISTS trg_prestamo_bd;

START TRANSACTION;
DELETE o FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo WHERE f.id_prestamo BETWEEN 1 AND 8;
DELETE a FROM pago_aplicacion a JOIN pago p ON p.id_pago = a.id_pago WHERE p.id_prestamo BETWEEN 1 AND 8;
DELETE c FROM cargo_interes c JOIN periodo_cobro pc ON pc.id_periodo = c.id_periodo WHERE pc.id_prestamo BETWEEN 1 AND 8;
DELETE FROM pago WHERE id_prestamo BETWEEN 1 AND 8;
DELETE FROM periodo_cobro WHERE id_prestamo BETWEEN 1 AND 8;
DELETE FROM fondeo_socio WHERE id_prestamo BETWEEN 1 AND 8;
DELETE FROM historial_estado_prestamo WHERE id_prestamo BETWEEN 1 AND 8;
DELETE FROM prestamo WHERE id_prestamo BETWEEN 1 AND 8;
UPDATE cliente SET id_cliente_referente = NULL WHERE id_cliente BETWEEN 1 AND 8;
DELETE FROM cliente WHERE id_cliente BETWEEN 1 AND 8;
INSERT INTO log_auditoria (id_usuario, accion, entidad, detalle_json)
VALUES (1, 'BORRAR_DATOS_PRUEBA', 'prestamo', JSON_OBJECT('prestamos', '1-8', 'clientes', '1-8', 'motivo', 'Datos de prueba del script 01'));
COMMIT;

DELIMITER $$
CREATE TRIGGER trg_obligacion_bd BEFORE DELETE ON obligacion_socio FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Las deudas entre familiares no se eliminan.';
END$$
CREATE TRIGGER trg_aplicacion_bd BEFORE DELETE ON pago_aplicacion FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El desglose de un pago es inmutable.';
END$$
CREATE TRIGGER trg_cargo_bd BEFORE DELETE ON cargo_interes FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los cargos de interés no se eliminan.';
END$$
CREATE TRIGGER trg_pago_bd BEFORE DELETE ON pago FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los pagos no se eliminan: use sp_anular_pago.';
END$$
CREATE TRIGGER trg_periodo_bd BEFORE DELETE ON periodo_cobro FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los períodos no se eliminan.';
END$$
CREATE TRIGGER trg_fondeo_bd BEFORE DELETE ON fondeo_socio FOR EACH ROW
BEGIN
  IF EXISTS (SELECT 1 FROM periodo_cobro WHERE id_prestamo = OLD.id_prestamo) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El préstamo ya generó intereses: el fondeo no se puede eliminar.';
  END IF;
END$$
CREATE TRIGGER trg_historial_bd BEFORE DELETE ON historial_estado_prestamo FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El historial de estados es inmutable.';
END$$
CREATE TRIGGER trg_prestamo_bd BEFORE DELETE ON prestamo FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los préstamos no se eliminan: use sp_anular_prestamo.';
END$$
DELIMITER ;
