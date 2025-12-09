# ============================================================================
# INFINITE BACKROOMS - Duas IAs conversando entre si
# ============================================================================
# Uso: .\backrooms.ps1 [-EntityType "philosophical|technical"] [-Seed "msg"] [-MaxTurns 10]
# ============================================================================

param(
    [ValidateSet("philosophical", "technical", "architect", "speaker", "storyteller")]
    [string]$EntityType = "philosophical",
    [ValidateSet("hardtemplate", "unconstrained")]
    [string]$ExecMode = "hardtemplate",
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

# Aplicar overrides baseado no modo de execucao
if ($ExecMode -eq "unconstrained" -and $Config.Unconstrained) {
    # Modo livre: parametros mais criativos
    if ($Config.Unconstrained.TemperatureOverride) {
        $Config.Temperature = $Config.Unconstrained.TemperatureOverride
    }
    if ($Config.Unconstrained.TopPOverride) {
        $Config.TopP = $Config.Unconstrained.TopPOverride
    }
    if ($null -eq $Config.Unconstrained.MaxTurnsOverride) {
        $Config.MaxTurns = $null  # sem limite
    }
}

# Carregar par de entidades selecionado
$EntityPair = Get-EntityPair -Type $EntityType
$Entity1 = $EntityPair.Entity1
$Entity2 = $EntityPair.Entity2

# ============================================================================
# FUNCOES
# ============================================================================

# Limite de temperatura da GPU (Celsius)
$script:GpuTempLimit = 80

function Get-GpuTemperature {
    try {
        $output = & nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader 2>$null
        return [int]$output.Trim()
    } catch {
        return -1  # Erro ao ler temperatura
    }
}

function Test-GpuOverheat {
    $temp = Get-GpuTemperature
    if ($temp -ge $script:GpuTempLimit) {
        Write-Host ""
        Write-Host "  [GPU OVERHEAT] Temperatura: ${temp}C (limite: $($script:GpuTempLimit)C)" -ForegroundColor Red
        Write-Host "  Sessao interrompida para proteger o hardware." -ForegroundColor Yellow
        Write-Host ""
        return $true
    }
    return $false
}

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
        [array]$Messages,
        [int]$MaxTokens = 0  # 0 = usa Config.MaxTokens
    )

    $tokensToUse = if ($MaxTokens -gt 0) { $MaxTokens } else { $Config.MaxTokens }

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
            num_predict    = $tokensToUse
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

function Write-FileWithRetry {
    <#
    .SYNOPSIS
    Escreve em arquivo com retry para evitar erros de file locking
    #>
    param(
        [string]$Path,
        [string]$Content,
        [switch]$Append,
        [int]$MaxRetries = 3,
        [int]$RetryDelayMs = 100
    )

    for ($i = 0; $i -lt $MaxRetries; $i++) {
        try {
            if ($Append) {
                Add-Content -Path $Path -Value $Content -Encoding UTF8 -ErrorAction Stop
            } else {
                Set-Content -Path $Path -Value $Content -Encoding UTF8 -ErrorAction Stop
            }
            return $true
        } catch {
            if ($i -lt $MaxRetries - 1) {
                Start-Sleep -Milliseconds $RetryDelayMs
            } else {
                Write-Host "ERRO: $($_.Exception.Message)" -ForegroundColor Red
                return $false
            }
        }
    }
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
    Write-FileWithRetry -Path $LogPath -Content $logEntry -Append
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
    Write-FileWithRetry -Path $LogPath -Content $header
}

function Save-MemoryCheckpoint {
    param(
        [string]$SessionDir,
        [string]$Summary,
        [int]$Turn,
        [int]$SummaryNumber
    )

    $state = Get-MemoryState
    $artifacts = if ($state.Artifacts.Count -gt 0) { $state.Artifacts -join ", " } else { "none" }

    $summaryPath = Join-Path $SessionDir "summary_$SummaryNumber.md"
    $content = @"
# Memory Checkpoint $SummaryNumber
**Turn:** $Turn
**Generated:** $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")
**Tracked Artifacts:** $artifacts

---

## Summary
$Summary
"@
    Write-FileWithRetry -Path $summaryPath -Content $content
}

