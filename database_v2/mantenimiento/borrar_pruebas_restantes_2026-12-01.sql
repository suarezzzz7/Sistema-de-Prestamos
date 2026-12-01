-- Borra los préstamos 9 a 12 y los clientes 10 (Colvert) y 11 (Emanuel): Jeremy confirmó el 2026-12-01
-- que todo lo que ingresó eran pruebas (el sistema aún no tiene datos reales). Usuarios y bitácora quedan.
-- Se ejecutó una sola vez el 2026-12-01 con respaldo previo
-- (respaldos/prestamos_2026-12-01_antes_borrar_todo.sql). No repetir.
SET NAMES utf8mb4;
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';
USE prestamos_familiar;

-- Seguridad: solo sigue si en la base están exactamente estos 4 préstamos (9 a 12) y 2 clientes (10 y 11).
SET @ok = (SELECT COUNT(*) FROM prestamo) = 4 AND (SELECT COUNT(*) FROM prestamo WHERE id_prestamo BETWEEN 9 AND 12) = 4
      AND (SELECT COUNT(*) FROM cliente) = 2 AND (SELECT COUNT(*) FROM cliente WHERE id_cliente IN (10, 11)) = 2
      AND (SELECT COUNT(*) FROM refinanciamiento) = 0;
DELIMITER $$
CREATE OR REPLACE PROCEDURE tmp_verificar() BEGIN
  IF NOT @ok THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Los datos no coinciden con los esperados: no se borra nada.';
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
DELETE o FROM obligacion_socio o JOIN fondeo_socio f ON f.id_fondeo = o.id_fondeo WHERE f.id_prestamo BETWEEN 9 AND 12;
DELETE a FROM pago_aplicacion a JOIN pago p ON p.id_pago = a.id_pago WHERE p.id_prestamo BETWEEN 9 AND 12;
DELETE c FROM cargo_interes c JOIN periodo_cobro pc ON pc.id_periodo = c.id_periodo WHERE pc.id_prestamo BETWEEN 9 AND 12;
DELETE FROM pago WHERE id_prestamo BETWEEN 9 AND 12;
DELETE FROM periodo_cobro WHERE id_prestamo BETWEEN 9 AND 12;
DELETE FROM fondeo_socio WHERE id_prestamo BETWEEN 9 AND 12;
DELETE FROM historial_estado_prestamo WHERE id_prestamo BETWEEN 9 AND 12;
DELETE FROM prestamo WHERE id_prestamo BETWEEN 9 AND 12;
UPDATE cliente SET id_cliente_referente = NULL WHERE id_cliente IN (10, 11);
DELETE FROM cliente WHERE id_cliente IN (10, 11);
INSERT INTO log_auditoria (id_usuario, accion, entidad, detalle_json)
VALUES (1, 'BORRAR_DATOS_PRUEBA', 'prestamo', JSON_OBJECT('prestamos', '9-12', 'clientes', '10-11', 'motivo', 'Pruebas de Jeremy: aun no hay datos reales'));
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
