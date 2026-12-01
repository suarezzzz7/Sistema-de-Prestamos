-- =====================================================================
-- SISTEMA DE PRÉSTAMOS FAMILIAR · 01_datos_prueba.sql
-- Casos reales que prueban cada regla de negocio. Cada comprobación
-- detiene el script con "FALLA: ..." si un resultado no es el esperado.
-- Requiere haber ejecutado antes 00_script_unico_prestamos.sql.
-- Para volver a una base vacía, ejecute otra vez el script 00 con SET @confirmar_borrado = 1; antes.
--
-- Usuarios: 1 = Jeremy (YO, admin) · 2 = Jhon (PA) · 3 = Roxana (MA) · 4 = Jasmín (JA)
-- =====================================================================
USE prestamos_familiar;
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
SET SESSION sql_mode = 'STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

DROP PROCEDURE IF EXISTS t_assert;
DROP PROCEDURE IF EXISTS t_espera_error;
DELIMITER $$
CREATE PROCEDURE t_assert(IN p_ok BOOLEAN, IN p_msg VARCHAR(400))
BEGIN
  DECLARE v_msg VARCHAR(500) DEFAULT CONCAT('FALLA: ', p_msg);
  IF NOT COALESCE(p_ok, FALSE) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
  END IF;
  SELECT CONCAT('OK  ', p_msg) AS prueba;
END$$

CREATE PROCEDURE t_espera_error(IN p_sql TEXT, IN p_fragmento VARCHAR(200))
BEGIN
  DECLARE v_msg TEXT DEFAULT NULL;
  DECLARE CONTINUE HANDLER FOR SQLEXCEPTION GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
  SET @t_sql = p_sql;
  PREPARE t_st FROM @t_sql;
  EXECUTE t_st;
  DEALLOCATE PREPARE t_st;
  CALL t_assert(v_msg IS NOT NULL AND LOCATE(p_fragmento, v_msg) > 0,
                CONCAT('rechaza: ', p_fragmento, IF(v_msg IS NULL, '  (no dio error)', IF(LOCATE(p_fragmento, v_msg) > 0, '', CONCAT('  (dio: ', v_msg, ')')))));
END$$
DELIMITER ;

-- ---------------------------------------------------------------------
-- Clientes
-- ---------------------------------------------------------------------
INSERT INTO cliente (dni, nombres, apellidos, apodo, telefono, id_usuario_registro) VALUES
  (NULL,       'Rosa',     'Torres',   'Mamá de Alessio',          '987654321', 3),   -- 1
  ('45678912', 'Mayra',    'Sánchez',  'Señora Mayra',             '912345678', 3),   -- 2
  (NULL,       'Marianela','Calle',    NULL,                       NULL,        1),   -- 3
  (NULL,       'Carla',    NULL,       NULL,                       NULL,        4),   -- 4
  (NULL,       'Noelia',   NULL,       NULL,                       NULL,        1),   -- 5
  (NULL,       'Karina',   'Flores',   NULL,                       NULL,        2),   -- 6
  (NULL,       'Mónica',   NULL,       NULL,                       NULL,        4);   -- 7
INSERT INTO cliente (nombres, apodo, id_cliente_referente, id_usuario_registro)
VALUES ('Lucía', 'Amiga de la Señora Mayra', 2, 3);                                 -- 8

-- =====================================================================
-- CASO A · El ejemplo de Jeremy: 200 al 15 %, Roxana titular, Jhon socio con 100 al 10 %
-- =====================================================================
INSERT INTO prestamo (id_cliente, id_titular, capital_total, tasa_cliente, fecha_desembolso, fecha_primer_cobro, id_usuario_registro)
VALUES (1, 3, 200.00, 0.1500, '2026-01-05', '2026-02-05', 3);
SET @A = LAST_INSERT_ID();
INSERT INTO fondeo_socio (id_prestamo, id_socio, capital_aportado, tasa_socio) VALUES (@A, 2, 100.00, 0.1000);

