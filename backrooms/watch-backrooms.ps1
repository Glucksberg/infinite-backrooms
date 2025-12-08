# ============================================================================
# BACKROOMS WATCH - Monitor em tempo real para sessoes Infinite Backrooms
# ============================================================================
# Uso: .\watch-backrooms.ps1 [-Interval 2] [-SessionFile "path/to/session.md"]
# Pressione Ctrl+C para sair
# ============================================================================

param(
    [int]$Interval = 2,
    [string]$SessionFile  # Se nao especificado, detecta o mais recente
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

function Get-LatestSessionFile {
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

    if (-not $logsDir -or -not (Test-Path $logsDir -ErrorAction SilentlyContinue)) { return $null }

    $files = @(Get-ChildItem -Path $logsDir -Filter "session_*.md" -ErrorAction SilentlyContinue)
    if ($files.Count -gt 0) {
        $latest = $files | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        return $latest.FullName
    }
    return $null
}

function Get-SessionStats {
    param([string]$FilePath)

    $empty = [pscustomobject]@{
        Exists      = $false
        TurnCount   = 0
        LastTurn    = $null
        LastEntity  = $null
        LastMessage = $null
        FileSize    = 0
        LastUpdate  = $null
        IsActive    = $false
    }

    if (-not $FilePath) { return $empty }
    if (-not (Test-Path $FilePath -ErrorAction SilentlyContinue)) { return $empty }

    $file = Get-Item $FilePath -ErrorAction SilentlyContinue
    if (-not $file) { return $empty }

    $content = Get-Content -Path $FilePath -Raw -ErrorAction SilentlyContinue
    if (-not $content) { return $empty }

    # Contar turnos (## Turn N)
    $turnMatches = [regex]::Matches($content, '## Turn (\d+)')
    $turnCount = $turnMatches.Count
    $lastTurnNum = 0
    if ($turnCount -gt 0) {
        $lastTurnNum = [int]$turnMatches[$turnCount - 1].Groups[1].Value
    }

    # Ultimo entity (### NODE-1 ou ### NODE-2)
    $entityMatches = [regex]::Matches($content, '### (NODE-\d)')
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

    return [pscustomobject]@{
        Exists      = $true
        TurnCount   = $lastTurnNum
        LastTurn    = $lastTurnNum
        LastEntity  = $lastEntity
        LastMessage = $lastMessage
        FileSize    = [math]::Round($file.Length / 1KB, 1)
        LastUpdate  = $lastWrite
        IsActive    = $isActive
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
if (-not $SessionFile) {
    $SessionFile = Get-LatestSessionFile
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
        # Redetectar sessao mais recente a cada 10 updates
        if ($updateCount % 10 -eq 0 -and -not $PSBoundParameters.ContainsKey('SessionFile')) {
            $SessionFile = Get-LatestSessionFile
        }

        # Coletar dados
        $gpu = Get-GPU
        $ollama = Get-OllamaProcess
        $session = Get-SessionStats -FilePath $SessionFile
        $uptime = (Get-Date) - $startTime

        # Cache timeout (chamada lenta)
        if ($updateCount % 5 -eq 0) {
            $script:CachedTimeout = Get-ModelTimeout -ModelName $Config.Model
        }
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
            Write-Host ("    Status:     [{0}]" -f $statusText) -ForegroundColor $statusColor
            Write-Host ("    Turns:      {0}" -f $session.TurnCount) -ForegroundColor White
            Write-Host ("    Last:       {0}" -f $session.LastEntity) -ForegroundColor $(if ($session.LastEntity -eq "NODE-1") { "Cyan" } else { "Magenta" })
            Write-Host ("    Updated:    {0}" -f (Format-ElapsedTime $session.LastUpdate)) -ForegroundColor Gray
            Write-Host ("    File:       {0} KB" -f $session.FileSize) -ForegroundColor DarkGray
            if ($session.LastMessage) {
                Write-Host ""
                Write-Host "    Last message:" -ForegroundColor DarkGray
                $msgColor = if ($session.LastEntity -eq "NODE-1") { "DarkCyan" } else { "DarkMagenta" }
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
            Write-Host ("    Model:      {0}" -f $Config.Model) -ForegroundColor White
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
