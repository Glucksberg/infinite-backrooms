@echo off
chcp 65001 >nul

echo.
echo  ╔════════════════════════════════════════╗
echo  ║     Escolha o modelo para monitorar    ║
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
echo Monitorando %MODEL%...
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\watch.ps1" -Model %MODEL% -Interval 2
