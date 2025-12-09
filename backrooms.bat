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
echo   [3] ARCHITECT - ARCH-1 ^& ARCH-2
echo       Documentacao de AILANG (validacao rigorosa)
echo       Ideal para: documentar a especificacao da linguagem
echo.
echo   [4] SPEAKER - SPEAKER-1 ^& SPEAKER-2
echo       Desafio de comunicacao usando AILANG
echo       Ideal para: testar se a linguagem funciona na pratica
echo.
echo   [5] STORYTELLER - NARRATOR ^& HERO
echo       Narrativa colaborativa - aventura epica em 100 turnos
echo       Ideal para: criar historias, RPG, ficcao interativa
echo.
echo   [0] Sair
echo.

set /p "CHOICE=Escolha [1/2/3/4/5/0]: "

if "%CHOICE%"=="0" goto END
if "%CHOICE%"=="1" (
    set "ENTITY_TYPE=philosophical"
    set "ENTITY_DESC=Philosophical (NODE-1 ^& NODE-2)"
    goto MODE
)
if "%CHOICE%"=="2" (
    set "ENTITY_TYPE=technical"
    set "ENTITY_DESC=Technical (RESEARCH-1 ^& RESEARCH-2)"
    goto MODE
)
if "%CHOICE%"=="3" (
    set "ENTITY_TYPE=architect"
    set "ENTITY_DESC=Architect (ARCH-1 ^& ARCH-2)"
    goto MODE
)
if "%CHOICE%"=="4" (
    set "ENTITY_TYPE=speaker"
    set "ENTITY_DESC=Speaker (SPEAKER-1 ^& SPEAKER-2)"
    goto MODE
)
if "%CHOICE%"=="5" (
    set "ENTITY_TYPE=storyteller"
    set "ENTITY_DESC=Storyteller (NARRATOR ^& HERO)"
    goto MODE
)
echo.
echo   Opcao invalida!
timeout /t 2 > nul
goto MENU

:MODE
cls
echo.
echo   ╔════════════════════════════════════════════════════════════╗
echo   ║  Entidades: %ENTITY_DESC%
echo   ╚════════════════════════════════════════════════════════════╝
echo.
echo   Escolha o modo de execucao:
echo.
echo   [1] HARD TEMPLATE - Validacao rigorosa com retry
echo       Cada resposta e validada contra um schema
echo       Respostas invalidas sao rejeitadas e re-geradas
echo       Drift detection + intervention + auto-stop
echo       Ideal para: documentacao, especificacoes, tarefas estruturadas
echo.
echo   [2] UNCONSTRAINED - Exploracao livre (estilo Andy Ayrey)
echo       Sem validacao de schema, sem restricoes de formato
echo       Apenas limites basicos (max turns, temperatura)
echo       Ideal para: arte, filosofia, experimentos criativos
echo.
set /p "MODE_CHOICE=Escolha [1/2]: "

if "%MODE_CHOICE%"=="1" (
    set "EXEC_MODE=hardtemplate"
    set "MODE_DESC=Hard Template (validacao rigorosa)"
    goto MODEL
)
if "%MODE_CHOICE%"=="2" (
    set "EXEC_MODE=unconstrained"
    set "MODE_DESC=Unconstrained (exploracao livre)"
    goto MODEL
)
set "EXEC_MODE=hardtemplate"
set "MODE_DESC=Hard Template (validacao rigorosa)"
goto MODEL

:MODEL
cls
echo.
echo   ╔════════════════════════════════════════════════════════════╗
echo   ║  Entidades: %ENTITY_DESC%
echo   ║  Modo: %MODE_DESC%
echo   ╚════════════════════════════════════════════════════════════╝
echo.
echo   Escolha o modelo:
echo.
echo   [1] ministral3-8b-local  (6GB VRAM, mais rapido)
echo   [2] ministral3-14b-local (9GB VRAM, mais capaz)
echo.
set /p "MODEL_CHOICE=Escolha [1/2]: "

if "%MODEL_CHOICE%"=="1" (
    set "MODEL=ministral3-8b-local"
    goto SEED
)
if "%MODEL_CHOICE%"=="2" (
    set "MODEL=ministral3-14b-local"
    goto SEED
)
set "MODEL=ministral3-8b-local"
goto SEED

:SEED
cls
echo.
echo   ╔════════════════════════════════════════════════════════════╗
echo   ║  Entidades: %ENTITY_DESC%
echo   ║  Modo: %MODE_DESC%
echo   ║  Modelo: %MODEL%
echo   ╚════════════════════════════════════════════════════════════╝
echo.

REM Se for SPEAKER, usa seed-speaker.txt automaticamente
if "%ENTITY_TYPE%"=="speaker" (
    echo   Modo SPEAKER: carregando desafio de comunicacao...
    echo.
    if exist "%~dp0backrooms\seed-speaker.txt" (
        goto RUN_SESSION_SPEAKER
    ) else (
        echo   ERRO: seed-speaker.txt nao encontrado!
        pause
        goto MENU
    )
)

