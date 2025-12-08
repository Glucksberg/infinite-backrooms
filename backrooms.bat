@echo off
chcp 65001 > nul
title Infinite Backrooms

echo.
echo   ╔════════════════════════════════════════════╗
echo   ║       INFINITE BACKROOMS EXPERIMENT        ║
echo   ╠════════════════════════════════════════════╣
echo   ║  Duas IAs explorando o vazio infinito      ║
echo   ╚════════════════════════════════════════════╝
echo.

set /p "SEED=Digite o prompt inicial (ou Enter para padrao): "

if "%SEED%"=="" (
    powershell -ExecutionPolicy Bypass -File "%~dp0backrooms\backrooms.ps1"
) else (
    powershell -ExecutionPolicy Bypass -File "%~dp0backrooms\backrooms.ps1" -Seed "%SEED%"
)

echo.
pause