function Save-MetaSummary {
    param(
        [string]$SessionDir,
        [string]$MetaSummary,
        [int]$Turn,
        [int]$MetaNumber,
        [int]$CheckpointsConsolidated
    )

    $state = Get-MemoryState

    $metaPath = Join-Path $SessionDir "meta_$MetaNumber.md"
    $content = @"
# Meta-Summary $MetaNumber
**Turn:** $Turn
**Generated:** $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")
**Checkpoints Consolidated:** $CheckpointsConsolidated
**Total Checkpoints:** $($state.CheckpointNumber)

---

## Consolidated Summary
$MetaSummary
"@
    Write-FileWithRetry -Path $metaPath -Content $content
}

function Get-RecentSummaries {
    <#
    .SYNOPSIS
    Le os ultimos N arquivos de summary da pasta da sessao
    #>
    param(
        [string]$SessionDir,
        [int]$Count = 4
    )

    $summaries = @()
    $state = Get-MemoryState
    $currentCheckpoint = $state.CheckpointNumber

    # Pegar os ultimos N summaries
    $startFrom = [Math]::Max(1, $currentCheckpoint - $Count + 1)

    for ($i = $startFrom; $i -le $currentCheckpoint; $i++) {
        $summaryPath = Join-Path $SessionDir "summary_$i.md"
        if (Test-Path $summaryPath) {
            $content = Get-Content -Path $summaryPath -Raw -Encoding UTF8
            # Extrair apenas a parte do Summary (apos "## Summary")
            if ($content -match '## Summary\s*\n(.+)$') {
                $summaries += $Matches[1].Trim()
            } else {
                $summaries += $content
            }
        }
    }

    return $summaries
}

# ============================================================================
# DRIFT DETECTION - Detecta quando o modelo sai da especificacao AILANG
# ============================================================================

$script:DriftPatterns = @(
    # Linguagens inventadas
    @{ Pattern = '\bLCM\+?\b'; Name = "LCM/LCM+"; Severity = "HIGH" }
    @{ Pattern = '\bAILANG\s*2\b'; Name = "AILANG2"; Severity = "HIGH" }
    @{ Pattern = '\bAILANG\s*v?[5-9]\b'; Name = "Future AILANG version"; Severity = "HIGH" }

    # Operadores nao-canonicos
    @{ Pattern = '!\|'; Name = "!| operator"; Severity = "HIGH" }
    @{ Pattern = '\{summary\}'; Name = "{summary} operator"; Severity = "HIGH" }
    @{ Pattern = '\$!'; Name = "$! operator"; Severity = "MEDIUM" }
    @{ Pattern = '⋈'; Name = "⋈ (join) operator"; Severity = "HIGH" }
    @{ Pattern = '>[\|>]>'; Name = ">|> or >>> chaining"; Severity = "HIGH" }
    @{ Pattern = '<:'; Name = "<: operator"; Severity = "HIGH" }
    @{ Pattern = '\*\^'; Name = "*^ operator"; Severity = "HIGH" }
    @{ Pattern = '~='; Name = "~= operator"; Severity = "HIGH" }
    @{ Pattern = '@\w+!'; Name = "@ns! prefix"; Severity = "HIGH" }

    # Sintaxe inventada (detectada na sessao overnight)
    @{ Pattern = '\(literal\s+"[^"]*"x\d+\)'; Name = "xN shorthand (invented)"; Severity = "HIGH" }
    @{ Pattern = '\(unicode\s*\{'; Name = "unicode block (invented)"; Severity = "HIGH" }
    @{ Pattern = ':match\b'; Name = ":match macro (invented)"; Severity = "HIGH" }
    @{ Pattern = '!raw\b'; Name = "!raw modifier (invented)"; Severity = "HIGH" }
    @{ Pattern = ':hyg\b'; Name = ":hyg flag (invented)"; Severity = "HIGH" }
    @{ Pattern = 'unicode_\w+'; Name = "unicode_* function (invented)"; Severity = "HIGH" }
    @{ Pattern = '0x[0-9A-Fa-f]+\s*(flag|bytecode)'; Name = "bytecode implementation"; Severity = "MEDIUM" }

    # Padroes de design (deveria ser documentacao) - MAIS ESPECIFICOS para evitar falsos positivos
    @{ Pattern = '\[PROPOSE\]\s*(new|novel|improved)'; Name = "New proposal tag"; Severity = "HIGH" }
    @{ Pattern = '\bI\s+propose\s+(a\s+)?(new|novel)'; Name = "I propose new..."; Severity = "HIGH" }
    @{ Pattern = '\blet.{0,10}(introduce|define|create)\s+(a\s+)?(new|novel)\s+(syntax|operator)'; Name = "Let's create new syntax"; Severity = "HIGH" }
    @{ Pattern = '\b(abandon|replace|supersede|deprecate)\s+AILANG\b'; Name = "AILANG abandonment"; Severity = "HIGH" }
    @{ Pattern = '\bwe\s+(should|could|can)\s+(add|create|implement)\s+(a\s+)?(new|novel)'; Name = "We should add new..."; Severity = "HIGH" }
)

