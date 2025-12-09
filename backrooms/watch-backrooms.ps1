# ============================================================================
# BACKROOMS WATCH - Monitor em tempo real para sessoes Infinite Backrooms
# ============================================================================
# Uso: .\watch-backrooms.ps1 [-Interval 2] [-SessionDir "path/to/session_folder"]
# Pressione Ctrl+C para sair
# ============================================================================

param(
    [int]$Interval = 2,
    [string]$SessionDir,   # Pasta da sessao (nova estrutura)
    [string]$SessionFile   # Compatibilidade com estrutura antiga
)

$ErrorActionPreference = "SilentlyContinue"

# Resolver ScriptDir de forma robusta
$ScriptDir = $PSScriptRoot
if (-not $ScriptDir) {
    $ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
}
if (-not $ScriptDir) {
    $ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
}

# Carregar config do backrooms
. "$ScriptDir\config.ps1"
$Config = Get-BackroomsConfig

# ============================================================================
# FUNCOES DE COLETA
# ============================================================================

function Get-GPU {
    if (-not (Get-Command nvidia-smi -ErrorAction SilentlyContinue)) { return $null }
    try {
        $g = nvidia-smi --query-gpu=name,memory.used,memory.total,utilization.gpu,temperature.gpu --format=csv,noheader,nounits 2>$null
        $parts = $g -split ',\s*'
        [pscustomobject]@{
            Name       = $parts[0].Trim()
            MemUsedMB  = [int]$parts[1]
            MemTotalMB = [int]$parts[2]
            GPUUtil    = [int]$parts[3]
            Temp       = [int]$parts[4]
        }
    } catch { return $null }
}

function Get-OllamaProcess {
    $proc = Get-Process -Name "ollama" -ErrorAction SilentlyContinue
    if ($proc) {
        return [pscustomobject]@{
            Running  = $true
            MemoryMB = [math]::Round(($proc | Measure-Object WorkingSet64 -Sum).Sum / 1MB, 1)
            Count    = $proc.Count
        }
    }
    return [pscustomobject]@{ Running = $false; MemoryMB = 0; Count = 0 }
}

function Get-LogsDirectory {
    # Usar caminho absoluto baseado na localização do script
    $scriptPath = $PSCommandPath
    if (-not $scriptPath) { $scriptPath = $MyInvocation.MyCommand.Path }
    if (-not $scriptPath) { $scriptPath = $MyInvocation.MyCommand.Definition }

    $logsDir = $null
    if ($scriptPath) {
        $logsDir = Join-Path (Split-Path -Parent $scriptPath) "logs"
    }

    # Fallbacks
    if (-not $logsDir -or -not (Test-Path $logsDir -ErrorAction SilentlyContinue)) {
        $alternatives = @(
            (Join-Path $ScriptDir "logs"),
            (Join-Path $PWD "backrooms\logs"),
            (Join-Path $PWD "logs"),
            "C:\Users\Markus\Desktop\PROJETOS\mistral-nemo-12b-local\backrooms\logs"
        )
        foreach ($alt in $alternatives) {
            if ($alt -and (Test-Path $alt -ErrorAction SilentlyContinue)) {
                $logsDir = $alt
                break
            }
        }
    }

    return $logsDir
}

function Get-LatestSession {
    $logsDir = Get-LogsDirectory
    if (-not $logsDir -or -not (Test-Path $logsDir -ErrorAction SilentlyContinue)) { return $null }

    # Primeiro: procurar por pastas de sessao (nova estrutura)
    $folders = @(Get-ChildItem -Path $logsDir -Directory -Filter "session_*" -ErrorAction SilentlyContinue)
    if ($folders.Count -gt 0) {
        $latest = $folders | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        return @{
            Type = "folder"
            Path = $latest.FullName
            TurnsFile = Join-Path $latest.FullName "turns.md"
        }
    }

    # Fallback: procurar por arquivos .md (estrutura antiga)
    $files = @(Get-ChildItem -Path $logsDir -Filter "session_*.md" -ErrorAction SilentlyContinue)
    if ($files.Count -gt 0) {
        $latest = $files | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        return @{
            Type = "file"
            Path = $latest.FullName
            TurnsFile = $latest.FullName
        }
    }

    return $null
}

