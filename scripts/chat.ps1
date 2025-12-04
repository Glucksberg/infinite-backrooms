Param(
    [string]$Model = "nemo-12b-local",   # Model name
    [string]$SessionFile,                # Optional path to messages.json
    [bool]$ResetOnStart = $true,         # Start with empty session file
    [bool]$TruncateOnExit = $true,       # Clear file when exiting
    [int]$TimeoutSec = 120,              # HTTP timeout for requests (increased)
    [int]$MaxMessages = 30               # Max messages to render in UI
)

# Script root to resolve default paths
$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$sessionDir = Join-Path $ScriptRoot "sessions"
$logDir = Join-Path $ScriptRoot "logs"
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
$LogFile = Join-Path $logDir ("{0}_{1}.log" -f $Model, (Get-Date -Format "yyyy-MM-dd"))

# Logging function
function Write-Log {
    param([string]$Level, [string]$Message)
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $entry = "[$timestamp] [$Level] $Message"
    Add-Content -Path $LogFile -Value $entry -Encoding UTF8
}

Write-Log "INFO" "=== Chat session started ==="
Write-Log "INFO" "Model: $Model | Timeout: ${TimeoutSec}s"
if (-not $SessionFile) {
    if (-not (Test-Path $sessionDir)) { New-Item -ItemType Directory -Path $sessionDir | Out-Null }
    $SessionFile = Join-Path $sessionDir ("{0}.messages.json" -f $Model)
}

# Render an ASCII-only header for the chat UI (avoids encoding issues)
function Render-Header {
    # Purpose: header improves readability of the CLI chat interface
    Write-Host "============================================" -ForegroundColor DarkGray
    Write-Host "##   ##  #####  ##   ##  ##   ##   ##### " -ForegroundColor Cyan
    Write-Host "##  ##     ##   ###  ##  ##   ##  ##   ##" -ForegroundColor Cyan
    Write-Host "## ##      ##   #### ##  ##   ##  ##   ##" -ForegroundColor Cyan
    Write-Host "####       ##   ## ####  #######  ##   ##" -ForegroundColor Cyan
    Write-Host "## ##      ##   ##  ###  ##   ##  ##   ##" -ForegroundColor Cyan
    Write-Host "##  ##     ##   ##   ##  ##   ##  ##   ##" -ForegroundColor Cyan
    Write-Host "##   ##  #####  ##   ##  ##   ##   ##### " -ForegroundColor Cyan
    Write-Host "    kinho CLI - proprietary chatbot      " -ForegroundColor DarkGray
    Write-Host "============================================" -ForegroundColor DarkGray
    Write-Host ""
    Write-Host ("Model: {0}" -f $Model) -ForegroundColor Yellow
}

# Render a footer with quick help
function Render-Footer {
    # Purpose: show available commands for better UX
    Write-Host ""
    Write-Host "Commands: /help  /clear  /reset  /exit" -ForegroundColor DarkGray
}

# Render the last N messages with simple colors
function Render-Messages {
    param([object[]]$Messages, [int]$Limit = 30)
    # Purpose: improve message readability in console
    if (-not $Messages) { return }
    $toShow = if ($Messages.Count -gt $Limit) { $Messages[$Messages.Count-$Limit..($Messages.Count-1)] } else { $Messages }
    foreach ($m in $toShow) {
        $role = [string]$m.role
        $content = [string]$m.content
        if ($role -eq 'user') {
            Write-Host "You: " -NoNewline -ForegroundColor Yellow
            Write-Host $content
        } elseif ($role -eq 'assistant') {
            Write-Host "Assistant: " -NoNewline -ForegroundColor Green
            Write-Host $content
        } elseif ($role -eq 'system') {
            Write-Host "System: " -NoNewline -ForegroundColor Magenta
            Write-Host $content
        } else {
            Write-Host ("{0}: " -f $role) -NoNewline -ForegroundColor Gray
            Write-Host $content
        }
        Write-Host ""
    }
}