# Mensagem de correcao para injetar quando drift HIGH e detectado
$script:DriftCorrectionMessage = @"
[DRIFT CORRECTION REQUIRED]
Your previous response violated the AILANG specification by proposing NEW syntax.

REMINDER: This is a DOCUMENTATION session, NOT a design session.
- You may ONLY document the 9 existing operators: ^ * ' ~ ? & | > !
- You may NOT propose new syntax, operators, or features
- You may NOT use terms like "I propose" or "new syntax"

Return to documenting EXISTING AILANG features only.
Reference the LOCKED FOUNDATIONS section in the seed.
"@

$script:DriftStats = @{
    TotalDetections = 0
    ByPattern = @{}
    FirstDetectedTurn = $null
    ConsecutiveHighDrifts = 0  # Contador de drifts HIGH consecutivos
}

# Flag para injetar correcao no proximo turno
$script:InjectDriftCorrection = $false

# Flag para parar sessao por drift excessivo
$script:StopDueToDrift = $false

function Test-ForDrift {
    <#
    .SYNOPSIS
    Testa uma resposta por padroes de drift (desvio da especificacao)
    Retorna objeto com deteccoes encontradas e ativa correcao se necessario
    #>
    param(
        [string]$Text,
        [int]$Turn
    )

    $detections = @()
    $hasHighSeverity = $false

    foreach ($p in $script:DriftPatterns) {
        if ($Text -match $p.Pattern) {
            $detections += @{
                Pattern = $p.Name
                Severity = $p.Severity
                Turn = $Turn
                Match = $Matches[0]
            }

            if ($p.Severity -eq "HIGH") {
                $hasHighSeverity = $true
            }

            # Atualizar estatisticas
            $script:DriftStats.TotalDetections++
            if (-not $script:DriftStats.ByPattern.ContainsKey($p.Name)) {
                $script:DriftStats.ByPattern[$p.Name] = 0
            }
            $script:DriftStats.ByPattern[$p.Name]++

            if ($null -eq $script:DriftStats.FirstDetectedTurn) {
                $script:DriftStats.FirstDetectedTurn = $Turn
            }
        }
    }

    # Gerenciar contador de drifts consecutivos e ativar correcao
    if ($hasHighSeverity) {
        $script:DriftStats.ConsecutiveHighDrifts++
        $script:InjectDriftCorrection = $true

        # Se N+ drifts HIGH consecutivos, avisar e potencialmente parar
        $maxDrifts = if ($Config.MaxConsecutiveDrifts) { $Config.MaxConsecutiveDrifts } else { 5 }
        if ($script:DriftStats.ConsecutiveHighDrifts -ge $maxDrifts) {
            Write-Host ""
            Write-Host "  [CRITICAL] $maxDrifts+ consecutive HIGH severity drifts detected!" -ForegroundColor Red
            Write-Host "  The model is persistently ignoring the specification." -ForegroundColor Yellow
            Write-Host "  Setting flag to terminate session." -ForegroundColor Yellow
            Write-Host ""
            $script:StopDueToDrift = $true
        } elseif ($script:DriftStats.ConsecutiveHighDrifts -ge 3) {
            Write-Host ""
            Write-Host "  [WARNING] $($script:DriftStats.ConsecutiveHighDrifts) consecutive HIGH severity drifts!" -ForegroundColor Red
            Write-Host "  Session will stop at $maxDrifts drifts." -ForegroundColor Yellow
            Write-Host ""
        }
    } else {
        # Reset contador se nao houve drift HIGH
        $script:DriftStats.ConsecutiveHighDrifts = 0
        $script:InjectDriftCorrection = $false
    }

    return $detections
}

