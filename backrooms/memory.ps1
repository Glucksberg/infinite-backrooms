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

    # Prompt para geracao de resumo - HARDTEMPLATE (documentacao AILANG)
    SummaryPromptHardTemplate = @"
[MEMORY CHECKPOINT - STRICT VALIDATION SUMMARY]

CRITICAL: This is a DOCUMENTATION session. The conversation should ONLY document existing AILANG syntax.

## STEP 1: DRIFT VALIDATION (DO THIS FIRST!)

Check the recent exchange for ANY of these violations:
- NEW syntax proposals (anything not in LOCKED FOUNDATIONS)
- Invented operators: (literal "x"xN), (unicode {...}), :match, !raw, :hyg, unicode_*
- Implementation details: bytecode, parser code, 0x** hex values
- Language proposals: LCM, LCM+, AILANG2, "new version"
- Phrases: "I propose", "new syntax", "improvement", "enhancement"

VALID AILANG OPERATORS (ONLY THESE EXIST):
  ^  *  '  ~  ?  &  |  >  !

If the exchange contains ONLY:
- Documentation of the 9 operators above
- Examples using existing syntax
- BNF matching LOCKED FOUNDATIONS
→ Summarize normally

If the exchange contains INVENTED content:
→ DO NOT include it in summary
→ List it in "## Drift Detected" section
→ Note: "[FILTERED: invented syntax not preserved]"

## STEP 2: INCREMENTAL SUMMARY (only for VALID content)

From the previous checkpoint, PRESERVE:
- Core rules that match AILANG v4.0 spec
- BNF grammar from LOCKED FOUNDATIONS
- Valid glossary terms
- Token benchmarks

From the new exchange, ADD ONLY:
- Documentation of EXISTING operators
- Valid examples using ^ * ' ~ ? & | > !
- Clarifications that don't invent new features

## REQUIRED STRUCTURE:

## Core Rules (AILANG v4.0 compliant only)
- Only rules matching LOCKED FOUNDATIONS

## BNF Grammar
- Must match seed's Core BNF Grammar exactly
- NO additions or modifications

## Glossary
- Only the 9 operators: ^ * ' ~ ? & | > !

## Drift Detected
- List ALL invented content from this phase
- Mark as "[FILTERED - not carried forward]"

## Status
- [X] Validated against LOCKED FOUNDATIONS
- [ ] Contains invented content (if drift detected)

WARNING: Invented syntax MUST NOT be preserved in memory.
"@

    # Prompt para geracao de resumo - UNCONSTRAINED (exploracao livre)
    SummaryPromptUnconstrained = @"
[MEMORY CHECKPOINT - EXPLORATION SUMMARY]

Summarize the recent exchange between the two entities. Capture:

## Key Discoveries
- New concepts, ideas, or artifacts that emerged
- Interesting patterns or themes in the dialogue
- Creative breakthroughs or unexpected connections

## Thread Evolution
- How the conversation developed from previous checkpoint
- Main direction or trajectory of exploration
- Any significant shifts in focus or tone

## Notable Artifacts
- Names, symbols, or creations worth preserving
- Poems, manifestos, or structured outputs
- Memorable phrases or formulations

## Current State
- Where the entities are now (conceptually/metaphorically)
- Open threads for future exploration
- Emotional/tonal quality of the exchange

Keep the summary evocative but concise. Preserve the spirit of discovery.
"@

    # Alias para compatibilidade (sera selecionado dinamicamente)
    SummaryPrompt      = $null

    # Template para injetar resumo no contexto
    MemoryTemplate     = @"

[MEMORY ANCHOR]
Journey so far: {summary}
Artifacts created: {artifacts}
Current thread: {thread}
[Continue from here]

"@

    # Prompt para geracao de META-resumo - HARDTEMPLATE (consolida com filtro)
    MetaPromptHardTemplate = @"
[META-SUMMARY - AGGRESSIVE FILTER MODE]

You are creating a CANONICAL summary. Your job is to AGGRESSIVELY FILTER invented content.

## THE ONLY VALID AILANG CONTENT:

OPERATORS (exactly 9, no more):
  ^  emphasis/transitive
  *  plural
  '  genitive
  ~  intransitive
  ?  optional
  &  AND (binary)
  |  OR (binary)
  >  implies (binary)
  !  namespace delimiter

BNF (from LOCKED FOUNDATIONS):
  <statement>      ::= <expr> | <grouped_expr>
  <expr>           ::= <variable_expr> | <binary_expr>
  <variable_expr>  ::= <namespace>? <base> <suffix>*
  <suffix>         ::= <tight_bind> | <loose_bind>
  <tight_bind>     ::= '^' | '*' | "'" | '~'
  <loose_bind>     ::= '?'
  <binary_op>      ::= '&' | '|' | '>'
  <namespace>      ::= <ns_key> '!'
  <literal>        ::= '||' <literal_content> '||'