# Minimal context usage probe (same approach as in the monitor)
function Probe-ContextUsage {
    param([object[]]$Messages, [int]$NumCtx = 4096, [int]$Timeout = 5)
    # Purpose: show context usage percentage after replies (guides resets)
    try {
        $body = @{
            model    = $Model
            messages = $Messages
            stream   = $false
            options  = @{ num_predict = 0; num_ctx = $NumCtx }
        } | ConvertTo-Json -Depth 8
        $resp = Invoke-RestMethod -Method POST -Uri "http://localhost:11434/api/chat" -Body $body -ContentType "application/json" -TimeoutSec $Timeout
        $used = if ($resp.prompt_eval_count) { [int]$resp.prompt_eval_count } else { $null }
        if ($used -ne $null -and $NumCtx -gt 0) {
            $pct = [math]::Round(($used / $NumCtx) * 100, 1)
            return [pscustomobject]@{ UsedTokens = $used; NumCtx = $NumCtx; Percent = $pct }
        }
    } catch {}
    return $null
}

function Initialize-SessionFile {
    param([string]$Path, [bool]$Reset)
    if ($Reset -or -not (Test-Path $Path)) {
        Set-Content -Path $Path -Value "[]" -Encoding UTF8
    } else {
        # Validate JSON; if invalid, reset
        try {
            $null = (Get-Content -Raw -Path $Path | ConvertFrom-Json)
        } catch {
            Set-Content -Path $Path -Value "[]" -Encoding UTF8
        }
    }
}

function Load-Messages {
    param([string]$Path)
    try {
        $raw = Get-Content -Raw -Path $Path
        $arr = $raw | ConvertFrom-Json
        if (-not $arr) { return @() }
        return @($arr)
    } catch {
        return @()
    }
}

function Save-Messages {
    param([string]$Path, [object[]]$Messages)
    $json = $Messages | ConvertTo-Json -Depth 8
    Set-Content -Path $Path -Value $json -Encoding UTF8
}

function Send-Chat {
    param(
        [string]$ModelName,
        [object[]]$Messages,
        [int]$Timeout
    )
    # Purpose: send non-streaming chat request (simpler & stable)
    $body = @{
        model    = $ModelName
        messages = $Messages
        stream   = $false
    } | ConvertTo-Json -Depth 8
    return Invoke-RestMethod -Method POST -Uri "http://localhost:11434/api/chat" -Body $body -ContentType "application/json" -TimeoutSec $Timeout
}

function Append-Message {
    param([object[]]$Messages, [string]$Role, [string]$Content)
    return $Messages + @(@{ role = $Role; content = $Content })
}

