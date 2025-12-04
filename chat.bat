@echo off
chcp 65001 >nul
setlocal EnableDelayedExpansion

:: Gera caractere ESC para cores ANSI
for /f %%a in ('echo prompt $E ^| cmd') do set "ESC=%%a"

:: Cores ANSI
set "CYAN=%ESC%[36m"
set "RESET=%ESC%[0m"

echo.
echo %CYAN%██╗  ██╗██╗███╗   ██╗██╗  ██╗ ██████╗ %RESET%
echo %CYAN%██║ ██╔╝██║████╗  ██║██║  ██║██╔═══██╗%RESET%
echo %CYAN%█████╔╝ ██║██╔██╗ ██║███████║██║   ██║%RESET%
echo %CYAN%██╔═██╗ ██║██║╚██╗██║██╔══██║██║   ██║%RESET%
echo %CYAN%██║  ██╗██║██║ ╚████║██║  ██║╚██████╔╝%RESET%
echo %CYAN%╚═╝  ╚═╝╚═╝╚═╝  ╚═══╝╚═╝  ╚═╝ ╚═════╝ %RESET%
echo.
echo  ╔════════════════════════════════════════╗
echo  ║       Escolha o modelo para chat       ║
echo  ╠════════════════════════════════════════╣
echo  ║  [1] Ministral 3 8B   (leve, rapido)   ║
echo  ║  [2] Ministral 3 14B  (mais capaz)     ║
echo  ║  [3] Mistral NeMo 12B (antigo)         ║
echo  ╚════════════════════════════════════════╝
echo.

choice /c 123 /n /m "Opcao: "

if errorlevel 3 (
    set "MODEL=nemo-12b-local"
) else if errorlevel 2 (
    set "MODEL=ministral3-14b-local"
) else (
    set "MODEL=ministral3-8b-local"
)

echo.
echo Iniciando %MODEL%...
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0make.ps1" chat -Name %MODEL%
