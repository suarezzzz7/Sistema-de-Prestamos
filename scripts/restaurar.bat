@echo off
rem =====================================================================
rem Sistema de Prestamos - restaurar un respaldo
rem REEMPLAZA la base prestamos_familiar por el contenido del archivo elegido.
rem Antes de restaurar hace un respaldo de seguridad del estado actual.
rem Uso: arrastre un archivo .sql de la carpeta respaldos sobre este .bat
rem =====================================================================
setlocal
if "%~1"=="" (
  echo Arrastre sobre este archivo el respaldo .sql que quiere restaurar.
  pause
  exit /b 1
)
if not defined XAMPP_MYSQL set "XAMPP_MYSQL=C:\xampp\mysql\bin"
echo Se va a REEMPLAZAR la base prestamos_familiar con:
echo   %~1
set /p OK=Escriba SI para continuar: 
if /i not "%OK%"=="SI" (
  echo Cancelado.
  pause
  exit /b 1
)
echo Respaldo de seguridad del estado actual...
call "%~dp0respaldo.bat" /silencioso
if errorlevel 1 (
  echo No se pudo respaldar el estado actual: no se restaura nada.
  pause
  exit /b 1
)
set /p ROOTPW=Clave de root de MariaDB (Enter si no tiene): 
if "%ROOTPW%"=="" (
  "%XAMPP_MYSQL%\mysql.exe" -u root --default-character-set=utf8mb4 < "%~1"
) else (
  "%XAMPP_MYSQL%\mysql.exe" -u root -p%ROOTPW% --default-character-set=utf8mb4 < "%~1"
)
if errorlevel 1 (
  echo [ERROR] La restauracion fallo. El respaldo de seguridad esta en la carpeta respaldos.
) else (
  echo Restauracion terminada. Reinicie el backend.
)
pause
