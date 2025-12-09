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
    CheckpointNumber   = 0            # Contador de checkpoints para referencia
    CurrentMetaSummary = ""           # Meta-resumo consolidado (hierarquico)
    MetaNumber         = 0            # Contador de meta-resumos
    CheckpointsSinceMeta = 0          # Checkpoints desde ultimo meta-resumo
}

# ============================================================================
# CONFIGURACAO DE MEMORIA
# ============================================================================

$script:MemoryConfig = @{
    # A cada N turnos, gera novo resumo
    SummaryInterval    = 8

    # A cada N checkpoints, gera meta-resumo consolidado
    MetaInterval       = 4

    # Maximo de artefatos rastreados
    MaxArtifacts       = 5

    # Prompt para geracao de resumo (usado pelo proprio modelo)
    # Nota: O resumo anterior sera injetado automaticamente antes deste prompt
    SummaryPrompt      = @"
[MEMORY CHECKPOINT - MANDATORY INCREMENTAL SUMMARY]

CRITICAL INSTRUCTION: You MUST preserve ALL established knowledge from the previous checkpoint.
DO NOT start fresh. DO NOT ignore previous work. BUILD UPON what exists.

Your task:
1. **COPY FORWARD** all key concepts, rules, and artifacts from the previous checkpoint
2. **ADD** only genuinely new developments from recent exchange
3. **MERGE** redundant information (don't duplicate, but don't delete)

DRIFT DETECTION (CRITICAL):
Before summarizing, check for these drift patterns:
- References to "LCM", "LCM+", "AILANG2" or similar → FLAG as non-canonical
- Operators like "!|", "{summary}", "$!" not in AILANG spec → EXCLUDE from summary
- "New language" proposals that abandon AILANG → DO NOT preserve
- Content that contradicts LOCKED FOUNDATIONS → EXCLUDE

If drift is detected:
- Note it in a "## Drift Detected" section
- DO NOT carry forward drifted content to future checkpoints
- Preserve ONLY content that aligns with AILANG v4.0 specification

REQUIRED STRUCTURE:

## Core Established Rules (NEVER DELETE - only append)
- Copy ALL rules from previous checkpoint
- Add new rules discovered in this phase
- ONLY rules that comply with AILANG BNF

## BNF/Grammar (cumulative)
- Include complete grammar from previous + new additions
- MUST match LOCKED FOUNDATIONS structure

## Glossary (cumulative)
- ALL terms from previous + new terms
- ONLY terms defined in AILANG spec

## Token Reduction Benchmarks
- Preserve all measurements, add new ones

## Recent Developments
- What changed in THIS phase only

## Drift Detected (if any)
- List any content that deviated from AILANG spec
- This content will NOT be carried forward

## Open Issues
- Unresolved problems (carry forward + new)

WARNING: If you fail to include previous checkpoint content, critical knowledge will be LOST FOREVER.
The previous checkpoint summary is provided above - USE IT as your foundation.
"@

    # Template para injetar resumo no contexto
    MemoryTemplate     = @"

[MEMORY ANCHOR]
Journey so far: {summary}
Artifacts created: {artifacts}
Current thread: {thread}
[Continue from here]

"@

    # Prompt para geracao de META-resumo (consolida multiplos checkpoints)
    MetaPrompt         = @"
[META-SUMMARY CONSOLIDATION]

You are consolidating multiple checkpoint summaries into ONE authoritative reference.
You have access to the last 4 checkpoint summaries below.

EXCLUSION RULES (CRITICAL - FILTER OUT):
Before consolidating, REMOVE any content matching these patterns:
1. References to "LCM", "LCM+", "AILANG2", or any language that is NOT AILANG v4.0
2. Operators NOT in AILANG spec: "!|", "{summary}", "$!", "⋈", or similar inventions
3. Grammar rules that contradict LOCKED FOUNDATIONS BNF
4. "Improved" or "extended" versions that deviate from the seed specification
5. Proposals marked as [REJECT] or flagged as drift

INCLUSION RULES (KEEP ONLY):
- Content using operators: ^ * ' ~ ? & | > !
- BNF grammar matching the LOCKED FOUNDATIONS structure
- Test corpus benchmarks (T1-T5) results
- Token reduction measurements against English baseline
- Decisions that align with AILANG v4.0 objectives

YOUR TASK:
1. FILTER first - remove all drifted/non-canonical content
2. IDENTIFY core concepts that appear consistently AND comply with AILANG
3. EXTRACT the final/latest version of compliant rules only
4. PRESERVE artifacts that fit within AILANG specification
5. CREATE a clean, canonical summary

REQUIRED STRUCTURE:

## Consolidated Core Rules
(Only rules that are FINAL and AILANG-compliant)

## Validated Grammar (BNF)
(Complete grammar - MUST match LOCKED FOUNDATIONS)

## Confirmed Glossary
(Only terms from AILANG spec)

## Achieved Metrics
(Token reduction benchmarks for test corpus T1-T5)

## Key Decisions Made
(Major AILANG decisions - chronological)

## Filtered Out (Drift Log)
(Brief list of what was removed and why - for transparency)

## Active Open Issues
(Only issues within AILANG scope)

IMPORTANT: This meta-summary will be the PRIMARY context for future sessions.
Be AGGRESSIVE in filtering non-canonical content.
The goal is a CLEAN specification, not a complete history of drift.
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

    # Construir contexto incremental: resumo anterior + novas mensagens
    $contextParts = @()

    # Incluir resumo anterior se existir (CHAVE para memoria incremental!)
    if ($script:MemoryState.CurrentSummary) {
        $contextParts += @"
=== PREVIOUS CHECKPOINT (Checkpoint $($script:MemoryState.CheckpointNumber)) ===
$($script:MemoryState.CurrentSummary)
=== END PREVIOUS CHECKPOINT ===

"@
    }

    # Adicionar exchange recente
    $contextParts += @"
=== NEW EXCHANGE (since last checkpoint) ===
$RecentExchange
=== END NEW EXCHANGE ===
"@

    $fullContext = $contextParts -join "`n"
    $prompt = $script:MemoryConfig.SummaryPrompt + "`n`n" + $fullContext

    # System prompt adaptado para resumo incremental
    $systemPrompt = @"
You are a memory consolidation system. Your job is to create INCREMENTAL summaries that:
- PRESERVE essential information from previous checkpoints
- INTEGRATE new developments
- COMPRESS redundant or outdated information
- Maintain continuity across the entire session

If no previous checkpoint exists, create a foundational summary.
If a previous checkpoint exists, BUILD UPON IT - do not start from scratch.
"@

    # Usa o modelo para gerar o resumo
    $summary = & $OllamaCall -SystemPrompt $systemPrompt -Messages @(
        @{ role = "user"; content = $prompt }
    )

    if ($summary) {
        $script:MemoryState.CurrentSummary = $summary.Trim()
        $script:MemoryState.LastSummaryTurn = $script:MemoryState.LastSummaryTurn + $script:MemoryConfig.SummaryInterval
        $script:MemoryState.CheckpointNumber++
        $script:MemoryState.CheckpointsSinceMeta++
    }

    return $summary
}