-- El cliente paga solo 20 de los 30 del mes
CALL sp_registrar_pago(@A, '2026-02-05', 20.00, 'Pagó incompleto', 3, @pa1);
CALL t_assert((SELECT monto FROM cargo_interes c JOIN periodo_cobro pc USING (id_periodo)
                WHERE pc.id_prestamo = @A AND pc.numero = 1 AND c.tipo = 'MENSUAL') = 30.00,
              'A: interés del mes 1 = 200 x 15 % = 30');
CALL t_assert((SELECT monto FROM v_obligacion_detalle WHERE id_prestamo = @A AND numero_periodo = 1) = 10.00,
              'A / RS-02: Roxana le debe 10 a Jhon aunque el cliente pagó incompleto');
CALL t_assert(fn_interes_pendiente(@A) = 10.00, 'A / RN-04: el cliente queda debiendo 10 de interés');

-- Paga los 10 que faltaban y devuelve 50 de capital: el capital va primero a Jhon
CALL sp_registrar_pago(@A, '2026-02-05', 60.00, NULL, 3, @pa2);
CALL t_assert(fn_capital_pendiente(@A) = 150.00, 'A / RN-08: 10 al interés y 50 al capital, quedan 150');
CALL t_assert((SELECT capital_en_prestamo FROM v_fondeo_saldo WHERE id_prestamo = @A) = 50.00,
              'A / RS-04: los 50 se le devuelven a Jhon, que queda con 50 en el préstamo');

-- Mes 2: el cliente debe 150 x 15 % = 22.50; Jhon gana 50 x 10 % = 5; Roxana 17.50
CALL sp_devengar_intereses('2026-02-06', 1);
CALL t_assert((SELECT monto FROM cargo_interes c JOIN periodo_cobro pc USING (id_periodo)
                WHERE pc.id_prestamo = @A AND pc.numero = 2 AND c.tipo = 'MENSUAL') = 22.50,
              'A / RN-01: interés del mes 2 sobre el capital pendiente = 22.50');
CALL t_assert((SELECT monto FROM v_obligacion_detalle WHERE id_prestamo = @A AND numero_periodo = 2) = 5.00,
              'A: Jhon gana 5.00 en el mes 2 (Roxana se queda con 17.50)');

-- Roxana le paga a Jhon lo que le debía hasta el 05/02 (10 de interés + 50 de capital)
CALL t_espera_error('CALL sp_liquidar_cuenta(3, 2, ''2026-02-05'', 3, @cant, @total)', 'quien recibe el dinero');
-- v2.1: la marca como pagada Jhon, que es quien recibe el dinero
CALL sp_liquidar_cuenta(3, 2, '2026-02-05', 2, @cant, @total);
CALL t_assert(@cant = 2 AND @total = 60.00, 'A: Roxana liquida a Jhon 60 (10 de interés y 50 de capital)');
CALL t_espera_error(CONCAT('CALL sp_anular_pago(', @pa2, ', ''prueba'', 3)'), 'ya le devolvió al socio');

-- =====================================================================
-- CASO B · 4 personas: 1000 al 15 %, Roxana titular; Jhon 300 al 10 %, Jeremy 200 al 10 %, Jasmín 100 al 12 %
-- =====================================================================
INSERT INTO prestamo (id_cliente, id_titular, capital_total, tasa_cliente, fecha_desembolso, fecha_primer_cobro, id_usuario_registro)
VALUES (2, 3, 1000.00, 0.1500, '2026-03-01', '2026-04-01', 3);
SET @B = LAST_INSERT_ID();
INSERT INTO fondeo_socio (id_prestamo, id_socio, capital_aportado, tasa_socio) VALUES
  (@B, 2, 300.00, 0.1000), (@B, 1, 200.00, 0.1000), (@B, 4, 100.00, 0.1200);