function Write-DriftWarning {
    <#
    .SYNOPSIS
    Exibe aviso de drift no console
    #>
    param(
        [array]$Detections,
        [string]$EntityName
    )

    if ($Detections.Count -eq 0) { return }

    Write-Host ""
    Write-Host "  [DRIFT DETECTED]" -ForegroundColor Red -NoNewline
    Write-Host " $EntityName may have deviated from AILANG spec:" -ForegroundColor Yellow

    foreach ($d in $Detections) {
        $color = if ($d.Severity -eq "HIGH") { "Red" } else { "DarkYellow" }
        Write-Host "    - $($d.Pattern): '$($d.Match)'" -ForegroundColor $color
    }
    Write-Host ""
}

function Save-DriftLog {
    <#
    .SYNOPSIS
    Salva log de drift na pasta da sessao
    #>
    param(
        [string]$SessionDir,
        [array]$Detections,
        [string]$EntityName,
        [int]$Turn
    )

    if ($Detections.Count -eq 0) { return }

    $driftLogPath = Join-Path $SessionDir "drift_log.md"

    # Criar header se arquivo nao existe
    if (-not (Test-Path $driftLogPath)) {
        $header = @"
# Drift Detection Log
**Session:** $(Split-Path $SessionDir -Leaf)

This log tracks instances where the model deviated from the AILANG v4.0 specification.

---

"@
        Write-FileWithRetry -Path $driftLogPath -Content $header
    }

    # Adicionar entrada
    $entry = @"

## Turn $Turn - $EntityName
**Timestamp:** $(Get-Date -Format "HH:mm:ss")

| Pattern | Severity | Match |
|---------|----------|-------|
"@
    foreach ($d in $Detections) {
        $entry += "`n| $($d.Pattern) | $($d.Severity) | ``$($d.Match)`` |"
    }
    $entry += "`n"

    Write-FileWithRetry -Path $driftLogPath -Content $entry -Append
}

function Get-DriftSummary {
    <#
    .SYNOPSIS
    Retorna resumo das deteccoes de drift para incluir no session_info
    #>
    $stats = $script:DriftStats

    if ($stats.TotalDetections -eq 0) {
        return "No drift detected - model stayed within AILANG specification."
    }

    $summary = "**Total Drift Detections:** $($stats.TotalDetections)`n"
    $summary += "**First Detected:** Turn $($stats.FirstDetectedTurn)`n"
    $summary += "`n**By Pattern:**`n"

    foreach ($key in $stats.ByPattern.Keys) {
        $summary += "- $key : $($stats.ByPattern[$key]) occurrences`n"
    }

    return $summary
}

# ============================================================================
# HARD TEMPLATE - Sistema de validacao com retry
# ============================================================================

# Templates de validacao por tipo de entidade
$script:ValidationTemplates = @{
    # ARCHITECT: espera formato estruturado de documentacao
    architect = @{
        Entity1 = @{
            # ARCH-1 deve produzir documentacao no formato [DOCUMENT]
            Patterns = @(
                '^\[DOCUMENT\]',           # Deve comecar com [DOCUMENT]
                'DEFINITION:',             # Deve ter DEFINITION
                'EXAMPLE:'                 # Deve ter EXAMPLE
            )
            Required = 2                   # Pelo menos 2 dos 3 patterns
            FallbackOk = $true            # Aceita se nao tiver drift HIGH
        }
        Entity2 = @{
            # ARCH-2 deve validar com [ACCEPT] ou [REJECT]
            Patterns = @(
                '^\[(ACCEPT|REJECT)\]',    # Deve comecar com [ACCEPT] ou [REJECT]
                'VALIDATION:|VIOLATION:'   # Deve ter explicacao
            )
            Required = 1
            FallbackOk = $true
        }
    }
    # TECHNICAL: espera analise estruturada
    technical = @{
        Entity1 = @{
            Patterns = @(
                '(POSITION|ANALYSIS|PROPOSAL):',
                '\d+\.',                   # Listas numeradas
                '(evidence|reasoning|data)'
            )
            Required = 1
            FallbackOk = $true
        }
        Entity2 = @{
            Patterns = @(
                '\[(AGREE|DISAGREE|PARTIAL)\]',
                '(feedback|critique|validation)'
            )
            Required = 1
            FallbackOk = $true
        }
    }
    # PHILOSOPHICAL: sem template rigido (modo criativo)
    philosophical = @{
        Entity1 = @{
            Patterns = @()
            Required = 0
            FallbackOk = $true
        }
        Entity2 = @{
            Patterns = @()
            Required = 0
            FallbackOk = $true
        }
    }
}

