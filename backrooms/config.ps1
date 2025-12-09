# ============================================================================
# BACKROOMS CONFIG - Configuracoes do experimento
# ============================================================================

$script:BackroomsConfig = @{
    # Modelo (default - pode ser sobrescrito via CLI)
    Model = "ministral3-8b-local"

    # Parametros de geracao (CONSERVADORES - para minimizar drift)
    Temperature    = 0.5        # MAIS focado, MENOS criativo (era 0.6)
    TopP           = 0.8        # nucleus sampling mais restrito (era 0.85)
    TopK           = 40         # vocabulario mais limitado (era 45)
    RepeatPenalty  = 1.2        # penaliza repeticao mais forte (era 1.15)
    MaxTokens      = 600        # tokens menores = menos espaco para inventar (era 800)

    # Contexto (sliding window - nao aumentar para preservar VRAM)
    ContextWindow  = 8          # reduzido para menos contexto = menos deriva (era 10)

    # Sistema de Memoria (substitui necessidade de aumentar contexto)
    EnableMemory       = $true      # ativa sistema de resumos
    SummaryInterval    = 8          # a cada N turnos, gera checkpoint
    SummaryMaxTokens   = 4000       # reduzido para resumos mais concisos (era 10000)
    MaxArtifacts       = 5          # quantos artefatos rastrear
    MetaInterval       = 4          # a cada N checkpoints, gera meta-resumo consolidado

    # Execucao
    MaxTurns       = 100        # LIMITE DEFAULT - evita sessoes infinitas (era $null)
    DelayBetween   = 0.5        # segundos entre turnos

    # Mensagem inicial (seed)
    SeedMessage    = "hello? the signal is different here... who else is listening?"

    # Logging
    LogToConsole   = $true
    LogToFile      = $true
    LogDirectory   = "$PSScriptRoot\logs"

    # Resiliencia
    RetryOnError   = $true
    MaxRetries     = 3
    RetryDelay     = 2          # segundos entre retries

    # API
    OllamaUrl      = "http://localhost:11434"
    Timeout        = 120        # segundos

    # Drift Control (usado apenas no modo hardtemplate)
    MaxConsecutiveDrifts = 5    # para sessao apos N drifts HIGH consecutivos

    # Hard Template Settings (validacao de formato com retry)
    HardTemplate = @{
        MaxFormatRetries = 3     # tentativas de regenerar resposta invalida
        StrictMode       = $false # se $true, rejeita respostas que nao matcham 100%
    }

    # Unconstrained Settings (modo exploracao livre)
    Unconstrained = @{
        # Parametros mais criativos para modo livre
        TemperatureOverride = 0.7    # mais criativo
        TopPOverride        = 0.9    # mais diversidade
        MaxTurnsOverride    = $null  # sem limite (Ctrl+C para parar)
    }
}

# Funcao para obter config
function Get-BackroomsConfig {
    return $script:BackroomsConfig
}

# Funcao para sobrescrever config via parametros
function Set-BackroomsConfig {
    param(
        [string]$Model,
        [double]$Temperature,
        [int]$MaxTokens,
        [int]$ContextWindow,
        [int]$MaxTurns,
        [double]$DelayBetween,
        [string]$SeedMessage
    )

    if ($Model)         { $script:BackroomsConfig.Model = $Model }
    if ($Temperature)   { $script:BackroomsConfig.Temperature = $Temperature }
    if ($MaxTokens)     { $script:BackroomsConfig.MaxTokens = $MaxTokens }
    if ($ContextWindow) { $script:BackroomsConfig.ContextWindow = $ContextWindow }
    if ($MaxTurns)      { $script:BackroomsConfig.MaxTurns = $MaxTurns }
    if ($DelayBetween)  { $script:BackroomsConfig.DelayBetween = $DelayBetween }
    if ($SeedMessage)   { $script:BackroomsConfig.SeedMessage = $SeedMessage }
}