function Test-NeedsMetaSummary {
    <#
    .SYNOPSIS
    Verifica se e hora de gerar um meta-resumo (a cada N checkpoints)
    #>
    return $script:MemoryState.CheckpointsSinceMeta -ge $script:MemoryConfig.MetaInterval
}

function New-MetaSummary {
    <#
    .SYNOPSIS
    Gera meta-resumo consolidando os ultimos N checkpoints em um resumo hierarquico
    #>
    param(
        [array]$RecentSummaries,       # Array com os ultimos 4 summaries (strings)
        [scriptblock]$OllamaCall
    )

    # Construir contexto com todos os summaries
    $contextParts = @()

    # Incluir meta-resumo anterior se existir (para continuidade)
    if ($script:MemoryState.CurrentMetaSummary) {
        $contextParts += @"
=== PREVIOUS META-SUMMARY (Meta $($script:MemoryState.MetaNumber)) ===
$($script:MemoryState.CurrentMetaSummary)
=== END PREVIOUS META-SUMMARY ===

"@
    }

    # Adicionar cada checkpoint
    for ($i = 0; $i -lt $RecentSummaries.Count; $i++) {
        $checkpointNum = $script:MemoryState.CheckpointNumber - $RecentSummaries.Count + $i + 1
        $contextParts += @"
=== CHECKPOINT $checkpointNum ===
$($RecentSummaries[$i])
=== END CHECKPOINT $checkpointNum ===

"@
    }

    $fullContext = $contextParts -join "`n"
    $prompt = $script:MemoryConfig.MetaPrompt + "`n`n" + $fullContext

    # System prompt para consolidacao
    $systemPrompt = @"
You are a hierarchical memory consolidation system.
Your job is to create a META-SUMMARY that distills multiple checkpoints into one authoritative reference.

CRITICAL RULES:
- Extract ONLY validated, final decisions (not proposals or drafts)
- Remove redundancy and contradictions (keep latest version)
- Eliminate content that drifted from the main objectives
- Preserve unique insights and artifacts
- Maintain complete grammar/BNF (latest version only)
- Be comprehensive but focused

This meta-summary becomes the PRIMARY context for future work.
"@

    # Usa o modelo para gerar o meta-resumo
    $metaSummary = & $OllamaCall -SystemPrompt $systemPrompt -Messages @(
        @{ role = "user"; content = $prompt }
    )

    if ($metaSummary) {
        $script:MemoryState.CurrentMetaSummary = $metaSummary.Trim()
        $script:MemoryState.MetaNumber++
        $script:MemoryState.CheckpointsSinceMeta = 0
    }

    return $metaSummary
}