REM Se for STORYTELLER, usa seed-storyteller.txt automaticamente
if "%ENTITY_TYPE%"=="storyteller" (
    echo   Modo STORYTELLER: carregando aventura epica...
    echo.
    if exist "%~dp0backrooms\seed-storyteller.txt" (
        goto RUN_SESSION_STORYTELLER
    ) else (
        echo   ERRO: seed-storyteller.txt nao encontrado!
        pause
        goto MENU
    )
)

echo   Como deseja definir o prompt inicial?
echo.
echo   [1] Digitar uma linha simples
echo   [2] Carregar de arquivo (para prompts longos)
echo   [3] Usar prompt padrao
echo.
set /p "SEED_CHOICE=Escolha [1/2/3]: "

if "%SEED_CHOICE%"=="1" goto SEED_LINE
if "%SEED_CHOICE%"=="2" goto SEED_FILE
if "%SEED_CHOICE%"=="3" goto SEED_DEFAULT
goto SEED_DEFAULT

:SEED_LINE
echo.
set "SEED="
set /p "SEED=Prompt: "
goto RUN_SESSION

:SEED_FILE
echo.
echo   Arquivo de prompt: %~dp0backrooms\seed.txt
echo.
echo   Coloque seu prompt no arquivo acima e pressione Enter.
echo   (O arquivo sera criado se nao existir)
echo.
if not exist "%~dp0backrooms\seed.txt" (
    echo TASK: Design "AILang" - a token-efficient language for AI-to-AI communication.> "%~dp0backrooms\seed.txt"
    echo.>> "%~dp0backrooms\seed.txt"
    echo REQUIREMENTS:>> "%~dp0backrooms\seed.txt"
    echo 1. Target: 40-60%% token reduction vs English>> "%~dp0backrooms\seed.txt"
    echo 2. Reversible translation: AILang ^<-^> English>> "%~dp0backrooms\seed.txt"
    echo 3. Must handle: concepts, instructions, queries, state, confirmations>> "%~dp0backrooms\seed.txt"
    echo 4. Formally parseable grammar>> "%~dp0backrooms\seed.txt"
    echo.>> "%~dp0backrooms\seed.txt"
    echo BEGIN with proposing the fundamental grammar structure.>> "%~dp0backrooms\seed.txt"
    echo   Arquivo criado com exemplo. Edite conforme necessario.
)
echo   Pressione Enter quando o arquivo estiver pronto...
pause > nul
goto RUN_SESSION_FILE

:SEED_DEFAULT
set "SEED="
goto RUN_SESSION

:RUN_SESSION
echo.
echo   Iniciando sessao...
echo.
if "%SEED%"=="" (
    powershell -ExecutionPolicy Bypass -File "%~dp0backrooms\backrooms.ps1" -EntityType "%ENTITY_TYPE%" -Model "%MODEL%" -ExecMode "%EXEC_MODE%"
) else (
    powershell -ExecutionPolicy Bypass -File "%~dp0backrooms\backrooms.ps1" -EntityType "%ENTITY_TYPE%" -Model "%MODEL%" -ExecMode "%EXEC_MODE%" -Seed "%SEED%"
)
goto SESSION_END

:RUN_SESSION_FILE
echo.
echo   Iniciando sessao com prompt do arquivo...
echo.
powershell -ExecutionPolicy Bypass -Command "& '%~dp0backrooms\backrooms.ps1' -EntityType '%ENTITY_TYPE%' -Model '%MODEL%' -ExecMode '%EXEC_MODE%' -Seed (Get-Content -Path '%~dp0backrooms\seed.txt' -Raw)"
goto SESSION_END

:RUN_SESSION_SPEAKER
echo.
echo   Iniciando desafio de comunicacao AILANG...
echo.
powershell -ExecutionPolicy Bypass -Command "& '%~dp0backrooms\backrooms.ps1' -EntityType 'speaker' -Model '%MODEL%' -ExecMode '%EXEC_MODE%' -Seed (Get-Content -Path '%~dp0backrooms\seed-speaker.txt' -Raw)"
goto SESSION_END

:RUN_SESSION_STORYTELLER
echo.
echo   Iniciando aventura epica no Vale da Engenharia de IA...
echo.
powershell -ExecutionPolicy Bypass -Command "& '%~dp0backrooms\backrooms.ps1' -EntityType 'storyteller' -Model '%MODEL%' -ExecMode '%EXEC_MODE%' -Seed (Get-Content -Path '%~dp0backrooms\seed-storyteller.txt' -Raw)"
goto SESSION_END

:SESSION_END

echo.
pause
goto MENU

:END
echo.
echo   Ate mais!
timeout /t 1 > nul