-- Al vencer paga 600: 150 de interés y 450 de capital, repartidos entre los socios
CALL sp_registrar_pago(@B, '2026-04-01', 600.00, NULL, 3, @pb1);
CALL t_assert((SELECT SUM(monto) FROM v_obligacion_detalle WHERE id_prestamo = @B AND numero_periodo = 1) = 62.00,
              'B: mes 1 los socios ganan 30 + 20 + 12 = 62 y Roxana 150 − 62 = 88');
CALL t_assert((SELECT GROUP_CONCAT(capital_en_prestamo ORDER BY id_socio) FROM v_fondeo_saldo WHERE id_prestamo = @B)
              = '50.00,75.00,25.00',
              'B / RS-04: los 450 de capital van a los socios en proporción (Jeremy 150, Jhon 225, Jasmín 75)');
CALL sp_devengar_intereses('2026-04-02', 1);
CALL t_assert((SELECT monto FROM cargo_interes c JOIN periodo_cobro pc USING (id_periodo)
                WHERE pc.id_prestamo = @B AND pc.numero = 2 AND c.tipo = 'MENSUAL') = 82.50,
              'B: mes 2 el cliente debe 550 x 15 % = 82.50');
CALL t_assert((SELECT SUM(monto) FROM v_obligacion_detalle WHERE id_prestamo = @B AND numero_periodo = 2) = 15.50,
              'B: mes 2 los socios ganan 7.50 + 5.00 + 3.00 = 15.50 y Roxana 67.00');

-- =====================================================================
-- CASO C · Mora (RN-03, RS-03): Jeremy titular, 500 al 15 %
-- =====================================================================
INSERT INTO prestamo (id_cliente, id_titular, capital_total, tasa_cliente, fecha_desembolso, fecha_primer_cobro, id_usuario_registro)
VALUES (3, 1, 500.00, 0.1500, '2026-05-10', '2026-06-10', 1);
SET @C = LAST_INSERT_ID();
CALL sp_registrar_pago(@C, '2026-06-15', 87.50, 'Pagó 5 días tarde', 1, @pc1);
CALL t_assert((SELECT monto FROM cargo_interes WHERE id_pago_origen = @pc1 AND tipo = 'MORA') = 12.50,
              'C / RN-03: 5 días de atraso = 500 x 0.5 % x 5 = 12.50 de mora');
CALL t_assert(fn_capital_pendiente(@C) = 500.00 AND (SELECT fn_saldo_cargo(c.id_cargo) FROM cargo_interes c
                JOIN periodo_cobro pc USING (id_periodo) WHERE pc.id_prestamo = @C AND pc.numero = 1 AND c.tipo = 'MENSUAL') = 0,
              'C: 87.50 cubren 75 del mes 1 + 12.50 de mora; el capital no cambia');
CALL t_assert(fn_interes_pendiente(@C) = 75.00, 'C: queda el interés del mes 2, que ya empezó (vence el 10/07)');
-- Paga 50 el 20/07 cuando ya venció el mes 2 (10/07) y empezó el mes 3
CALL sp_registrar_pago(@C, '2026-07-20', 50.00, NULL, 1, @pc2);
CALL t_assert((SELECT monto FROM cargo_interes WHERE id_pago_origen = @pc2 AND tipo = 'MORA') = 25.00,
              'C: 10 días de atraso desde el 10/07 = 25.00 de mora');
CALL t_assert(fn_interes_pendiente(@C) = 125.00, 'C / RN-04: queda debiendo 25 del mes 2 + 25 de mora + 75 del mes 3 = 125');