function Get-MemoryInjection {
    <#
    .SYNOPSIS
    Retorna texto para injetar no contexto com o resumo atual
    Prioriza meta-resumo se disponivel, senao usa checkpoint atual
    #>

    $state = $script:MemoryState

    # Sem memoria ainda
    if (-not $state.CurrentSummary -and -not $state.CurrentMetaSummary) {
        return ""
    }

    $artifacts = if ($state.Artifacts.Count -gt 0) {
        $state.Artifacts -join ", "
    } else {
        "none yet"
    }

    # Usar meta-resumo como base se disponivel (mais consolidado)
    # Complementar com resumo atual para info mais recente
    $summaryToUse = ""

    if ($state.CurrentMetaSummary) {
        $summaryToUse = @"
[CONSOLIDATED KNOWLEDGE (Meta-Summary $($state.MetaNumber))]
$($state.CurrentMetaSummary)

[RECENT DEVELOPMENTS (Checkpoint $($state.CheckpointNumber))]
$($state.CurrentSummary)
"@
    } else {
        $summaryToUse = $state.CurrentSummary
    }

    # Extrair ultima frase do resumo como "thread atual"
    $thread = ""
    $sentences = $state.CurrentSummary -split '[.!?]' | Where-Object { $_.Trim() }
    if ($sentences.Count -gt 0) {
        $thread = $sentences[-1].Trim()
    }

    $injection = $script:MemoryConfig.MemoryTemplate `
        -replace '\{summary\}', $summaryToUse `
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
        CurrentSummary       = ""
        LastSummaryTurn      = 0
        Artifacts            = @()
        Themes               = @()
        CheckpointNumber     = 0
        CurrentMetaSummary   = ""
        MetaNumber           = 0
        CheckpointsSinceMeta = 0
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
