# =====================================================================
# Sistema de Prestamos - configuracion segura (ejecutar UNA vez)
#   1. Crea en MariaDB los usuarios prestamos_app y prestamos_respaldo con claves aleatorias,
#      para que el backend deje de usar root.
#   2. Guarda esas claves en %USERPROFILE%\.prestamos\ (fuera de OneDrive).
#   3. Ofrece programar el respaldo diario en el Programador de tareas de Windows.
# Uso: clic derecho en configurar.bat > Ejecutar (o: powershell -ExecutionPolicy Bypass -File configurar.ps1)
# =====================================================================
$ErrorActionPreference = 'Stop'
$scripts = Split-Path -Parent $MyInvocation.MyCommand.Path
$raiz = Split-Path -Parent $scripts
$mysqlBin = if ($env:XAMPP_MYSQL) { $env:XAMPP_MYSQL } else { 'C:\xampp\mysql\bin' }
$mysql = Join-Path $mysqlBin 'mysql.exe'
if (-not (Test-Path $mysql)) {
    Write-Host "No se encontro $mysql. Defina XAMPP_MYSQL con la carpeta bin de MariaDB." -ForegroundColor Red
    exit 1
}

function Nueva-Clave([int]$largo = 24) {
    $letras = 'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789'
    $bytes = New-Object byte[] $largo
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    -join ($bytes | ForEach-Object { $letras[$_ % $letras.Length] })
}

Write-Host ''
Write-Host 'Configuracion segura del Sistema de Prestamos' -ForegroundColor Cyan
$segura = Read-Host 'Clave de root de MariaDB (si XAMPP no tiene clave, solo presione Enter)' -AsSecureString
$root = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($segura))

$claveApp = Nueva-Clave
$claveRespaldo = Nueva-Clave
$sql = (Get-Content (Join-Path $raiz 'database_v2\03_usuarios_aplicacion.sql') -Raw -Encoding UTF8)
$sql = $sql.Replace('__CLAVE_APP__', $claveApp).Replace('__CLAVE_RESPALDO__', $claveRespaldo)

$argsMysql = @('-u', 'root', '--default-character-set=utf8mb4')
if ($root) { $argsMysql += "-p$root" }
$sql | & $mysql @argsMysql
if ($LASTEXITCODE -ne 0) { Write-Host 'MariaDB rechazo la configuracion. Revise que XAMPP este encendido y la clave de root.' -ForegroundColor Red; exit 1 }

$datos = Join-Path $env:USERPROFILE '.prestamos'
New-Item -ItemType Directory -Force -Path $datos | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText((Join-Path $datos 'application.yml'), @"
# Creado por scripts\configurar.ps1. No lo comparta: tiene la clave de la base de datos.
spring:
  datasource:
    username: prestamos_app
    password: "$claveApp"
"@, $utf8)
[IO.File]::WriteAllText((Join-Path $datos 'respaldo.cnf'), "[client]`r`nuser=prestamos_respaldo`r`npassword=$claveRespaldo`r`n", $utf8)
Write-Host "Listo: el backend ahora entra a la base como prestamos_app (claves en $datos)." -ForegroundColor Green

$r = Read-Host 'Programar el respaldo automatico todos los dias a las 9:00 p. m.? (S/N)'
if ($r -match '^[sS]') {
    $bat = Join-Path $scripts 'respaldo.bat'
    # v2.4: si la PC estaba apagada a las 21:00, corre en cuanto se encienda (StartWhenAvailable), tambien con bateria.
    $accion = New-ScheduledTaskAction -Execute $bat -Argument '/silencioso' -WorkingDirectory $scripts
    $disparo = New-ScheduledTaskTrigger -Daily -At '21:00'
    $ajustes = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 10)
    Register-ScheduledTask -TaskName 'Prestamos - respaldo diario' -Action $accion -Trigger $disparo -Settings $ajustes -Force | Out-Null
    Write-Host 'Respaldo diario programado (Programador de tareas > "Prestamos - respaldo diario").' -ForegroundColor Green
}
& (Join-Path $scripts 'respaldo.bat') /silencioso
Write-Host ''
Write-Host 'Reinicie el backend (scripts\iniciar.bat) para que use la nueva configuracion.' -ForegroundColor Yellow
Read-Host 'Presione Enter para cerrar'