function Get-SessionStats {
    param(
        [hashtable]$Session  # @{ Type, Path, TurnsFile }
    )

    $empty = [pscustomobject]@{
        Exists       = $false
        TurnCount    = 0
        LastTurn     = $null
        LastEntity   = $null
        LastMessage  = $null
        FileSize     = 0
        LastUpdate   = $null
        IsActive     = $false
        SummaryCount = 0
        SessionType  = "unknown"
    }

    if (-not $Session -or -not $Session.TurnsFile) { return $empty }
    if (-not (Test-Path $Session.TurnsFile -ErrorAction SilentlyContinue)) { return $empty }

    $file = Get-Item $Session.TurnsFile -ErrorAction SilentlyContinue
    if (-not $file) { return $empty }

    $content = Get-Content -Path $Session.TurnsFile -Raw -ErrorAction SilentlyContinue
    if (-not $content) { return $empty }

    # Contar turnos (## Turn N)
    $turnMatches = [regex]::Matches($content, '## Turn (\d+)')
    $turnCount = $turnMatches.Count
    $lastTurnNum = 0
    if ($turnCount -gt 0) {
        $lastTurnNum = [int]$turnMatches[$turnCount - 1].Groups[1].Value
    }

    # Ultimo entity (### NODE-1, ### NODE-2, ### RESEARCH-1, ### RESEARCH-2, ### ARCH-1, ### ARCH-2)
    $entityMatches = [regex]::Matches($content, '### (NODE-\d|RESEARCH-\d|ARCH-\d)')
    $lastEntity = "N/A"
    if ($entityMatches.Count -gt 0) {
        $lastEntity = $entityMatches[$entityMatches.Count - 1].Groups[1].Value
    }

    # Ultima mensagem (preview simples)
    $lastMessage = ""
    $lines = $content -split "`n"
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        $line = $lines[$i].Trim()
        if ($line -and -not $line.StartsWith("#") -and -not $line.StartsWith("---") -and -not $line.StartsWith("**")) {
            $lastMessage = if ($line.Length -gt 100) { $line.Substring(0, 100) + "..." } else { $line }
            break
        }
    }

    # Verificar se esta ativo (modificado nos ultimos 30s)
    $lastWrite = $file.LastWriteTime
    $elapsed = (Get-Date) - $lastWrite
    $isActive = $elapsed.TotalSeconds -lt 30

    # Contar summaries (se for pasta)
    $summaryCount = 0
    if ($Session.Type -eq "folder") {
        $summaries = @(Get-ChildItem -Path $Session.Path -Filter "summary_*.md" -ErrorAction SilentlyContinue)
        $summaryCount = $summaries.Count
    }

    return [pscustomobject]@{
        Exists       = $true
        TurnCount    = $lastTurnNum
        LastTurn     = $lastTurnNum
        LastEntity   = $lastEntity
        LastMessage  = $lastMessage
        FileSize     = [math]::Round($file.Length / 1KB, 1)
        LastUpdate   = $lastWrite
        IsActive     = $isActive
        SummaryCount = $summaryCount
        SessionType  = $Session.Type
    }
}

function Get-ModelTimeout {
    param([string]$ModelName)
    try {
        $output = & ollama ps 2>$null
        foreach ($line in $output) {
            if ($line -match $ModelName) {
                if ($line -match '(\d+)\s+minutes?\s+from\s+now') { return "{0} min" -f $matches[1] }
                elseif ($line -match '(\d+)\s+seconds?\s+from\s+now') { return "{0} sec" -f $matches[1] }
            }
        }
    } catch {}
    return "n/a"
}

function Get-ActiveModel {
    <#
    .SYNOPSIS
    Detecta qual modelo esta realmente carregado no Ollama
    #>
    try {
        $output = & ollama ps 2>$null
        foreach ($line in $output) {
            # Procura por ministral3-8b-local ou ministral3-14b-local
            if ($line -match '(ministral3-\d+b-local)') {
                return $matches[1]
            }
            # Fallback para outros modelos
            if ($line -match '^(\S+-local)') {
                return $matches[1]
            }
        }
    } catch {}
    return $null
}

function Format-ElapsedTime {
    param([datetime]$Time)
    $elapsed = (Get-Date) - $Time
    if ($elapsed.TotalSeconds -lt 60) { return "{0:N0}s ago" -f $elapsed.TotalSeconds }
    elseif ($elapsed.TotalMinutes -lt 60) { return "{0:N0}m ago" -f $elapsed.TotalMinutes }
    else { return "{0:N1}h ago" -f $elapsed.TotalHours }
}

# ============================================================================
# MAIN
# ============================================================================