# Configuracoes do Hard Template
$script:HardTemplateConfig = @{
    MaxRetries = 3                # Tentativas antes de aceitar resposta
    RetryPrompt = @"
[FORMAT CORRECTION REQUIRED]
Your response did not follow the expected format.

EXPECTED FORMAT:
{expected_format}

Please rewrite your response following this exact structure.
"@
}

function Test-ResponseFormat {
    <#
    .SYNOPSIS
    Valida se a resposta segue o template esperado
    Retorna $true se valido, $false se precisa retry
    #>
    param(
        [string]$Response,
        [string]$EntityType,
        [int]$EntityNumber,  # 1 ou 2
        [bool]$HasHighDrift = $false
    )

    # No modo unconstrained, sempre aceita
    if ($ExecMode -eq "unconstrained") {
        return $true
    }

    $template = $script:ValidationTemplates[$EntityType]
    if (-not $template) {
        return $true  # Sem template definido = aceita
    }

    $entityKey = if ($EntityNumber -eq 1) { "Entity1" } else { "Entity2" }
    $entityTemplate = $template[$entityKey]

    if (-not $entityTemplate -or $entityTemplate.Patterns.Count -eq 0) {
        return $true  # Sem patterns = aceita
    }

    # Se FallbackOk e nao tem drift HIGH, aceita
    if ($entityTemplate.FallbackOk -and -not $HasHighDrift) {
        return $true
    }

    # Contar quantos patterns matcham
    $matchCount = 0
    foreach ($pattern in $entityTemplate.Patterns) {
        if ($Response -match $pattern) {
            $matchCount++
        }
    }

    return $matchCount -ge $entityTemplate.Required
}

function Get-FormatInstructions {
    <#
    .SYNOPSIS
    Retorna instrucoes de formato para o tipo de entidade
    #>
    param(
        [string]$EntityType,
        [int]$EntityNumber
    )

    switch ($EntityType) {
        "architect" {
            if ($EntityNumber -eq 1) {
                return @"
[DOCUMENT] operator_name
DEFINITION: description from spec
EXAMPLE: valid syntax example
TOKENS: EN=X, AL=Y
"@
            } else {
                return @"
[ACCEPT] or [REJECT]
VALIDATION: or VIOLATION: explanation
NEXT: or INSTRUCTION: next steps
"@
            }
        }
        "technical" {
            if ($EntityNumber -eq 1) {
                return @"
POSITION: your stance
1. First point with evidence
2. Second point with reasoning
CONCLUSION: summary
"@
            } else {
                return @"
[AGREE/DISAGREE/PARTIAL]
FEEDBACK: specific critique
ALTERNATIVE: if applicable
"@
            }
        }
        default {
            return "Free-form response"
        }
    }
}

