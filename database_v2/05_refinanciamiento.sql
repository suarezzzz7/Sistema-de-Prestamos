-- =====================================================================
-- SISTEMA DE PRÉSTAMOS FAMILIAR · 05_refinanciamiento.sql
-- Actualiza una base prestamos_familiar v2.2 EXISTENTE a la versión 2.3 SIN BORRAR DATOS.
-- Se puede ejecutar más de una vez. Haga antes un respaldo (scripts/respaldo.bat).
--
-- Cambio de la v2.3 (2026-12-01): REFINANCIAR un préstamo sin borrarlo.
--   * El préstamo original se cierra con un pago de "refinanciamiento" por lo que faltaba para
--     cancelarlo (queda TERMINADO, con todo su historial), y se abre un préstamo nuevo por ese saldo
--     (más el dinero adicional que se entregue), con la tasa y las fechas nuevas.
--   * Los socios pasan al préstamo nuevo con el capital que tenían: la devolución de capital que
--     genera el pago de cierre se da por saldada (el socio "recibe" su capital y lo vuelve a prestar
--     en el préstamo nuevo), así el préstamo original les queda en cero y no se cuenta dos veces.
--   * El pago de cierre de un refinanciamiento no se puede anular (reabriría el original).
--   * La tabla refinanciamiento une los dos préstamos y marca el pago de cierre, para que los
--     reportes no lo cuenten como dinero cobrado.
--
-- Uso:  mysql -u root < "database_v2/05_refinanciamiento.sql"   (o phpMyAdmin > Importar)
-- =====================================================================
USE prestamos_familiar;
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

CREATE TABLE IF NOT EXISTS refinanciamiento (
  id_refinanciamiento  INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  id_prestamo_original INT UNSIGNED NOT NULL,
  id_prestamo_nuevo    INT UNSIGNED NOT NULL,
  id_pago_cierre       INT UNSIGNED NOT NULL,       -- pago que cerró el original (no es dinero cobrado)
  fecha                DATE NOT NULL,
  capital_anterior     DECIMAL(12,2) NOT NULL,      -- capital que faltaba devolver
  interes_capitalizado DECIMAL(12,2) NOT NULL DEFAULT 0, -- interés y mora pendientes que pasaron al capital
  monto_adicional      DECIMAL(12,2) NOT NULL DEFAULT 0, -- dinero nuevo entregado al cliente
  tasa_anterior        DECIMAL(6,4)  NOT NULL,
  tasa_nueva           DECIMAL(6,4)  NOT NULL,
  motivo               VARCHAR(300) NOT NULL,
  id_usuario           INT UNSIGNED NOT NULL,
  fecha_registro       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_refi_original (id_prestamo_original),
  UNIQUE KEY uq_refi_nuevo (id_prestamo_nuevo),
  UNIQUE KEY uq_refi_pago (id_pago_cierre),
  CONSTRAINT chk_refi_montos CHECK (capital_anterior >= 0 AND interes_capitalizado >= 0 AND monto_adicional >= 0),
  CONSTRAINT fk_refi_original FOREIGN KEY (id_prestamo_original) REFERENCES prestamo(id_prestamo),
  CONSTRAINT fk_refi_nuevo    FOREIGN KEY (id_prestamo_nuevo)    REFERENCES prestamo(id_prestamo),
  CONSTRAINT fk_refi_pago     FOREIGN KEY (id_pago_cierre)       REFERENCES pago(id_pago),
  CONSTRAINT fk_refi_usuario  FOREIGN KEY (id_usuario)           REFERENCES usuario(id_usuario)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

INSERT INTO parametro_sistema (clave, valor, descripcion) VALUES ('VERSION_ESQUEMA', '2.3', 'Versión de la base de datos.')
  ON DUPLICATE KEY UPDATE valor = '2.3';

DELIMITER $$

-- La devolución de capital a los socios que generó el pago de cierre queda saldada en la fecha del
-- refinanciamiento: su capital pasa al préstamo nuevo (allí figuran como socios con ese mismo monto).
-- Lo llama el backend al refinanciar.
CREATE OR REPLACE PROCEDURE sp_refinanciar_socios(IN p_id_pago INT UNSIGNED, IN p_id_prestamo_nuevo INT UNSIGNED,
                                                  IN p_id_usuario INT UNSIGNED)
BEGIN
  DECLARE v_prev INT DEFAULT COALESCE(@sp_activo, 0);
  DECLARE v_cant INT;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    SET @sp_activo = v_prev;
    RESIGNAL;
  END;

  START TRANSACTION;
  SET @sp_activo = 1;
  IF NOT fn_puede_operar(p_id_usuario, (SELECT id_prestamo FROM pago WHERE id_pago = p_id_pago)) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo el titular del préstamo o el administrador pueden refinanciarlo.';
  END IF;
  UPDATE obligacion_socio o
    JOIN pago_aplicacion a ON a.id_aplicacion = o.id_aplicacion
     SET o.estado = 'LIQUIDADA', o.fecha_liquidacion = o.fecha_generacion, o.id_usuario_liquida = p_id_usuario
   WHERE a.id_pago = p_id_pago AND o.origen = 'DEVOLUCION_CAPITAL' AND o.estado = 'PENDIENTE';
  SET v_cant = ROW_COUNT();
  CALL spi_auditoria(p_id_usuario, 'REFINANCIAR_SOCIOS', 'pago', p_id_pago,
       JSON_OBJECT('id_prestamo_nuevo', p_id_prestamo_nuevo, 'devoluciones_reinvertidas', v_cant));
  COMMIT;
  SET @sp_activo = v_prev;
END$$

-- El pago que cerró un préstamo refinanciado no se anula: el préstamo nuevo ya existe con ese saldo.
CREATE OR REPLACE TRIGGER trg_pago_bu_refinanciamiento BEFORE UPDATE ON pago
FOR EACH ROW
BEGIN
  IF NEW.estado = 'ANULADO' AND OLD.estado = 'VIGENTE'
     AND EXISTS (SELECT 1 FROM refinanciamiento r WHERE r.id_pago_cierre = OLD.id_pago) THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Este pago cerró el préstamo al refinanciarlo: no se puede anular. Corrija el préstamo nuevo.';
  END IF;
END$$

DELIMITER ;
