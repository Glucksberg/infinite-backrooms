# ============================================================================
# BACKROOMS CONFIG - Configuracoes do experimento
# ============================================================================

$script:BackroomsConfig = @{
    # Modelo
    Model = "ministral3-8b-local"

    # Parametros de geracao (ajustados para menos drift/alucinacao)
    Temperature    = 0.6        # mais focado, menos criativo
    TopP           = 0.85       # nucleus sampling mais restrito
    TopK           = 45         # vocabulario mais limitado por step
    RepeatPenalty  = 1.15       # evita loops repetitivos
    MaxTokens      = 800        # tokens suficientes para completar pensamentos

    # Contexto (sliding window - nao aumentar para preservar VRAM)
    ContextWindow  = 10         # ultimas N mensagens mantidas

    # Sistema de Memoria (substitui necessidade de aumentar contexto)
    EnableMemory       = $true      # ativa sistema de resumos
    SummaryInterval    = 8          # a cada N turnos, gera checkpoint
    SummaryMaxTokens   = 10000      # tokens para geracao de resumo (janela propria)
    MaxArtifacts       = 5          # quantos artefatos rastrear
    MetaInterval       = 4          # a cada N checkpoints, gera meta-resumo consolidado

    # Execucao
    MaxTurns       = $null      # $null = infinito (Ctrl+C para parar)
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
