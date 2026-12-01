# =====================================================================
# Sistema de Prestamos - sube el sistema (y, la primera vez, sus datos) al servidor de Oracle.
# Uso en PowerShell, desde la carpeta del proyecto:
#   Primera vez (con datos):  .\servidor\subir-al-servidor.ps1 -IP 123.45.67.89 -Llave "$HOME\Downloads\ssh-key.key" -ConDatos
#   Actualizaciones:          .\servidor\subir-al-servidor.ps1 -IP 123.45.67.89 -Llave "$HOME\Downloads\ssh-key.key"
# Con -ConDatos hace antes un respaldo nuevo de XAMPP (debe estar encendido) y sube ese archivo.
# No sube claves: las claves del servidor se crean en el servidor.
# =====================================================================
param(
    [Parameter(Mandatory = $true)][string]$IP,
    [Parameter(Mandatory = $true)][string]$Llave,
    [string]$Usuario = 'ubuntu',
    [switch]$ConDatos
)
$ErrorActionPreference = 'Stop'
$raiz = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not (Test-Path $Llave)) { Write-Host "No encuentro la llave $Llave" -ForegroundColor Red; exit 1 }

# OpenSSH de Windows rechaza la llave si otros usuarios de la PC pueden leerla.
icacls $Llave /inheritance:r /grant:r "$($env:USERNAME):R" | Out-Null

$paquete = Join-Path $env:TEMP 'prestamos-servidor.tar.gz'
Write-Host 'Empaquetando el codigo (sin node_modules, sin compilados, sin claves)...' -ForegroundColor Cyan
Push-Location $raiz
try {
    tar -czf $paquete `
        --exclude='backend/target' --exclude='frontend/node_modules' --exclude='frontend/dist' `
        --exclude='*.tsbuildinfo' --exclude='servidor/.env' --exclude='servidor/respaldos' `
        backend frontend database_v2 servidor
} finally { Pop-Location }
if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear el paquete.' }

$archivos = @($paquete)
if ($ConDatos) {
    Write-Host 'Sacando un respaldo nuevo de la base de la PC (XAMPP)...' -ForegroundColor Cyan
    & (Join-Path $raiz 'scripts\respaldo.bat') /silencioso
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo respaldar. Encienda MariaDB en XAMPP y repita.' }
    $ultimo = Get-ChildItem (Join-Path $raiz 'respaldos') -Filter 'prestamos_*.sql' | Sort-Object LastWriteTime | Select-Object -Last 1
    Write-Host "Respaldo a subir: $($ultimo.Name)"
    $archivos += $ultimo.FullName
}

Write-Host "Subiendo a $Usuario@$IP ..." -ForegroundColor Cyan
scp -i $Llave -o StrictHostKeyChecking=accept-new @archivos "$($Usuario)@$($IP):~/"
if ($LASTEXITCODE -ne 0) { throw 'La subida fallo. Revise la IP, la llave y que el puerto 22 este abierto.' }
Write-Host ''
Write-Host 'Subido. Siga con el paso siguiente de la guia (conectarse con ssh).' -ForegroundColor Green
if ($ConDatos) { Write-Host "Nombre del respaldo para instalar.sh: ~/$($ultimo.Name)" -ForegroundColor Yellow }