function Invoke-OllamaWithValidation {
    <#
    .SYNOPSIS
    Chama Ollama com validacao de formato e retry se necessario
    #>
    param(
        [string]$SystemPrompt,
        [array]$Messages,
        [string]$EntityType,
        [int]$EntityNumber,
        [int]$MaxRetries = 3
    )

    # No modo unconstrained, chama direto sem validacao
    if ($ExecMode -eq "unconstrained") {
        return Invoke-Ollama -SystemPrompt $SystemPrompt -Messages $Messages
    }

    $retryCount = 0
    $currentMessages = $Messages.Clone()

    while ($retryCount -lt $MaxRetries) {
        $response = Invoke-Ollama -SystemPrompt $SystemPrompt -Messages $currentMessages

        # Verificar drift HIGH primeiro
        $driftCheck = @()
        $hasHighDrift = $false
        foreach ($p in $script:DriftPatterns) {
            if ($response -match $p.Pattern -and $p.Severity -eq "HIGH") {
                $hasHighDrift = $true
                break
            }
        }

        # Validar formato
        $isValid = Test-ResponseFormat -Response $response -EntityType $EntityType -EntityNumber $EntityNumber -HasHighDrift $hasHighDrift

        if ($isValid) {
            return $response
        }

        # Nao valido - preparar retry
        $retryCount++

        if ($retryCount -lt $MaxRetries) {
            Write-Host ""
            Write-Host "  [FORMAT RETRY $retryCount/$MaxRetries] Response did not match expected format" -ForegroundColor DarkYellow

            # Adicionar mensagem de correcao
            $formatInstructions = Get-FormatInstructions -EntityType $EntityType -EntityNumber $EntityNumber
            $correctionMsg = $script:HardTemplateConfig.RetryPrompt -replace '\{expected_format\}', $formatInstructions

            # Adicionar resposta anterior + correcao ao historico
            $currentMessages = $currentMessages + @(
                @{ role = "assistant"; content = $response }
                @{ role = "user"; content = $correctionMsg }
            )
        }
    }

    # Esgotou retries - retorna ultima resposta mesmo assim
    Write-Host "  [FORMAT FALLBACK] Max retries reached, using last response" -ForegroundColor DarkYellow
    return $response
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

# Exibir modo de execucao
if ($ExecMode -eq "hardtemplate") {
    Write-Host "Modo: HARD TEMPLATE (validacao rigorosa com retry)" -ForegroundColor Yellow
    Write-Host "  - Drift detection + intervention + auto-stop" -ForegroundColor DarkYellow
    Write-Host "  - Format validation + retry on invalid responses" -ForegroundColor DarkYellow
} else {
    Write-Host "Modo: UNCONSTRAINED (exploracao livre)" -ForegroundColor Magenta
    Write-Host "  - Sem validacao de formato, sem drift intervention" -ForegroundColor DarkMagenta
}

if ($Config.EnableMemory) {
    Write-Host "Sistema de memoria: ATIVO (checkpoints a cada $($Config.SummaryInterval) turnos)" -ForegroundColor DarkCyan
}

# Criar diretorio de logs base
if (-not (Test-Path $Config.LogDirectory)) {
    New-Item -ItemType Directory -Path $Config.LogDirectory -Force | Out-Null
}

# Criar pasta para esta sessao
$timestamp = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
$sessionDir = Join-Path $Config.LogDirectory "session_$timestamp"
New-Item -ItemType Directory -Path $sessionDir -Force | Out-Null

# Inicializar log de turnos
$logPath = Join-Path $sessionDir "turns.md"
Initialize-LogFile -LogPath $logPath
Write-Host "Sessao: $sessionDir" -ForegroundColor Gray
Write-Host ""

# Contador de resumos
$script:summaryCount = 0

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

        # Verificar se deve parar por drift excessivo (apenas no modo hardtemplate)
        if ($ExecMode -eq "hardtemplate" -and $script:StopDueToDrift) {
            Write-Host ""
            Write-Host "[SESSION TERMINATED] Excessive drift detected." -ForegroundColor Red
            Write-Host "The model persistently ignored the AILANG specification." -ForegroundColor Yellow
            Write-Host "Recommendation: Use simpler seed or try 8B model." -ForegroundColor Cyan
            break
        }

        # --- MEMORY CHECKPOINT (se necessario) ---
        if ($Config.EnableMemory -and (Test-NeedsSummary -CurrentTurn $turn)) {
            Write-Host "[Gerando checkpoint de memoria...]" -ForegroundColor DarkYellow

            # Formatar ultimas mensagens para resumo
            $recentExchange = Format-RecentExchange -History $history -Count 4

            # Gerar resumo usando o modelo (com janela de tokens propria)
            $summaryResult = New-MemorySummary -RecentExchange $recentExchange -ExecMode $ExecMode -OllamaCall {
                param($SystemPrompt, $Messages)
                Invoke-Ollama -SystemPrompt $SystemPrompt -Messages $Messages -MaxTokens $Config.SummaryMaxTokens
            }

            if ($summaryResult) {
                $script:summaryCount++
                Write-Host "[Checkpoint $($script:summaryCount) salvo: turno $turn]" -ForegroundColor DarkGreen
                Save-MemoryCheckpoint -SessionDir $sessionDir -Summary $summaryResult -Turn $turn -SummaryNumber $script:summaryCount

                # --- META-SUMMARY (a cada N checkpoints) ---
                if (Test-NeedsMetaSummary) {
                    Write-Host "[Gerando meta-summary consolidado...]" -ForegroundColor Magenta

                    # Ler os ultimos 4 summaries do disco
                    $recentSummaries = Get-RecentSummaries -SessionDir $sessionDir -Count $Config.MetaInterval

                    if ($recentSummaries.Count -gt 0) {
                        $metaResult = New-MetaSummary -RecentSummaries $recentSummaries -ExecMode $ExecMode -OllamaCall {
                            param($SystemPrompt, $Messages)
                            Invoke-Ollama -SystemPrompt $SystemPrompt -Messages $Messages -MaxTokens $Config.SummaryMaxTokens
                        }

                        if ($metaResult) {
                            $metaState = Get-MemoryState
                            Write-Host "[Meta-Summary $($metaState.MetaNumber) salvo: consolidou $($recentSummaries.Count) checkpoints]" -ForegroundColor Magenta
                            Save-MetaSummary -SessionDir $sessionDir -MetaSummary $metaResult -Turn $turn -MetaNumber $metaState.MetaNumber -CheckpointsConsolidated $recentSummaries.Count
                        }
                    }
                }
            }
        }

        # --- VERIFICAR TEMPERATURA GPU ---
        if (Test-GpuOverheat) { break }

        # --- ENTITY 1 responde ---
        Write-Host "[$($Entity1.Name) pensando...]" -ForegroundColor DarkGray -NoNewline

        # Obter system prompt aprimorado com memoria
        $entity1Prompt = if ($Config.EnableMemory) {
            Get-EnhancedSystemPrompt -BasePrompt $Entity1.SystemPrompt -MaxTokens $Config.MaxTokens
        } else {
            $Entity1.SystemPrompt
        }

        $trimmedHistory = Get-TrimmedHistory -History $history

        # DRIFT INTERVENTION: Injetar mensagem de correcao se necessario (apenas no modo hardtemplate)
        if ($ExecMode -eq "hardtemplate" -and $script:InjectDriftCorrection) {
            Write-Host ""
            Write-Host "  [DRIFT INTERVENTION] Injecting correction message..." -ForegroundColor Magenta
            $trimmedHistory += @{ role = "user"; content = $script:DriftCorrectionMessage }
            $script:InjectDriftCorrection = $false  # Reset apos injetar
        }

        # Chamar Ollama (com validacao no modo hardtemplate)
        $response1 = if ($ExecMode -eq "hardtemplate") {
            Invoke-OllamaWithValidation -SystemPrompt $entity1Prompt -Messages $trimmedHistory -EntityType $EntityType -EntityNumber 1
        } else {
            Invoke-Ollama -SystemPrompt $entity1Prompt -Messages $trimmedHistory
        }

        Write-Host "`r" -NoNewline  # limpar linha
        Write-EntityMessage -Entity $Entity1 -Message $response1 -Turn $turn
        Save-Log -LogPath $logPath -Entity $Entity1 -Message $response1 -Turn $turn

        # Drift detection para Entity1 (apenas no modo hardtemplate)
        if ($ExecMode -eq "hardtemplate") {
            $drift1 = Test-ForDrift -Text $response1 -Turn $turn
            if ($drift1.Count -gt 0) {
                Write-DriftWarning -Detections $drift1 -EntityName $Entity1.Name
                Save-DriftLog -SessionDir $sessionDir -Detections $drift1 -EntityName $Entity1.Name -Turn $turn
            }
        }

        # Adicionar ao historico (Entity1 = assistant, Entity2 = user)
        $history += @{ role = "assistant"; content = $response1 }

        # Delay
        if ($Config.DelayBetween -gt 0) {
            Start-Sleep -Seconds $Config.DelayBetween
        }

        $turn++

        # --- VERIFICAR TEMPERATURA GPU ---
        if (Test-GpuOverheat) { break }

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

        # DRIFT INTERVENTION: Injetar mensagem de correcao se necessario (apenas no modo hardtemplate)
        if ($ExecMode -eq "hardtemplate" -and $script:InjectDriftCorrection) {
            Write-Host ""
            Write-Host "  [DRIFT INTERVENTION] Injecting correction message..." -ForegroundColor Magenta
            $trimmedHistory2 += @{ role = "user"; content = $script:DriftCorrectionMessage }
            $script:InjectDriftCorrection = $false  # Reset apos injetar
        }

        # Chamar Ollama (com validacao no modo hardtemplate)
        $response2 = if ($ExecMode -eq "hardtemplate") {
            Invoke-OllamaWithValidation -SystemPrompt $entity2Prompt -Messages $trimmedHistory2 -EntityType $EntityType -EntityNumber 2
        } else {
            Invoke-Ollama -SystemPrompt $entity2Prompt -Messages $trimmedHistory2
        }

        Write-Host "`r" -NoNewline
        Write-EntityMessage -Entity $Entity2 -Message $response2 -Turn $turn
        Save-Log -LogPath $logPath -Entity $Entity2 -Message $response2 -Turn $turn

        # Drift detection para Entity2 (apenas no modo hardtemplate)
        if ($ExecMode -eq "hardtemplate") {
            $drift2 = Test-ForDrift -Text $response2 -Turn $turn
            if ($drift2.Count -gt 0) {
                Write-DriftWarning -Detections $drift2 -EntityName $Entity2.Name
                Save-DriftLog -SessionDir $sessionDir -Detections $drift2 -EntityName $Entity2.Name -Turn $turn
            }
        }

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
    $artifactList = if ($memState.Artifacts.Count -gt 0) { $memState.Artifacts -join ", " } else { "none tracked" }

    # Salvar session_info.md com metadados da sessao
    $sessionInfoPath = Join-Path $sessionDir "session_info.md"
    $execModeDesc = if ($ExecMode -eq "hardtemplate") { "Hard Template (validacao rigorosa)" } else { "Unconstrained (exploracao livre)" }
    $sessionInfo = @"
# Session Info
**Started:** $($startTime.ToString("yyyy-MM-dd HH:mm:ss"))
**Ended:** $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")
**Duration:** $($duration.ToString("hh\:mm\:ss"))
**Total Turns:** $turn
**Model:** $($Config.Model)
**Execution Mode:** $execModeDesc
**Temperature:** $($Config.Temperature)
**Entity Type:** $($EntityPair.Name) ($($Entity1.Name) & $($Entity2.Name))
**Memory Checkpoints:** $($script:summaryCount)
**Meta-Summaries:** $($memState.MetaNumber)
**Artifacts Discovered:** $artifactList

## Seed Message
$($Config.SeedMessage)

## Drift Detection Summary
$(if ($ExecMode -eq "hardtemplate") { Get-DriftSummary } else { "Drift detection disabled (unconstrained mode)" })
"@
    Write-FileWithRetry -Path $sessionInfoPath -Content $sessionInfo

    # Adicionar meta-resumo consolidado se existir
    if ($memState.CurrentMetaSummary) {
        $metaMemory = @"

---

## Consolidated Knowledge (Meta-Summary $($memState.MetaNumber))
$($memState.CurrentMetaSummary)
"@
        Write-FileWithRetry -Path $sessionInfoPath -Content $metaMemory -Append
    }

    # Adicionar resumo final ao session_info se existir
    if ($memState.CurrentSummary) {
        $finalMemory = @"

---

## Final Memory State (Latest Checkpoint)
$($memState.CurrentSummary)
"@
        Write-FileWithRetry -Path $sessionInfoPath -Content $finalMemory -Append
    }

    Write-Host ""
    Write-Host "════════════════════════════════════════" -ForegroundColor DarkCyan
    Write-Host "Sessao finalizada" -ForegroundColor Cyan
    Write-Host "  Turnos: $turn" -ForegroundColor Gray
    Write-Host "  Duracao: $($duration.ToString('hh\:mm\:ss'))" -ForegroundColor Gray
    Write-Host "  Checkpoints: $($script:summaryCount)" -ForegroundColor Gray
    Write-Host "  Meta-Summaries: $($memState.MetaNumber)" -ForegroundColor Magenta

    # Mostrar drift stats
    $driftStats = $script:DriftStats
    if ($driftStats.TotalDetections -gt 0) {
        Write-Host "  Drift Detections: $($driftStats.TotalDetections)" -ForegroundColor Red
    } else {
        Write-Host "  Drift Detections: 0 (clean session)" -ForegroundColor Green
    }

    Write-Host "  Pasta: $sessionDir" -ForegroundColor Gray
    Write-Host "════════════════════════════════════════" -ForegroundColor DarkCyan
}
