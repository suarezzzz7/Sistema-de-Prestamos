@echo off
rem =====================================================================
rem Sistema de Prestamos - respaldo de la base prestamos_familiar
rem Deja un archivo .sql en la carpeta "respaldos" (junto a backend y frontend) y borra los
rem de mas de 30 dias. Como la carpeta esta en OneDrive, tambien queda una copia en la nube.
rem Uso: doble clic, o programado con configurar.bat.  /silencioso = sin pausa al final.
rem v2.4: si MariaDB (XAMPP) esta apagado lo enciende; verifica que el archivo termine con
rem "Dump completed" (si no, lo borra) y anota cada intento en respaldos\respaldo.log.
rem =====================================================================
setlocal
set "RAIZ=%~dp0.."
if not defined XAMPP_MYSQL set "XAMPP_MYSQL=C:\xampp\mysql\bin"
set "DESTINO=%RAIZ%\respaldos"
if not exist "%DESTINO%" mkdir "%DESTINO%"
set "LOG=%DESTINO%\respaldo.log"
for /f %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd_HHmm"') do set "FECHA=%%i"
set "ARCHIVO=%DESTINO%\prestamos_%FECHA%.sql"
set "CNF=%USERPROFILE%\.prestamos\respaldo.cnf"
if exist "%CNF%" (
  set "CRED=--defaults-extra-file=%CNF%"
) else (
  set "CRED=-u root"
)

rem MariaDB de XAMPP no arranca solo con Windows: si esta apagado, se enciende en segundo plano.
tasklist /fi "imagename eq mysqld.exe" 2>nul | find /i "mysqld.exe" >nul
if errorlevel 1 (
  if exist "%XAMPP_MYSQL%\mysqld.exe" (
    echo %date% %time% MariaDB estaba apagado: se enciende para el respaldo.>> "%LOG%"
    start "" /b "%XAMPP_MYSQL%\mysqld.exe" --defaults-file="%XAMPP_MYSQL%\my.ini" --standalone
    powershell -NoProfile -Command "foreach($i in 1..30){ if((Test-NetConnection 127.0.0.1 -Port 3306 -InformationLevel Quiet -WarningAction SilentlyContinue)){ exit 0 }; Start-Sleep 1 }; exit 1" >nul
  )
)

"%XAMPP_MYSQL%\mysqldump.exe" %CRED% --single-transaction --routines --triggers --events --default-character-set=utf8mb4 --databases prestamos_familiar > "%ARCHIVO%"
if errorlevel 1 goto fallo
rem Un respaldo sano termina con la marca "Dump completed".
powershell -NoProfile -Command "if ((Get-Content -LiteralPath '%ARCHIVO%' -Tail 3) -match 'Dump completed') { exit 0 } else { exit 1 }"
if errorlevel 1 goto fallo

powershell -NoProfile -Command "Get-ChildItem -Path '%DESTINO%' -Filter 'prestamos_*.sql' | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-30) } | Remove-Item -Force"
echo %date% %time% OK %ARCHIVO%>> "%LOG%"
echo Respaldo creado: %ARCHIVO%
if /i not "%~1"=="/silencioso" pause
exit /b 0

:fallo
echo %date% %time% [ERROR] respaldo incompleto o fallido (MariaDB encendido? clave en %CNF%?)>> "%LOG%"
echo [ERROR] No se pudo hacer el respaldo (o quedo incompleto). Revise que MariaDB ^(XAMPP^) este encendido.
del "%ARCHIVO%" 2>nul
if /i not "%~1"=="/silencioso" pause
exit /b 1