-- =====================================================================
-- CASO F · Cierre automático y anulación de un pago
-- =====================================================================
INSERT INTO prestamo (id_cliente, id_titular, capital_total, tasa_cliente, fecha_desembolso, fecha_primer_cobro, id_usuario_registro)
VALUES (4, 4, 300.00, 0.1500, '2026-06-01', '2026-07-01', 4);
SET @F = LAST_INSERT_ID();
CALL sp_registrar_pago(@F, '2026-07-01', 345.00, 'Canceló todo', 4, @pf1);
CALL t_assert(fn_estado_codigo(@F) = 'TERMINADO', 'F / RN-05: pagar 45 de interés + 300 de capital lo cierra solo');
CALL sp_anular_pago(@pf1, 'Monto mal digitado', 4);
CALL t_assert(fn_estado_codigo(@F) = 'ACTIVO' AND fn_capital_pendiente(@F) = 300.00 AND fn_interes_pendiente(@F) = 45.00,
              'F / RF-28: al anular el pago el préstamo vuelve a ACTIVO con 300 de capital y 45 de interés');
CALL sp_registrar_pago(@F, '2026-07-01', 345.00, 'Canceló todo (corregido)', 4, @pf2);
CALL t_assert(fn_estado_codigo(@F) = 'TERMINADO', 'F: el pago corregido lo vuelve a cerrar');

-- =====================================================================
-- CASO G · Paga todo el día de vencimiento pero se registra al día siguiente
-- =====================================================================
INSERT INTO prestamo (id_cliente, id_titular, capital_total, tasa_cliente, fecha_desembolso, fecha_primer_cobro, id_usuario_registro)
VALUES (6, 2, 400.00, 0.1000, '2026-09-15', '2026-10-15', 2);
SET @G = LAST_INSERT_ID();
CALL sp_devengar_intereses('2026-10-16', 1);   -- el devengo diario ya creó el mes 2
CALL t_assert((SELECT COUNT(*) FROM periodo_cobro WHERE id_prestamo = @G) = 2, 'G: el devengo del 16/10 abrió el mes 2');
CALL sp_registrar_pago(@G, '2026-10-15', 440.00, 'Canceló en su fecha', 2, @pg1);
CALL t_assert(fn_estado_codigo(@G) = 'TERMINADO' AND fn_interes_pendiente(@G) = 0,
              'G: no se le cobra el mes 2 porque pagó todo en su fecha de cobro');

-- =====================================================================
-- CASO D · Cambio de fecha de cobro (RN-02): Jasmín titular, 600 al 15 %
-- =====================================================================
INSERT INTO prestamo (id_cliente, id_titular, capital_total, tasa_cliente, fecha_desembolso, fecha_primer_cobro, id_usuario_registro)
VALUES (5, 4, 600.00, 0.1500, CURDATE() - INTERVAL 10 DAY, CURDATE() + INTERVAL 20 DAY, 4);
SET @D = LAST_INSERT_ID();
CALL t_espera_error(CONCAT('CALL sp_cambiar_fecha_cobro(', @D, ', CURDATE() + INTERVAL 25 DAY, ''x'', 2)'), 'Solo el titular');
CALL sp_cambiar_fecha_cobro(@D, CURDATE() + INTERVAL 25 DAY, 'El cliente cobra su sueldo 5 días después', 4);
CALL t_assert((SELECT monto FROM cargo_interes c JOIN periodo_cobro pc USING (id_periodo)
                WHERE pc.id_prestamo = @D AND c.tipo = 'CAMBIO_FECHA') = 15.00,
              'D / RN-02: 5 días extra = 600 x 0.5 % x 5 = 15.00, para la titular');
CALL t_assert((SELECT fecha_vencimiento FROM periodo_cobro WHERE id_prestamo = @D AND numero = 1) = CURDATE() + INTERVAL 25 DAY,
              'D: la fecha de cobro quedó 5 días después');

