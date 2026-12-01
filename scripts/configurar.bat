@echo off
rem Ejecuta configurar.ps1 sin cambiar la politica de PowerShell del equipo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0configurar.ps1"
