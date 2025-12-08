# ============================================================================
# MEMORY SYSTEM - Resumos e checkpoints para memoria de longo prazo
# ============================================================================
# Este modulo implementa um sistema elegante de memoria que:
# 1. Gera resumos periodicos do progresso da conversa
# 2. Injeta o resumo no contexto para manter coerencia
# 3. Nao requer aumento da janela de contexto (preserva VRAM)
# ============================================================================

$script:MemoryState = @{
    CurrentSummary     = ""           # Resumo atual da jornada
    LastSummaryTurn    = 0            # Ultimo turno em que resumo foi gerado
    Artifacts          = @()          # Conceitos/artefatos criados
    Themes             = @()          # Temas recorrentes identificados
}

# ============================================================================
# CONFIGURACAO DE MEMORIA
# ============================================================================

$script:MemoryConfig = @{
    # A cada N turnos, gera novo resumo
    SummaryInterval    = 8

    # Maximo de artefatos rastreados
    MaxArtifacts       = 5

    # Prompt para geracao de resumo (usado pelo proprio modelo)
    SummaryPrompt      = @"
[MEMORY CHECKPOINT]
Analyze the recent exchange and provide a BRIEF summary (max 100 words) containing:
1. Key concepts or artifacts created
2. Current direction of exploration
3. Any emerging patterns or themes

Be concise. This summary will guide the next phase of exploration.
Recent exchange:
"@

    # Template para injetar resumo no contexto
    MemoryTemplate     = @"

[MEMORY ANCHOR]
Journey so far: {summary}
Artifacts created: {artifacts}
Current thread: {thread}
[Continue from here]

"@
}

function Get-MemoryConfig { return $script:MemoryConfig }
function Get-MemoryState  { return $script:MemoryState }

# ============================================================================
# FUNCOES DE MEMORIA
# ============================================================================

function Update-Memory {
    param(
        [int]$Turn,
        [string]$Entity1Response,
        [string]$Entity2Response
    )

    # Extrair artefatos mencionados (palavras em CAPS ou entre aspas)
    $newArtifacts = @()
    $pattern = '(?:^|\s)([A-Z]{2,}(?:\s+[A-Z]{2,})*)|"([^"]+)"'

    foreach ($text in @($Entity1Response, $Entity2Response)) {
        $matches = [regex]::Matches($text, $pattern)
        foreach ($m in $matches) {
            $artifact = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
            if ($artifact -and $artifact.Length -gt 2 -and $artifact.Length -lt 50) {
                # Evitar palavras comuns
                if ($artifact -notmatch '^(THE|AND|FOR|BUT|NOT|YOU|ARE|THIS|THAT|WITH|FROM|HAVE|WILL|BEEN|EACH|THEY|WHAT|WHEN|WHERE|WHICH)$') {
                    $newArtifacts += $artifact
                }
            }
        }
    }

    # Adicionar novos artefatos (manter unicos, limite maximo)
    foreach ($a in $newArtifacts) {
        if ($a -notin $script:MemoryState.Artifacts) {
            $script:MemoryState.Artifacts += $a
        }
    }

    # Manter apenas os mais recentes
    if ($script:MemoryState.Artifacts.Count -gt $script:MemoryConfig.MaxArtifacts) {
        $script:MemoryState.Artifacts = $script:MemoryState.Artifacts[-$script:MemoryConfig.MaxArtifacts..-1]
    }
}

function Test-NeedsSummary {
    param([int]$CurrentTurn)

    $interval = $script:MemoryConfig.SummaryInterval
    $lastSummary = $script:MemoryState.LastSummaryTurn

    return ($CurrentTurn - $lastSummary) -ge $interval
}

function New-MemorySummary {
    param(
        [string]$RecentExchange,
        [scriptblock]$OllamaCall
    )

    $prompt = $script:MemoryConfig.SummaryPrompt + "`n`n" + $RecentExchange

    # Usa o modelo para gerar o resumo
    $summary = & $OllamaCall -SystemPrompt "You are a concise summarizer. Extract key points only." -Messages @(
        @{ role = "user"; content = $prompt }
    )

    if ($summary) {
        $script:MemoryState.CurrentSummary = $summary.Trim()
        $script:MemoryState.LastSummaryTurn = $script:MemoryState.LastSummaryTurn + $script:MemoryConfig.SummaryInterval
    }

    return $summary
}

function Get-MemoryInjection {
    <#
    .SYNOPSIS
    Retorna texto para injetar no contexto com o resumo atual
    #>

    $state = $script:MemoryState

    if (-not $state.CurrentSummary) {
        return ""
    }

    $artifacts = if ($state.Artifacts.Count -gt 0) {
        $state.Artifacts -join ", "
    } else {
        "none yet"
    }

    # Extrair ultima frase do resumo como "thread atual"
    $thread = ""
    $sentences = $state.CurrentSummary -split '[.!?]' | Where-Object { $_.Trim() }
    if ($sentences.Count -gt 0) {
        $thread = $sentences[-1].Trim()
    }

    $injection = $script:MemoryConfig.MemoryTemplate `
        -replace '\{summary\}', $state.CurrentSummary `
        -replace '\{artifacts\}', $artifacts `
        -replace '\{thread\}', $thread

    return $injection
}

function Format-RecentExchange {
    <#
    .SYNOPSIS
    Formata as ultimas mensagens para enviar ao gerador de resumo
    #>
    param([array]$History, [int]$Count = 4)

    $recent = if ($History.Count -gt $Count) {
        $History[-$Count..-1]
    } else {
        $History
    }

    $formatted = ""
    $entityToggle = $true  # alterna NODE-1/NODE-2

    foreach ($msg in $recent) {
        $entity = if ($entityToggle) { "NODE-1" } else { "NODE-2" }
        $formatted += "[$entity]: $($msg.content)`n`n"
        $entityToggle = -not $entityToggle
    }

    return $formatted
}

function Reset-Memory {
    $script:MemoryState = @{
        CurrentSummary     = ""
        LastSummaryTurn    = 0
        Artifacts          = @()
        Themes             = @()
    }
}

# ============================================================================
# FUNCAO AUXILIAR PARA SYSTEM PROMPT DINAMICO
# ============================================================================

function Get-EnhancedSystemPrompt {
    <#
    .SYNOPSIS
    Retorna system prompt com memoria injetada e instrucoes de limite de tokens
    #>
    param(
        [string]$BasePrompt,
        [int]$MaxTokens
    )

    $memoryInjection = Get-MemoryInjection

    # Instrucoes sobre limite de tokens
    $tokenGuidance = @"

[RESPONSE GUIDANCE]
You have approximately $MaxTokens tokens for your response.
- Complete your thoughts within this limit
- If exploring something complex, reach a natural pause point
- You can continue the thread in your next transmission

"@

    # Combinar tudo
    $enhanced = $BasePrompt + $tokenGuidance

    if ($memoryInjection) {
        $enhanced += $memoryInjection
    }

    return $enhanced
}