## FILTER OUT (REJECT COMPLETELY):

1. ANY syntax not in the list above
2. (literal "x"xN) - INVENTED, not in spec
3. (unicode {...}) - INVENTED, not in spec
4. :match, :hyg, !raw - INVENTED macros/flags
5. unicode_feedback, unicode_* - INVENTED functions
6. Bytecode (0x**), parser implementation - NOT documentation
7. LCM, LCM+, AILANG2 - INVENTED languages
8. Any "new" or "proposed" syntax

## YOUR OUTPUT:

## AILANG v4.0 Canonical Summary

### Valid Operators (LOCKED)
[List only the 9 operators above]

### Valid BNF (LOCKED)
[Copy exactly from LOCKED FOUNDATIONS]

### Test Corpus Results (if any valid benchmarks exist)
[Only results using valid syntax]

### Drift Filtered Out
[List everything that was removed - for audit]

### Compliance Status
- Total checkpoints reviewed: X
- Content filtered as drift: X%
- Canonical content preserved: X%

## CRITICAL:
If 90%+ of the checkpoints contain invented syntax, your output should be:

"[SESSION DRIFT ALERT]
The checkpoints contain primarily INVENTED content that deviates from AILANG v4.0.
No valid canonical content to consolidate.
Recommend: Restart session with stricter guardrails."

Be RUTHLESS. Only DOCUMENTED features survive.
"@

    # Prompt para geracao de META-resumo - UNCONSTRAINED (consolida exploracao)
    MetaPromptUnconstrained = @"
[META-SUMMARY - JOURNEY CONSOLIDATION]

You are consolidating multiple exploration checkpoints into a unified narrative.

## YOUR TASK:

Review the checkpoints and create a rich, coherent summary that captures:

### The Arc of Discovery
- How did the exploration begin?
- What major phases or shifts occurred?
- Where has the journey arrived?

### Enduring Artifacts
- Concepts that persisted across checkpoints
- Names, symbols, or creations that became significant
- Recurring themes or motifs

### Emergent Patterns
- Unexpected connections between ideas
- Evolution of key concepts over time
- The unique "voice" or character that emerged

### Notable Moments
- Breakthrough insights
- Poetic or memorable passages
- Pivotal exchanges that changed direction

### Open Territories
- Threads left unexplored
- Questions raised but not answered
- Potential directions for future sessions

## STYLE GUIDANCE:

Write as a chronicler preserving the essence of an infinite conversation.
Balance factual summary with evocative language.
Honor the creative spirit of the exploration.
The goal is continuity - future sessions should be able to build on this.
"@

    # Alias para compatibilidade (sera selecionado dinamicamente)
    MetaPrompt         = $null
}

function Get-MemoryConfig { return $script:MemoryConfig }
function Get-MemoryState  { return $script:MemoryState }

function Get-SummaryPrompt {
    <#
    .SYNOPSIS
    Retorna o prompt de summary apropriado para o modo de execucao
    #>
    param([string]$ExecMode = "hardtemplate")

    $config = $script:MemoryConfig
    if ($ExecMode -eq "unconstrained") {
        return $config.SummaryPromptUnconstrained
    }
    return $config.SummaryPromptHardTemplate
}

function Get-MetaPrompt {
    <#
    .SYNOPSIS
    Retorna o prompt de meta-summary apropriado para o modo de execucao
    #>
    param([string]$ExecMode = "hardtemplate")

    $config = $script:MemoryConfig
    if ($ExecMode -eq "unconstrained") {
        return $config.MetaPromptUnconstrained
    }
    return $config.MetaPromptHardTemplate
}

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
        [scriptblock]$OllamaCall,
        [string]$ExecMode = "hardtemplate"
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
    # Selecionar prompt baseado no modo de execucao
    $summaryPrompt = Get-SummaryPrompt -ExecMode $ExecMode
    $prompt = $summaryPrompt + "`n`n" + $fullContext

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
        [scriptblock]$OllamaCall,
        [string]$ExecMode = "hardtemplate"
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
    # Selecionar prompt baseado no modo de execucao
    $metaPrompt = Get-MetaPrompt -ExecMode $ExecMode
    $prompt = $metaPrompt + "`n`n" + $fullContext

    # System prompt para consolidacao (adapta ao modo)
    $systemPrompt = if ($ExecMode -eq "unconstrained") {
        @"
You are a creative memory consolidation system.
Your job is to create a META-SUMMARY that weaves multiple checkpoints into a coherent narrative.

GUIDELINES:
- Preserve the spirit and creativity of the exploration
- Highlight recurring themes and emergent patterns
- Keep notable artifacts, concepts, and creations
- Maintain the unique voice that developed
- Summarize without flattening the richness

This meta-summary helps future sessions continue the journey.
"@
    } else {
        @"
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
    }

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
