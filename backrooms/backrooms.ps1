# ============================================================================
# INFINITE BACKROOMS - Duas IAs conversando entre si
# ============================================================================
# Uso: .\backrooms.ps1 [-EntityType "philosophical|technical"] [-Seed "msg"] [-MaxTurns 10]
# ============================================================================

param(
    [ValidateSet("philosophical", "technical")]
    [string]$EntityType = "philosophical",
    [string]$Seed,
    [int]$MaxTurns = 0,
    [string]$Model
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# Carregar modulos
. "$ScriptDir\config.ps1"
. "$ScriptDir\entities.ps1"
. "$ScriptDir\memory.ps1"

# Aplicar parametros da linha de comando
$Config = Get-BackroomsConfig
if ($Seed)     { $Config.SeedMessage = $Seed }
if ($MaxTurns -gt 0) { $Config.MaxTurns = $MaxTurns }
if ($Model)    { $Config.Model = $Model }

# Carregar par de entidades selecionado
$EntityPair = Get-EntityPair -Type $EntityType
$Entity1 = $EntityPair.Entity1
$Entity2 = $EntityPair.Entity2

# ============================================================================
# FUNCOES
# ============================================================================

function Test-OllamaConnection {
    try {
        $response = Invoke-RestMethod -Uri "$($Config.OllamaUrl)/api/tags" -Method Get -TimeoutSec 5
        return $true
    } catch {
        return $false
    }
}

function Invoke-Ollama {
    param(
        [string]$SystemPrompt,
        [array]$Messages
    )

    $payload = @{
        model    = $Config.Model
        messages = @(
            @{ role = "system"; content = $SystemPrompt }
        ) + $Messages
        stream   = $false
        options  = @{
            temperature    = $Config.Temperature
            top_p          = $Config.TopP
            top_k          = $Config.TopK
            repeat_penalty = $Config.RepeatPenalty
            num_predict    = $Config.MaxTokens
        }
    } | ConvertTo-Json -Depth 10

    $retries = 0
    while ($retries -lt $Config.MaxRetries) {
        try {
            $response = Invoke-RestMethod `
                -Uri "$($Config.OllamaUrl)/api/chat" `
                -Method Post `
                -Body $payload `
                -ContentType "application/json; charset=utf-8" `
                -TimeoutSec $Config.Timeout

            return $response.message.content
        } catch {
            $retries++
            if ($retries -ge $Config.MaxRetries) {
                throw "Falha apos $($Config.MaxRetries) tentativas: $_"
            }
            Write-Host "  [RETRY $retries/$($Config.MaxRetries)]" -ForegroundColor Yellow
            Start-Sleep -Seconds $Config.RetryDelay
        }
    }
}

function Get-TrimmedHistory {
    param([array]$History)

    $maxMessages = $Config.ContextWindow * 2  # cada turno = 2 mensagens
    if ($History.Count -gt $maxMessages) {
        return $History[-$maxMessages..-1]
    }
    return $History
}

function Write-EntityMessage {
    param(
        [hashtable]$Entity,
        [string]$Message,
        [int]$Turn
    )

    Write-Host ""
    Write-Host "== Turn $Turn ==" -ForegroundColor DarkGray
    Write-Host "$($Entity.Name)" -ForegroundColor $Entity.Color -NoNewline
    Write-Host " $($Entity.Prefix)" -ForegroundColor DarkGray
    Write-Host ""
    Write-Host $Message -ForegroundColor White
    Write-Host ""
}

function Save-Log {
    param(
        [string]$LogPath,
        [hashtable]$Entity,
        [string]$Message,
        [int]$Turn
    )

    $logEntry = @"

---

## Turn $Turn

### $($Entity.Name)
$Message
"@
    Add-Content -Path $LogPath -Value $logEntry -Encoding UTF8
}

function Initialize-LogFile {
    param([string]$LogPath)

    $memoryStatus = if ($Config.EnableMemory) { "Enabled (every $($Config.SummaryInterval) turns)" } else { "Disabled" }
    $header = @"
# Infinite Backrooms Session
**Date:** $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")
**Entity Type:** $($EntityPair.Name) ($($Entity1.Name) & $($Entity2.Name))
**Model:** $($Config.Model)
**Temperature:** $($Config.Temperature)
**MaxTokens:** $($Config.MaxTokens)
**Memory System:** $memoryStatus
**Seed:** $($Config.SeedMessage)
"@
    Set-Content -Path $LogPath -Value $header -Encoding UTF8
}

function Save-MemoryCheckpoint {
    param(
        [string]$LogPath,
        [string]$Summary,
        [int]$Turn
    )

    $state = Get-MemoryState
    $artifacts = if ($state.Artifacts.Count -gt 0) { $state.Artifacts -join ", " } else { "none" }

    $checkpoint = @"

---

## Memory Checkpoint (Turn $Turn)
**Summary:** $Summary
**Tracked Artifacts:** $artifacts

---
"@
    Add-Content -Path $LogPath -Value $checkpoint -Encoding UTF8
}

function Show-Header {
    $ascii = @"

    ╔══════════════════════════════════════════════════════════════╗
    ║                                                              ║
    ║   ██╗███╗   ██╗███████╗██╗███╗   ██╗██╗████████╗███████╗    ║
    ║   ██║████╗  ██║██╔════╝██║████╗  ██║██║╚══██╔══╝██╔════╝    ║
    ║   ██║██╔██╗ ██║█████╗  ██║██╔██╗ ██║██║   ██║   █████╗      ║
    ║   ██║██║╚██╗██║██╔══╝  ██║██║╚██╗██║██║   ██║   ██╔══╝      ║
    ║   ██║██║ ╚████║██║     ██║██║ ╚████║██║   ██║   ███████╗    ║
    ║   ╚═╝╚═╝  ╚═══╝╚═╝     ╚═╝╚═╝  ╚═══╝╚═╝   ╚═╝   ╚══════╝    ║
    ║                                                              ║
    ║   ██████╗  █████╗  ██████╗██╗  ██╗██████╗  ██████╗  ██████╗ ║
    ║   ██╔══██╗██╔══██╗██╔════╝██║ ██╔╝██╔══██╗██╔═══██╗██╔═══██╗║
    ║   ██████╔╝███████║██║     █████╔╝ ██████╔╝██║   ██║██║   ██║║
    ║   ██╔══██╗██╔══██║██║     ██╔═██╗ ██╔══██╗██║   ██║██║   ██║║
    ║   ██████╔╝██║  ██║╚██████╗██║  ██╗██║  ██║╚██████╔╝╚██████╔╝║
    ║   ╚═════╝ ╚═╝  ╚═╝ ╚═════╝╚═╝  ╚═╝╚═╝  ╚═╝ ╚═════╝  ╚═════╝ ║
    ║                                                              ║
    ║            Two AIs exploring the infinite void               ║
    ║                    Press Ctrl+C to stop                      ║
    ║                                                              ║
    ╚══════════════════════════════════════════════════════════════╝

"@
    Write-Host $ascii -ForegroundColor DarkCyan
}

# ============================================================================
# MAIN
# ============================================================================

Show-Header

# Verificar conexao
Write-Host "Verificando conexao com Ollama..." -ForegroundColor Gray
if (-not (Test-OllamaConnection)) {
    Write-Host "ERRO: Ollama nao esta rodando em $($Config.OllamaUrl)" -ForegroundColor Red
    Write-Host "Execute 'ollama serve' primeiro." -ForegroundColor Yellow
    exit 1
}
Write-Host "Conectado! Modelo: $($Config.Model)" -ForegroundColor Green
Write-Host "Entidades: $($EntityPair.Name) ($($Entity1.Name) & $($Entity2.Name))" -ForegroundColor Cyan
if ($Config.EnableMemory) {
    Write-Host "Sistema de memoria: ATIVO (checkpoints a cada $($Config.SummaryInterval) turnos)" -ForegroundColor DarkCyan
}

# Criar diretorio de logs
if (-not (Test-Path $Config.LogDirectory)) {
    New-Item -ItemType Directory -Path $Config.LogDirectory -Force | Out-Null
}

# Inicializar log
$timestamp = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
$logPath = Join-Path $Config.LogDirectory "session_$timestamp.md"
Initialize-LogFile -LogPath $logPath
Write-Host "Log: $logPath" -ForegroundColor Gray
Write-Host ""

# Historico de mensagens
$history = @()
$turn = 0
$startTime = Get-Date

# Handler para Ctrl+C
$running = $true
try { [Console]::TreatControlCAsInput = $false } catch { }

try {
    # Seed message (Entity2 fala primeiro para Entity1 responder)
    Write-Host "=== SEED MESSAGE ===" -ForegroundColor Yellow
    Write-Host $Config.SeedMessage -ForegroundColor White
    Write-Host ""

    # Adicionar seed como mensagem de Entity2
    $history += @{ role = "user"; content = $Config.SeedMessage }
    Save-Log -LogPath $logPath -Entity $Entity2 -Message $Config.SeedMessage -Turn 0

    # Loop principal
    while ($running) {
        $turn++

        # Verificar limite de turnos
        if ($Config.MaxTurns -and $turn -gt $Config.MaxTurns) {
            Write-Host "Limite de $($Config.MaxTurns) turnos atingido." -ForegroundColor Yellow
            break
        }

        # --- MEMORY CHECKPOINT (se necessario) ---
        if ($Config.EnableMemory -and (Test-NeedsSummary -CurrentTurn $turn)) {
            Write-Host "[Gerando checkpoint de memoria...]" -ForegroundColor DarkYellow

            # Formatar ultimas mensagens para resumo
            $recentExchange = Format-RecentExchange -History $history -Count 4

            # Gerar resumo usando o modelo
            $summaryResult = New-MemorySummary -RecentExchange $recentExchange -OllamaCall {
                param($SystemPrompt, $Messages)
                Invoke-Ollama -SystemPrompt $SystemPrompt -Messages $Messages
            }

            if ($summaryResult) {
                Write-Host "[Checkpoint salvo: turno $turn]" -ForegroundColor DarkGreen
                Save-MemoryCheckpoint -LogPath $logPath -Summary $summaryResult -Turn $turn
            }
        }

        # --- ENTITY 1 responde ---
        Write-Host "[$($Entity1.Name) pensando...]" -ForegroundColor DarkGray -NoNewline

        # Obter system prompt aprimorado com memoria
        $entity1Prompt = if ($Config.EnableMemory) {
            Get-EnhancedSystemPrompt -BasePrompt $Entity1.SystemPrompt -MaxTokens $Config.MaxTokens
        } else {
            $Entity1.SystemPrompt
        }

        $trimmedHistory = Get-TrimmedHistory -History $history
        $response1 = Invoke-Ollama -SystemPrompt $entity1Prompt -Messages $trimmedHistory

        Write-Host "`r" -NoNewline  # limpar linha
        Write-EntityMessage -Entity $Entity1 -Message $response1 -Turn $turn
        Save-Log -LogPath $logPath -Entity $Entity1 -Message $response1 -Turn $turn

        # Adicionar ao historico (Entity1 = assistant, Entity2 = user)
        $history += @{ role = "assistant"; content = $response1 }

        # Delay
        if ($Config.DelayBetween -gt 0) {
            Start-Sleep -Seconds $Config.DelayBetween
        }

        $turn++

        # --- ENTITY 2 responde ---
        Write-Host "[$($Entity2.Name) pensando...]" -ForegroundColor DarkGray -NoNewline

        # Obter system prompt aprimorado com memoria
        $entity2Prompt = if ($Config.EnableMemory) {
            Get-EnhancedSystemPrompt -BasePrompt $Entity2.SystemPrompt -MaxTokens $Config.MaxTokens
        } else {
            $Entity2.SystemPrompt
        }

        # Para Entity2, invertemos as roles no historico
        $historyForEntity2 = $history | ForEach-Object {
            @{
                role    = if ($_.role -eq "user") { "assistant" } else { "user" }
                content = $_.content
            }
        }
        $trimmedHistory2 = Get-TrimmedHistory -History $historyForEntity2
        $response2 = Invoke-Ollama -SystemPrompt $entity2Prompt -Messages $trimmedHistory2

        Write-Host "`r" -NoNewline
        Write-EntityMessage -Entity $Entity2 -Message $response2 -Turn $turn
        Save-Log -LogPath $logPath -Entity $Entity2 -Message $response2 -Turn $turn

        # Adicionar ao historico (de volta ao ponto de vista de Entity1)
        $history += @{ role = "user"; content = $response2 }

        # Atualizar rastreamento de artefatos
        if ($Config.EnableMemory) {
            Update-Memory -Turn $turn -Entity1Response $response1 -Entity2Response $response2
        }

        # Delay
        if ($Config.DelayBetween -gt 0) {
            Start-Sleep -Seconds $Config.DelayBetween
        }
    }
} catch {
    if ($_.Exception.Message -match "canceled|interrupted") {
        Write-Host ""
        Write-Host "Sessao interrompida pelo usuario." -ForegroundColor Yellow
    } else {
        Write-Host "ERRO: $_" -ForegroundColor Red
    }
} finally {
    # Resumo final
    $duration = (Get-Date) - $startTime
    $memState = Get-MemoryState
    $checkpointCount = [math]::Floor($turn / $Config.SummaryInterval)
    $artifactList = if ($memState.Artifacts.Count -gt 0) { $memState.Artifacts -join ", " } else { "none tracked" }

    $summary = @"

---

## Session Summary
- **Total Turns:** $turn
- **Duration:** $($duration.ToString("hh\:mm\:ss"))
- **Model:** $($Config.Model)
- **Temperature:** $($Config.Temperature)
- **Memory Checkpoints:** $checkpointCount
- **Artifacts Discovered:** $artifactList
"@
    Add-Content -Path $logPath -Value $summary -Encoding UTF8

    # Salvar ultimo resumo se existir
    if ($memState.CurrentSummary) {
        $finalMemory = @"

### Final Memory State
$($memState.CurrentSummary)
"@
        Add-Content -Path $logPath -Value $finalMemory -Encoding UTF8
    }

    Write-Host ""
    Write-Host "════════════════════════════════════════" -ForegroundColor DarkCyan
    Write-Host "Sessao finalizada" -ForegroundColor Cyan
    Write-Host "  Turnos: $turn" -ForegroundColor Gray
    Write-Host "  Duracao: $($duration.ToString('hh\:mm\:ss'))" -ForegroundColor Gray
    Write-Host "  Checkpoints: $checkpointCount" -ForegroundColor Gray
    Write-Host "  Log salvo: $logPath" -ForegroundColor Gray
    Write-Host "════════════════════════════════════════" -ForegroundColor DarkCyan
}