# Detectar sessao
$currentSession = $null
if ($SessionDir) {
    # Nova estrutura: pasta especificada
    $currentSession = @{
        Type = "folder"
        Path = $SessionDir
        TurnsFile = Join-Path $SessionDir "turns.md"
    }
} elseif ($SessionFile) {
    # Estrutura antiga: arquivo especificado
    $currentSession = @{
        Type = "file"
        Path = $SessionFile
        TurnsFile = $SessionFile
    }
} else {
    # Auto-detectar
    $currentSession = Get-LatestSession
}

$Host.UI.RawUI.WindowTitle = "Backrooms Watch"
$startTime = Get-Date
$updateCount = 0
$script:CachedTimeout = $null

try {
    [Console]::CursorVisible = $false
} catch {}

try {
    while ($true) {
        # Redetectar sessao mais recente a cada 10 updates (se nao foi especificada)
        if ($updateCount % 10 -eq 0 -and -not $PSBoundParameters.ContainsKey('SessionDir') -and -not $PSBoundParameters.ContainsKey('SessionFile')) {
            $currentSession = Get-LatestSession
        }

        # Coletar dados
        $gpu = Get-GPU
        $ollama = Get-OllamaProcess
        $session = Get-SessionStats -Session $currentSession
        $uptime = (Get-Date) - $startTime

        # Cache timeout e modelo ativo (chamadas lentas)
        if ($updateCount % 5 -eq 0) {
            $script:CachedActiveModel = Get-ActiveModel
            if ($script:CachedActiveModel) {
                $script:CachedTimeout = Get-ModelTimeout -ModelName $script:CachedActiveModel
            } else {
                $script:CachedTimeout = "n/a"
            }
        }
        $activeModel = if ($script:CachedActiveModel) { $script:CachedActiveModel } else { "none loaded" }
        $modelTimeout = if ($script:CachedTimeout) { $script:CachedTimeout } else { "n/a" }

        # Calcular velocidade (turnos por minuto)
        $turnsPerMin = 0
        if ($session.IsActive -and $session.TurnCount -gt 0 -and $session.LastUpdate) {
            $sessionDuration = (Get-Date) - $session.LastUpdate.AddSeconds(-($session.TurnCount * 15))  # estimativa
            if ($sessionDuration.TotalMinutes -gt 0) {
                $turnsPerMin = [math]::Round($session.TurnCount / [math]::Max($sessionDuration.TotalMinutes, 0.5), 1)
            }
        }

        # Renderizar
        Clear-Host

        # Header ASCII
        Write-Host ""
        Write-Host "  +---------------------------------------------------------+" -ForegroundColor DarkCyan
        Write-Host "  |           INFINITE BACKROOMS - LIVE MONITOR             |" -ForegroundColor Cyan
        Write-Host "  +---------------------------------------------------------+" -ForegroundColor DarkCyan
        Write-Host ""

        # Status da Sessao
        Write-Host "  SESSION" -ForegroundColor Yellow
        if ($session.Exists) {
            $statusColor = if ($session.IsActive) { "Green" } else { "DarkGray" }
            $statusText = if ($session.IsActive) { "ACTIVE" } else { "IDLE" }
            $structureText = if ($session.SessionType -eq "folder") { "folder" } else { "legacy" }
            Write-Host ("    Status:     [{0}] ({1})" -f $statusText, $structureText) -ForegroundColor $statusColor
            Write-Host ("    Turns:      {0}" -f $session.TurnCount) -ForegroundColor White
            if ($session.SummaryCount -gt 0) {
                Write-Host ("    Summaries:  {0}" -f $session.SummaryCount) -ForegroundColor DarkYellow
            }
            # Detectar cor baseada no tipo de entity
            $entityColor = switch -Regex ($session.LastEntity) {
                "NODE-1" { "Cyan" }
                "NODE-2" { "Magenta" }
                "RESEARCH-1" { "Green" }
                "RESEARCH-2" { "Yellow" }
                "ARCH-1" { "DarkCyan" }
                "ARCH-2" { "DarkYellow" }
                default { "White" }
            }
            Write-Host ("    Last:       {0}" -f $session.LastEntity) -ForegroundColor $entityColor
            Write-Host ("    Updated:    {0}" -f (Format-ElapsedTime $session.LastUpdate)) -ForegroundColor Gray
            Write-Host ("    File:       {0} KB" -f $session.FileSize) -ForegroundColor DarkGray
            if ($session.LastMessage) {
                Write-Host ""
                Write-Host "    Last message:" -ForegroundColor DarkGray
                $msgColor = switch -Regex ($session.LastEntity) {
                    "NODE-1" { "DarkCyan" }
                    "NODE-2" { "DarkMagenta" }
                    "RESEARCH-1" { "DarkGreen" }
                    "RESEARCH-2" { "DarkYellow" }
                    "ARCH-1" { "Cyan" }
                    "ARCH-2" { "Yellow" }
                    default { "Gray" }
                }
                Write-Host ("    > {0}" -f $session.LastMessage) -ForegroundColor $msgColor
            }
        } else {
            Write-Host "    No active session found" -ForegroundColor DarkGray
            Write-Host "    Run backrooms.bat to start" -ForegroundColor DarkGray
        }

        Write-Host ""
        Write-Host "  ---------------------------------------------------------" -ForegroundColor DarkGray
        Write-Host ""

        # GPU
        Write-Host "  GPU" -ForegroundColor Magenta
        if ($gpu) {
            $memPercent = [math]::Round(($gpu.MemUsedMB / $gpu.MemTotalMB) * 100, 1)
            $barLen = [math]::Min([math]::Round($memPercent / 2), 40)
            $memBar = ([char]9608).ToString() * $barLen
            $memBarEmpty = ([char]9617).ToString() * (40 - $barLen)
            $barColor = if ($memPercent -gt 90) { 'Red' } elseif ($memPercent -gt 75) { 'Yellow' } else { 'Green' }

            $gpuState = if ($gpu.GPUUtil -gt 50) { "GENERATING" } elseif ($gpu.GPUUtil -gt 10) { "PROCESSING" } elseif ($gpu.MemUsedMB -gt 5000) { "LOADED" } else { "IDLE" }
            $stateColor = switch ($gpuState) { "GENERATING" { "Green" } "PROCESSING" { "Yellow" } "LOADED" { "Cyan" } default { "DarkGray" } }

            Write-Host ("    VRAM:       {0}/{1} MB ({2}%)" -f $gpu.MemUsedMB, $gpu.MemTotalMB, $memPercent) -ForegroundColor White
            Write-Host ("    [{0}{1}]" -f $memBar, $memBarEmpty) -ForegroundColor $barColor
            Write-Host ("    Util:       {0}% | Temp: {1}C | [{2}]" -f $gpu.GPUUtil, $gpu.Temp, $gpuState) -ForegroundColor $stateColor
        } else {
            Write-Host "    nvidia-smi not available" -ForegroundColor DarkGray
        }

        Write-Host ""

        # Ollama
        Write-Host "  OLLAMA" -ForegroundColor Blue
        if ($ollama.Running) {
            # Mostrar modelo ativo com indicador de tamanho
            $modelColor = if ($activeModel -match '14b') { 'Cyan' } elseif ($activeModel -match '8b') { 'Green' } else { 'White' }
            $modelSize = if ($activeModel -match '14b') { '(9GB)' } elseif ($activeModel -match '8b') { '(6GB)' } else { '' }
            Write-Host ("    Model:      {0} {1}" -f $activeModel, $modelSize) -ForegroundColor $modelColor
            Write-Host ("    RAM:        {0} MB" -f $ollama.MemoryMB) -ForegroundColor Gray
            $timeoutColor = if ($modelTimeout -eq "n/a") { 'DarkGray' } elseif ($modelTimeout -match '^\d+ sec') { 'Red' } else { 'Green' }
            Write-Host ("    Unloads:    {0}" -f $modelTimeout) -ForegroundColor $timeoutColor
        } else {
            Write-Host "    NOT RUNNING" -ForegroundColor Red
        }

        Write-Host ""
        Write-Host "  ---------------------------------------------------------" -ForegroundColor DarkGray

        # Footer
        Write-Host ("  Monitor: {0:D2}:{1:D2}:{2:D2} | Updates: {3} | {4}" -f $uptime.Hours, $uptime.Minutes, $uptime.Seconds, $updateCount, (Get-Date).ToString("HH:mm:ss")) -ForegroundColor DarkGray
        Write-Host "  Refresh: ${Interval}s | Ctrl+C to exit" -ForegroundColor DarkGray

        $updateCount++
        Start-Sleep -Seconds $Interval
    }
} catch {
    Write-Host ""
    Write-Host "Monitor stopped." -ForegroundColor Yellow
} finally {
    try { [Console]::CursorVisible = $true } catch {}
}
