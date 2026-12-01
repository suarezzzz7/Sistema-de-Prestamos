-- =====================================================================
-- SISTEMA DE PRÉSTAMOS FAMILIAR · 03_usuarios_aplicacion.sql
-- Crea dos usuarios de MariaDB con lo mínimo que necesitan, para no usar root:
--   prestamos_app      el backend: leer, insertar, actualizar y ejecutar procedimientos.
--                      NO puede borrar tablas ni filas (DROP/DELETE/ALTER).
--   prestamos_respaldo scripts/respaldo.bat: solo leer para copiar la base.
-- Lo ejecuta scripts/configurar.ps1, que cambia las dos claves por unas aleatorias.
-- =====================================================================
CREATE USER IF NOT EXISTS 'prestamos_app'@'localhost' IDENTIFIED BY '__CLAVE_APP__';
ALTER USER 'prestamos_app'@'localhost' IDENTIFIED BY '__CLAVE_APP__';
GRANT SELECT, INSERT, UPDATE, EXECUTE ON prestamos_familiar.* TO 'prestamos_app'@'localhost';

CREATE USER IF NOT EXISTS 'prestamos_respaldo'@'localhost' IDENTIFIED BY '__CLAVE_RESPALDO__';
ALTER USER 'prestamos_respaldo'@'localhost' IDENTIFIED BY '__CLAVE_RESPALDO__';
GRANT SELECT, SHOW VIEW, TRIGGER, LOCK TABLES, EVENT, EXECUTE ON prestamos_familiar.* TO 'prestamos_respaldo'@'localhost';
GRANT SELECT ON mysql.proc TO 'prestamos_respaldo'@'localhost';
FLUSH PRIVILEGES;
