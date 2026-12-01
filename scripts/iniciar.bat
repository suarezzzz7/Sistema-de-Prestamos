@echo off
rem =====================================================================
rem Sistema de Prestamos - iniciar
rem Compila la app web y arranca el backend, que la sirve en el puerto 8080:
rem   En la PC:      http://localhost:8080
rem   En el celular: http://IP-DE-LA-PC:8080  (misma red Wi-Fi) o la direccion de Tailscale
rem Requisitos: XAMPP (MariaDB) encendido, JDK 21 y Node 20+.
rem =====================================================================
setlocal
cd /d "%~dp0..\frontend"
if not exist node_modules (
  echo Instalando dependencias de la app web...
  call npm install || goto error
)
echo Compilando la app web...
call npm run build || goto error
cd /d "%~dp0..\backend"
echo Iniciando el backend (Ctrl+C para detenerlo)...
rem Con ruta completa: en Windows con NoDefaultCurrentDirectoryInExePath, "mvnw.cmd" solo no se encuentra.
call "%~dp0..\backend\mvnw.cmd" -q spring-boot:run
goto :eof
:error
echo [ERROR] No se pudo compilar la app web.
pause
exit /b 1
