# Script de monitoramento contínuo em tempo real
# Uso: .\scripts\watch.ps1 [-Interval 2] [-Model nemo-12b-local]
# Pressione Ctrl+C para sair

Param(
    [int]$Interval = 2,              # Refresh interval seconds (default 2s)
    [string]$Model = "nemo-12b-local",  # Model name to monitor

    # Optional context usage probe:
    # Provide either a plain prompt file (text) or a messages file (JSON array with role/content fields)
    [string]$PromptFile,
    [string]$MessagesFile,
    # Override for num_ctx if detection fails
    [int]$NumCtxOverride,
    # Timeout seconds for probe HTTP calls
    [int]$ProbeTimeoutSec = 5,
    # Idle timeout: skip probe if session file not modified within this many seconds
    # This allows the model to unload from VRAM when chat is inactive
    [int]$IdleTimeoutSec = 120
)

# Root dir for this script to resolve defaults
$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path

# Default session file if none provided: sessions/<Model>.messages.json (auto-created)
if (-not $PromptFile -and -not $MessagesFile) {
    $sessionDir = Join-Path $ScriptRoot 'sessions'
    if (-not (Test-Path $sessionDir)) { New-Item -ItemType Directory -Path $sessionDir | Out-Null }
    $MessagesFile = Join-Path $sessionDir ("{0}.messages.json" -f $Model)
    if (-not (Test-Path $MessagesFile)) { Set-Content -Path $MessagesFile -Value '[]' -Encoding UTF8 }
}

# Keep last good probe source to mitigate transient read/parse errors
$script:LastProbeSource = $null

# Check if a file was modified within the last N seconds
function Test-FileRecentlyModified {
    param([string]$Path, [int]$WithinSeconds)
    if (-not $Path -or -not (Test-Path $Path)) { return $false }
    try {
        $lastWrite = (Get-Item $Path).LastWriteTime
        $elapsed = (Get-Date) - $lastWrite
        return ($elapsed.TotalSeconds -le $WithinSeconds)
    } catch {
        return $false
    }
}

# Get model unload timeout from ollama ps
function Get-ModelTimeout {
    param([string]$ModelName)
    try {
        $output = & ollama ps 2>$null
        foreach ($line in $output) {
            if ($line -match $ModelName) {
                # Parse "X minutes from now" or "X seconds from now"
                if ($line -match '(\d+)\s+minutes?\s+from\s+now') {
                    return "{0} min" -f $matches[1]
                } elseif ($line -match '(\d+)\s+seconds?\s+from\s+now') {
                    return "{0} sec" -f $matches[1]
                }
            }
        }
    } catch {}
    return "n/a"
}


function Get-GPU {
    if (-not (Get-Command nvidia-smi -ErrorAction SilentlyContinue)) {
        return $null
    }
    try {
        $g = nvidia-smi --query-gpu=name,memory.used,memory.total,utilization.gpu,temperature.gpu --format=csv,noheader,nounits 2>$null
        $parts = $g -split ',\s*'
        [pscustomobject]@{
            Name = $parts[0].Trim()
            MemUsedMB = [int]$parts[1]
            MemTotalMB = [int]$parts[2]
            GPUUtil = [int]$parts[3]
            Temp = [int]$parts[4]
        }
    } catch { return $null }
}

function Get-OllamaProcess {
    $proc = Get-Process -Name "ollama" -ErrorAction SilentlyContinue
    if ($proc) {
        $cpu = [math]::Round(($proc | Measure-Object CPU -Sum).Sum, 1)
        $mem = [math]::Round(($proc | Measure-Object WorkingSet64 -Sum).Sum / 1MB, 1)
        return [pscustomobject]@{
            Running = $true
            CPU = $cpu
            MemoryMB = $mem
            Count = $proc.Count
        }
    }
    return [pscustomobject]@{
        Running = $false
        CPU = 0
        MemoryMB = 0
        Count = 0
    }
}

function Test-ModelLoaded {
    # Try the HTTP API with a slightly longer timeout (some setups are slow)
    try {
        $resp = Invoke-RestMethod -Method GET -Uri "http://localhost:11434/api/tags" -TimeoutSec 3 -ErrorAction Stop
        $models = $resp.models | Where-Object { $_.name -like "$Model*" }
        if ($models.Count -gt 0) { return $true }
    } catch {}

    # Fallback: use 'ollama show' which returns exit code 0 if the model exists
    try {
        $null = & ollama show $Model 2>$null
        if ($LASTEXITCODE -eq 0) { return $true }
    } catch {}

    return $false
}