# Simple spinner while a background job runs
function Show-Spinner {
    param([System.Management.Automation.Job]$Job, [string]$Label = "Thinking")
    # Purpose: provide visual feedback while waiting for model
    $frames = @("|", "/", "-", "\")
    $i = 0
    while ($Job.State -eq 'Running') {
        Write-Host ("`r{0} {1} " -f $frames[$i % $frames.Count], $Label) -NoNewline -ForegroundColor DarkGray
        Start-Sleep -Milliseconds 120
        $i++
    }
    Write-Host "`r" -NoNewline
}

try {
    Initialize-SessionFile -Path $SessionFile -Reset:$ResetOnStart
    $messages = Load-Messages -Path $SessionFile

    # Initial render
    Clear-Host
    Render-Header
    Write-Host ("Session file: {0}" -f $SessionFile) -ForegroundColor DarkGray
    Render-Footer

    while ($true) {
        # Clear and render once per loop to avoid duplicated transcript
        Clear-Host
        Render-Header
        Write-Host ("Session file: {0}" -f $SessionFile) -ForegroundColor DarkGray
        Render-Messages -Messages $messages -Limit $MaxMessages
        Render-Footer
        $user = Read-Host "You"
        if ($null -eq $user) { continue }
        $trim = $user.Trim()
        if ($trim.Length -eq 0) { continue }

        # Commands to improve UX
        switch -Regex ($trim.ToLower()) {
            '^/exit$' { break }
            '^/help$' {
                Write-Host "Commands: /help  /clear  /reset  /exit" -ForegroundColor DarkGray
                continue
            }
            '^/clear$' {
                Clear-Host
                Render-Header
                Write-Host ("Session file: {0}" -f $SessionFile) -ForegroundColor DarkGray
                Render-Footer
                continue
            }
            '^/reset$' {
                $messages = @()
                Save-Messages -Path $SessionFile -Messages $messages
                Write-Host "Session reset." -ForegroundColor Yellow
                continue
            }
        }

        if ($user.Trim().Length -eq 0) { continue }

        $messages = Append-Message -Messages $messages -Role "user" -Content $user
        Save-Messages -Path $SessionFile -Messages $messages

        Write-Log "INFO" "User message: $user"

        # Background job to call the API so we can show a spinner
        $job = Start-Job -ScriptBlock {
            param($ModelName, $Msgs, $TOut, $LogPath)

            function Log { param($Lvl, $Msg)
                $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
                Add-Content -Path $LogPath -Value "[$ts] [$Lvl] $Msg" -Encoding UTF8
            }

            $body = @{
                model    = $ModelName
                messages = $Msgs
                stream   = $false
            } | ConvertTo-Json -Depth 8

            Log "DEBUG" "Sending request to Ollama API..."
            Log "DEBUG" "Request body length: $($body.Length) chars"

            try {
                $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
                $r = Invoke-RestMethod -Method POST -Uri "http://localhost:11434/api/chat" -Body $body -ContentType "application/json" -TimeoutSec $TOut
                $stopwatch.Stop()

                Log "INFO" "Response received in $($stopwatch.ElapsedMilliseconds)ms"
                Log "DEBUG" "Response content length: $([string]$r.message.content.Length) chars"

                [pscustomobject]@{ Ok = $true; Content = [string]$r.message.content; TimeMs = $stopwatch.ElapsedMilliseconds }
            } catch {
                $errMsg = $_.Exception.Message
                $errType = $_.Exception.GetType().Name
                Log "ERROR" "Request failed: [$errType] $errMsg"
                if ($_.Exception.InnerException) {
                    Log "ERROR" "Inner: $($_.Exception.InnerException.Message)"
                }
                [pscustomobject]@{ Ok = $false; Content = "Error: $errMsg"; TimeMs = 0 }
            }
        } -ArgumentList $Model, $messages, $TimeoutSec, $LogFile

        Show-Spinner -Job $job -Label "Thinking"
        Receive-Job -Job $job -Wait | ForEach-Object { $result = $_ }
        Remove-Job -Job $job -Force | Out-Null

        if (-not $result.Ok) {
            Write-Log "ERROR" "API call failed: $($result.Content)"
            Write-Host $result.Content -ForegroundColor Red
            continue
        }

        Write-Log "INFO" "Assistant response received (${result.TimeMs}ms)"

        Write-Host ""
        Write-Host "Assistant:" -ForegroundColor Yellow
        Write-Host $result.Content
        Write-Host ""

        $messages = Append-Message -Messages $messages -Role "assistant" -Content $result.Content
        Save-Messages -Path $SessionFile -Messages $messages

        # Optional: show context usage with a quick probe (uses default 4096)
        $ctx = Probe-ContextUsage -Messages $messages -NumCtx 4096 -Timeout 5
        if ($ctx) {
            $color = 'Green'
            if ($ctx.Percent -gt 90) { $color = 'Red' }
            elseif ($ctx.Percent -gt 85) { $color = 'Yellow' }
            Write-Host ("Context: {0}/{1} ({2}%)" -f $ctx.UsedTokens, $ctx.NumCtx, $ctx.Percent) -ForegroundColor $color
        }
    }
} finally {
    Write-Log "INFO" "=== Chat session ended ==="
    if ($TruncateOnExit) {
        # Clear the session file on exit (fresh start next time)
        Set-Content -Path $SessionFile -Value "[]" -Encoding UTF8
    }
    Write-Host "Chat ended." -ForegroundColor Yellow
    Write-Host ("Log file: {0}" -f $LogFile) -ForegroundColor DarkGray
}


