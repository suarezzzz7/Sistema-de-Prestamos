# =====================================================================
# Sistema de Prestamos - baja a esta PC los respaldos diarios del servidor.
# Quedan en respaldos\servidor\ (dentro de OneDrive, asi hay una tercera copia en la nube).
# Hagalo una vez por semana, o programelo en el Programador de tareas.
#   .\servidor\bajar-respaldos.ps1 -IP 123.45.67.89 -Llave "$HOME\Downloads\ssh-key.key"
# =====================================================================
param(
    [Parameter(Mandatory = $true)][string]$IP,
    [Parameter(Mandatory = $true)][string]$Llave,
    [string]$Usuario = 'ubuntu'
)
$ErrorActionPreference = 'Stop'
$raiz = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$destino = Join-Path $raiz 'respaldos\servidor'
New-Item -ItemType Directory -Force -Path $destino | Out-Null
scp -i $Llave -p -o StrictHostKeyChecking=accept-new "$($Usuario)@$($IP):/opt/prestamos/servidor/respaldos/*.sql.gz" "$destino\"
if ($LASTEXITCODE -ne 0) { throw 'No se pudieron bajar los respaldos.' }
$n = (Get-ChildItem $destino -Filter '*.sql.gz').Count
Write-Host "Listo: $n respaldos en $destino" -ForegroundColor Green