function Get-ModelInfo {
    try {
        $info = & ollama show $Model 2>$null
        if ($LASTEXITCODE -eq 0) {
            return $info
        }
    } catch {}
    return $null
}

# Extract num_ctx for the model by parsing the output of 'ollama show'.
# Returns an integer num_ctx or $null if not found.
function Get-ModelNumCtx {
    $info = Get-ModelInfo
    if (-not $info) { return $null }

    # Try common patterns that appear in 'ollama show' output
    $patterns = @(
        'num_ctx\s*[:=]\s*(\d+)',
        'PARAMETER\s+num_ctx\s+(\d+)'
    )
    foreach ($p in $patterns) {
        $m = [regex]::Match($info, $p, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($m.Success) {
            return [int]$m.Groups[1].Value
        }
    }
    return $null
}

# Read probe source from files if provided. Returns a hashtable with:
#   Mode = 'prompt' or 'messages'
#   Data = string (prompt) or array (messages)
# Returns $null if neither is provided.
function Get-ProbeSource {
    if ($MessagesFile -and (Test-Path $MessagesFile)) {
        # Retry small delay to avoid reading file mid-write
        for ($i = 0; $i -lt 2; $i++) {
            try {
                $json = Get-Content -Raw -Path $MessagesFile
                $arr = $json | ConvertFrom-Json
                if ($arr -and $arr.Count -ge 1) {
                    return @{ Mode = 'messages'; Data = $arr }
                } else {
                    break
                }
            } catch {
                Start-Sleep -Milliseconds 80
            }
        }
    }
    if ($PromptFile -and (Test-Path $PromptFile)) {
        for ($i = 0; $i -lt 2; $i++) {
            try {
                $text = Get-Content -Raw -Path $PromptFile
                if ($text -and $text.Trim().Length -gt 0) {
                    return @{ Mode = 'prompt'; Data = $text }
                } else {
                    break
                }
            } catch {
                Start-Sleep -Milliseconds 80
            }
        }
    }
    return $null
}

# Probe context usage using num_predict=0.
# Returns object: UsedTokens, NumCtx, Percent, Error
function Invoke-ContextProbe {
    param(
        [string]$ModelName,
        [int]$NumCtx,
        [hashtable]$Probe
    )
    if (-not $Probe -or -not $NumCtx -or $NumCtx -le 0) {
        return [pscustomobject]@{ UsedTokens = $null; NumCtx = $NumCtx; Percent = $null; Error = 'no_probe' }
    }

    # Helper: build a single prompt from chat-style messages for /api/generate
    function Build-PromptFromMessages {
        param([object[]]$Msgs)
        # Purpose: concatenate messages with role labels to approximate the chat prompt
        $lines = New-Object System.Collections.Generic.List[string]
        foreach ($m in $Msgs) {
            $role = [string]$m.role
            $content = [string]$m.content
            if ($role -and $content) {
                $label = switch ($role.ToLower()) {
                    'system'     { 'System' }
                    'user'       { 'User' }
                    'assistant'  { 'Assistant' }
                    default      { $role }
                }
                $lines.Add(('{0}: {1}' -f $label, $content))
            }
        }
        return ($lines -join [Environment]::NewLine)
    }

    try {
        # Use /api/generate for reliable eval metrics (prompt_eval_count)
        $prompt = if ($Probe.Mode -eq 'messages') { Build-PromptFromMessages -Msgs $Probe.Data } else { [string]$Probe.Data }
        $body = @{ model = $ModelName; prompt = $prompt; stream = $false; options = @{ num_predict = 0; num_ctx = $NumCtx } } | ConvertTo-Json -Depth 6
        $resp = Invoke-RestMethod -Method POST -Uri "http://localhost:11434/api/generate" -Body $body -ContentType "application/json" -TimeoutSec $ProbeTimeoutSec
        $used = if ($resp.prompt_eval_count) { [int]$resp.prompt_eval_count } else { $null }
        if ($used -ne $null -and $NumCtx -gt 0) {
            $pct = [math]::Round(($used / $NumCtx) * 100, 1)
            return [pscustomobject]@{ UsedTokens = $used; NumCtx = $NumCtx; Percent = $pct; Error = $null }
        }
        return [pscustomobject]@{ UsedTokens = $null; NumCtx = $NumCtx; Percent = $null; Error = 'no_eval' }
    } catch {
        return [pscustomobject]@{ UsedTokens = $null; NumCtx = $NumCtx; Percent = $null; Error = 'http_error' }
    }
}

function Format-Time {
    param([datetime]$Time)
    if ($Time) {
        $elapsed = (Get-Date) - $Time
        if ($elapsed.TotalSeconds -lt 60) {
            # ASCII-only time format
            return "{0:N0}s ago" -f $elapsed.TotalSeconds
        } elseif ($elapsed.TotalMinutes -lt 60) {
            return "{0:N0}min ago" -f $elapsed.TotalMinutes
        } else {
            return "{0:N1}h ago" -f $elapsed.TotalHours
        }
    }
    return "Never"
}

# Configurar console
$Host.UI.RawUI.WindowTitle = "Ollama Monitor - $Model"
$startTime = Get-Date
$updateCount = 0
$script:LastContextValue = $null  # Store last known context value
$script:CachedModelTimeout = $null
$modelExists = $true  # Assume true initially

# Prepare context probe state (probeSource will be reloaded each refresh)
# Try to detect num_ctx once; if not found, we will fallback later per-iteration
$modelNumCtx = Get-ModelNumCtx

# Loop principal
try {
    [Console]::CursorVisible = $false

    while ($true) {
        # Collect all data first (before clearing screen to reduce flicker)
        $gpu = Get-GPU
        $ollamaProc = Get-OllamaProcess
        $uptime = (Get-Date) - $startTime

        # These calls can be slow - only do every 5 updates
        if ($updateCount % 5 -eq 0) {
            $modelExists = Test-ModelLoaded
            $script:CachedModelTimeout = Get-ModelTimeout -ModelName $Model
        }
        $modelTimeout = if ($script:CachedModelTimeout) { $script:CachedModelTimeout } else { "n/a" }

        # Context probe (only if chat active AND model not busy generating)
        $sessionFilePath = if ($MessagesFile) { $MessagesFile } elseif ($PromptFile) { $PromptFile } else { $null }
        $chatIsActive = Test-FileRecentlyModified -Path $sessionFilePath -WithinSeconds $IdleTimeoutSec
        $modelIsBusy = $gpu -and $gpu.GPUUtil -gt 30
        $ctxDisplay = $null
        $ctxColor = 'DarkGray'

        if ($modelIsBusy) {
            # Model is generating - skip probe to avoid blocking
            if ($script:LastContextValue) {
                $ctxDisplay = "{0}/{1} ({2}%) [busy]" -f $script:LastContextValue.Tokens, $script:LastContextValue.NumCtx, $script:LastContextValue.Percent
            } else {
                $ctxDisplay = "busy (generating)"
            }
            $ctxColor = 'Yellow'
        } elseif ($chatIsActive) {
            # Chat is active and model idle - do probe
            $probeSource = Get-ProbeSource
            if (-not $probeSource -and $script:LastProbeSource) { $probeSource = $script:LastProbeSource }
            if ($probeSource) {
                $effectiveNumCtx = if ($NumCtxOverride -and $NumCtxOverride -gt 0) { $NumCtxOverride } elseif ($modelNumCtx -and $modelNumCtx -gt 0) { $modelNumCtx } else { 4096 }
                $ctx = Invoke-ContextProbe -ModelName $Model -NumCtx $effectiveNumCtx -Probe $probeSource
                if ($ctx.Percent -ne $null) {
                    $script:LastProbeSource = $probeSource
                    $script:LastContextValue = @{ Tokens = $ctx.UsedTokens; NumCtx = $ctx.NumCtx; Percent = $ctx.Percent }
                    $ctxDisplay = "{0}/{1} ({2}%)" -f $ctx.UsedTokens, $ctx.NumCtx, $ctx.Percent
                    $ctxColor = if ($ctx.Percent -gt 90) { 'Red' } elseif ($ctx.Percent -gt 85) { 'Yellow' } else { 'Green' }
                } elseif ($script:LastContextValue) {
                    $ctxDisplay = "{0}/{1} ({2}%) [stale]" -f $script:LastContextValue.Tokens, $script:LastContextValue.NumCtx, $script:LastContextValue.Percent
                } else {
                    $ctxDisplay = "probe failed"
                }
            } else {
                $ctxDisplay = "no session data"
            }
        } else {
            # Chat is idle - show last known value
            if ($script:LastContextValue) {
                $ctxDisplay = "{0}/{1} ({2}%) [idle]" -f $script:LastContextValue.Tokens, $script:LastContextValue.NumCtx, $script:LastContextValue.Percent
            } else {
                $ctxDisplay = "idle"
            }
        }

        # Now render everything at once
        Clear-Host
        Write-Host "================================================================" -ForegroundColor Cyan
        Write-Host "||          OLLAMA MODEL MONITOR - Realtime                    ||" -ForegroundColor Cyan
        Write-Host "================================================================" -ForegroundColor Cyan
        Write-Host ""
        Write-Host ("MODEL: {0}" -f $Model) -ForegroundColor Yellow
        if ($modelExists) { Write-Host "   Status: Available" -ForegroundColor Green } else { Write-Host "   Status: Not found" -ForegroundColor Red }
        Write-Host ""
        Write-Host "GPU (NVIDIA)" -ForegroundColor Magenta
        if ($gpu) {
            $memPercent = [math]::Round(($gpu.MemUsedMB / $gpu.MemTotalMB) * 100, 1)
            $memBar = "#" * [math]::Min([math]::Round($memPercent / 2), 50)
            $memBarEmpty = "-" * (50 - [math]::Min([math]::Round($memPercent / 2), 50))
            $barColor = if ($memPercent -gt 90) { 'Red' } elseif ($memPercent -gt 85) { 'Yellow' } else { 'Green' }
            $state = if ($gpu.MemUsedMB -gt 7000) { if ($gpu.GPUUtil -gt 30) { "Model in use (generating)" } else { "Model loaded (idle)" } } else { "Model not loaded" }
            $stateColor = if ($state -like "Model in use*") { 'Green' } elseif ($state -like "Model loaded*") { 'Yellow' } else { 'Gray' }
            Write-Host ("   VRAM:  {0}/{1} MB ({2}%)" -f $gpu.MemUsedMB, $gpu.MemTotalMB, $memPercent)
            Write-Host ("   Bar:   [{0}{1}]" -f $memBar, $memBarEmpty) -ForegroundColor $barColor
            Write-Host ("   GPU:   {0}% | {1}C | {2}" -f $gpu.GPUUtil, $gpu.Temp, $state) -ForegroundColor $stateColor
        } else {
            Write-Host "   VRAM:  n/a" -ForegroundColor DarkGray
        }
        Write-Host ""
        Write-Host "OLLAMA" -ForegroundColor Blue
        if ($ollamaProc.Running) {
            Write-Host ("   Processes: {0} | RAM: {1} MB" -f $ollamaProc.Count, $ollamaProc.MemoryMB)
        } else {
            Write-Host "   Status: Not running" -ForegroundColor Red
        }
        $timeoutColor = if ($modelTimeout -eq "n/a") { 'DarkGray' } elseif ($modelTimeout -match '^\d+ sec') { 'Red' } elseif ($modelTimeout -match '^[12] min') { 'Yellow' } else { 'Green' }
        Write-Host ("   Unloads in: {0}" -f $modelTimeout) -ForegroundColor $timeoutColor
        Write-Host ("   Context:    {0}" -f $ctxDisplay) -ForegroundColor $ctxColor
        Write-Host ""
        Write-Host ("Uptime: {0:D2}:{1:D2}:{2:D2} | Updates: {3} | {4}" -f $uptime.Hours, $uptime.Minutes, $uptime.Seconds, $updateCount, (Get-Date).ToString("HH:mm:ss")) -ForegroundColor DarkGray
        Write-Host "================================================================" -ForegroundColor DarkGray
        Write-Host ("Refresh: {0}s | Idle timeout: {1}s | Ctrl+C to exit" -f $Interval, $IdleTimeoutSec) -ForegroundColor DarkGray

        $updateCount++
        Start-Sleep -Seconds $Interval
    }
} catch {
    Write-Host ""
    Write-Host "Monitoramento interrompido." -ForegroundColor Yellow
} finally {
    try { [Console]::CursorVisible = $true } catch {}
}