-- =====================================================================
-- CASO E · Incobrable (RS-05): Jeremy titular 800 al 15 %, Roxana socia con 200 al 15 %
-- =====================================================================
INSERT INTO prestamo (id_cliente, id_titular, capital_total, tasa_cliente, fecha_desembolso, fecha_primer_cobro, id_usuario_registro)
VALUES (7, 1, 800.00, 0.1500, '2026-08-01', '2026-09-01', 1);
SET @E = LAST_INSERT_ID();
INSERT INTO fondeo_socio (id_prestamo, id_socio, capital_aportado, tasa_socio) VALUES (@E, 3, 200.00, 0.1500);
CALL sp_declarar_incobrable(@E, 'El cliente dejó de contestar', 1);
CALL t_assert(fn_estado_codigo(@E) = 'INCOBRABLE', 'E: el préstamo queda INCOBRABLE');
CALL t_assert((SELECT monto FROM obligacion_socio o JOIN fondeo_socio f USING (id_fondeo)
                WHERE f.id_prestamo = @E AND o.origen = 'CAPITAL_INCOBRABLE') = 200.00,
              'E / RS-05: Jeremy le debe a Roxana sus 200 de capital');
CALL t_assert((SELECT COUNT(*) FROM obligacion_socio o JOIN fondeo_socio f USING (id_fondeo)
                WHERE f.id_prestamo = @E AND o.origen = 'INTERES_MENSUAL') =
              (SELECT COUNT(*) FROM periodo_cobro WHERE id_prestamo = @E),
              'E / RS-02: Roxana cobra su interés de cada mes ya empezado, aunque el cliente no pagó');
CALL sp_registrar_pago(@E, CURDATE(), 100.00, 'Recuperación parcial', 1, @pe1);
CALL t_assert((SELECT COUNT(*) FROM obligacion_socio o JOIN fondeo_socio f USING (id_fondeo)
                WHERE f.id_prestamo = @E AND o.origen = 'DEVOLUCION_CAPITAL') = 0,
              'E: lo que se recupere después es del titular (el socio ya tiene su deuda)');

-- =====================================================================
-- CASO H · Tope de la mora (v2.1): 200 al 15 %, nunca pagó desde julio
-- La mora del mes 1 corre del 01/07 al 01/08 (siguiente cobro) y ahí se detiene: 200 x 0.5 % x 31 = 31.00
-- =====================================================================
INSERT INTO prestamo (id_cliente, id_titular, capital_total, tasa_cliente, fecha_desembolso, fecha_primer_cobro, id_usuario_registro)
VALUES (8, 1, 200.00, 0.1500, '2026-06-01', '2026-07-01', 1);
SET @H = LAST_INSERT_ID();
CALL sp_devengar_intereses('2026-11-20', 1);
CALL t_assert(fn_mora_proyectada(@H, '2026-11-20') = 31.00, 'H: la mora se detiene en la siguiente fecha de cobro (31 días = 31.00)');
CALL sp_registrar_pago(@H, '2026-11-20', 30.00, NULL, 1, @ph1);
CALL t_assert((SELECT monto FROM cargo_interes WHERE id_pago_origen = @ph1 AND tipo = 'MORA') = 31.00
              AND (SELECT fecha_hasta FROM cargo_interes WHERE id_pago_origen = @ph1 AND tipo = 'MORA') = '2026-08-01',
              'H: el cargo de mora llega solo hasta el 01/08');
CALL t_assert(fn_mora_proyectada(@H, '2026-11-20') = 0.00, 'H: el mismo mes atrasado no vuelve a generar mora');

-- =====================================================================
-- VALIDACIONES: lo que la base debe rechazar
-- =====================================================================
INSERT INTO prestamo (id_cliente, id_titular, capital_total, tasa_cliente, fecha_desembolso, fecha_primer_cobro, id_usuario_registro)
VALUES (8, 1, 100.00, 0.1500, '2026-11-01', '2026-12-01', 1);
SET @V = LAST_INSERT_ID();
CALL t_espera_error(CONCAT('INSERT INTO fondeo_socio (id_prestamo, id_socio, capital_aportado, tasa_socio) VALUES (', @V, ', 1, 50, 0.10)'),
                    'el titular no puede ser socio');
