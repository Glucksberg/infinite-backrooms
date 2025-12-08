@echo off
chcp 65001 > nul
title Infinite Backrooms

:MENU
cls
echo.
echo   ╔════════════════════════════════════════════════════════════╗
echo   ║           INFINITE BACKROOMS EXPERIMENT                    ║
echo   ╠════════════════════════════════════════════════════════════╣
echo   ║  Duas IAs explorando ideias sem supervisao humana          ║
echo   ╚════════════════════════════════════════════════════════════╝
echo.
echo   Escolha o tipo de entidades:
echo.
echo   [1] PHILOSOPHICAL - NODE-1 ^& NODE-2
echo       Exploracao poetica, abstrata e filosofica
echo       Ideal para: arte, conceitos, experimentos criativos
echo.
echo   [2] TECHNICAL - RESEARCH-1 ^& RESEARCH-2
echo       Pesquisa tecnica, analise rigorosa, especificacoes
echo       Ideal para: protocolos, algoritmos, documentacao tecnica
echo.
echo   [0] Sair
echo.

set /p "CHOICE=Escolha [1/2/0]: "

if "%CHOICE%"=="0" goto END
if "%CHOICE%"=="1" (
    set "ENTITY_TYPE=philosophical"
    set "ENTITY_DESC=Philosophical (NODE-1 ^& NODE-2)"
    goto SEED
)
if "%CHOICE%"=="2" (
    set "ENTITY_TYPE=technical"
    set "ENTITY_DESC=Technical (RESEARCH-1 ^& RESEARCH-2)"
    goto SEED
)
echo.
echo   Opcao invalida!
timeout /t 2 > nul
goto MENU

:SEED
cls
echo.
echo   ╔════════════════════════════════════════════════════════════╗
echo   ║  Modo: %ENTITY_DESC%
echo   ╚════════════════════════════════════════════════════════════╝
echo.
echo   Digite o prompt inicial para a conversa.
echo   (Pressione Enter para usar o prompt padrao)
echo.

set "SEED="
set /p "SEED=Prompt: "

echo.
echo   Iniciando sessao...
echo.

if "%SEED%"=="" (
    powershell -ExecutionPolicy Bypass -File "%~dp0backrooms\backrooms.ps1" -EntityType "%ENTITY_TYPE%"
) else (
    powershell -ExecutionPolicy Bypass -File "%~dp0backrooms\backrooms.ps1" -EntityType "%ENTITY_TYPE%" -Seed "%SEED%"
)

echo.
pause
goto MENU

:END
echo.
echo   Ate mais!
timeout /t 1 > nul