CALL t_espera_error(CONCAT('INSERT INTO fondeo_socio (id_prestamo, id_socio, capital_aportado, tasa_socio) VALUES (', @V, ', 2, 50, 0.20)'),
                    'RS-06');
INSERT INTO fondeo_socio (id_prestamo, id_socio, capital_aportado, tasa_socio) VALUES (@V, 2, 60.00, 0.1000);
CALL t_espera_error(CONCAT('INSERT INTO fondeo_socio (id_prestamo, id_socio, capital_aportado, tasa_socio) VALUES (', @V, ', 3, 50, 0.10)'),
                    'supera el capital');
CALL t_espera_error(CONCAT('INSERT INTO pago (id_prestamo, fecha_pago, monto_recibido, id_usuario_registro) VALUES (', @A, ', CURDATE(), 10, 3)'),
                    'sp_registrar_pago');
CALL t_espera_error(CONCAT('DELETE FROM pago WHERE id_pago = ', @pa1), 'no se eliminan');
CALL t_espera_error(CONCAT('UPDATE pago SET monto_recibido = 1 WHERE id_pago = ', @pa1), 'no se modifica');
CALL t_espera_error(CONCAT('CALL sp_registrar_pago(', @A, ', CURDATE(), 10, NULL, 4, @x)'), 'Solo el titular');
CALL t_espera_error(CONCAT('CALL sp_registrar_pago(', @A, ', ''2026-02-06'', 10, NULL, 3, @x)'), 'período posterior');
CALL t_espera_error(CONCAT('CALL sp_registrar_pago(', @A, ', CURDATE() + INTERVAL 1 DAY, 10, NULL, 3, @x)'), 'entre el desembolso y hoy');
CALL t_espera_error(CONCAT('UPDATE prestamo SET id_estado = 2 WHERE id_prestamo = ', @A), 'procedimientos del sistema');
CALL t_espera_error(CONCAT('INSERT INTO cliente (dni, nombres, id_usuario_registro) VALUES (''45678912'', ''Otra'', 1)'), 'Duplicate');
CALL t_espera_error(CONCAT('UPDATE obligacion_socio SET monto = 1 WHERE id_obligacion = 1'), 'PENDIENTE a LIQUIDADA');
CALL t_espera_error('INSERT INTO prestamo (id_cliente, id_titular, capital_total, tasa_cliente, fecha_desembolso, fecha_primer_cobro, id_usuario_registro) VALUES (8, 1, 100, 0.15, ''2026-11-01'', ''2027-01-15'', 1)',
                    'como máximo 45 días');
CALL sp_anular_prestamo(@V, 'Registrado por error', 1);
CALL t_assert(fn_estado_codigo(@V) = 'ANULADO', 'V: un préstamo sin pagos se puede anular');

-- Devengo de hoy para dejar todo al día
CALL sp_devengar_intereses(CURDATE(), 1);

DROP PROCEDURE t_assert;
DROP PROCEDURE t_espera_error;

-- ---------------------------------------------------------------------
-- Resultado: así se ven las vistas principales
-- ---------------------------------------------------------------------
SELECT id_prestamo, cliente, titular_codigo, estado, capital_total, capital_socios, capital_pendiente,
       interes_pendiente, mora_proyectada, fecha_proximo_cobro, dias_atraso
  FROM v_prestamo_resumen ORDER BY id_prestamo;
SELECT * FROM v_cuenta_entre_familiares;
SELECT codigo, capital_propio_en_calle, capital_en_prestamos_de_otros, interes_cobrado_a_clientes,
       interes_que_paga_a_socios, interes_ganado_como_socio, ganancia_neta, por_cobrar_a_familia, por_pagar_a_familia
  FROM v_dashboard_usuario;
SELECT * FROM v_dashboard_global;
