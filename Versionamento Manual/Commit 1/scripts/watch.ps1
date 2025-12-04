# Script de monitoramento contínuo em tempo real
# Uso: .\scripts\watch.ps1 [-Interval 2] [-Model nemo-12b-local]
# Pressione Ctrl+C para sair

Param(
    [int]$Interval = 2,              # Segundos entre atualizações (padrão 2s)
    [string]$Model = "nemo-12b-local"  # Nome do modelo para monitorar
)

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
$lastUpdate = Get-Date
$startTime = Get-Date
$updateCount = 0

# Loop principal
try {
    while ($true) {
        # Limpar tela e voltar ao topo
        Clear-Host
        
        # Cabeçalho
        # ASCII-only header to avoid encoding issues in some consoles
        Write-Host "================================================================" -ForegroundColor Cyan
        Write-Host "||          OLLAMA MODEL MONITOR - Realtime                    ||" -ForegroundColor Cyan
        Write-Host "================================================================" -ForegroundColor Cyan
        Write-Host ""
        
        # Informações do modelo
        # ASCII-only label
        Write-Host "MODEL: $Model" -ForegroundColor Yellow
        $modelExists = Test-ModelLoaded
        if ($modelExists) {
            # ASCII-only status text
            Write-Host "   Status: " -NoNewline
            Write-Host "Available" -ForegroundColor Green
        } else {
            # ASCII-only status text
            Write-Host "   Status: " -NoNewline
            Write-Host "Not found" -ForegroundColor Red
        }
        Write-Host ""
        
        # Informações da GPU
        # ASCII-only section header
        Write-Host "GPU (NVIDIA)" -ForegroundColor Magenta
        $gpu = Get-GPU
        if ($gpu) {
            $memPercent = [math]::Round(($gpu.MemUsedMB / $gpu.MemTotalMB) * 100, 1)
            # ASCII-only progress bar to avoid encoding issues
            $memBar = "#" * [math]::Min([math]::Round($memPercent / 2), 50)
            $memBarEmpty = "-" * (50 - [math]::Min([math]::Round($memPercent / 2), 50))
            
            Write-Host "   Name:        $($gpu.Name)"
            Write-Host "   VRAM:        $($gpu.MemUsedMB) / $($gpu.MemTotalMB) MB ($memPercent%)"
            Write-Host "   Bar:         " -NoNewline
            # Thresholds: red > 90%, yellow > 85% (warn earlier to avoid stutter)
            if ($memPercent -gt 90) {
                Write-Host $memBar -ForegroundColor Red -NoNewline
            } elseif ($memPercent -gt 85) {
                Write-Host $memBar -ForegroundColor Yellow -NoNewline
            } else {
                Write-Host $memBar -ForegroundColor Green -NoNewline
            }
            Write-Host $memBarEmpty -ForegroundColor DarkGray
            # ASCII-only labels
            Write-Host "   Utilization:  $($gpu.GPUUtil)%"
            Write-Host "   Temperature: $($gpu.Temp) C"
            
            if ($gpu.MemUsedMB -gt 7000) {
                Write-Host "   State:      " -NoNewline
                if ($gpu.GPUUtil -gt 10) {
                    Write-Host "Model in use (generating tokens)" -ForegroundColor Green
                } else {
                    Write-Host "Model loaded (idle)" -ForegroundColor Yellow
                }
            } else {
                Write-Host "   State:      " -NoNewline
                Write-Host "Model not loaded" -ForegroundColor Gray
            }
        } else {
            Write-Host "   nvidia-smi not available" -ForegroundColor Yellow
        }
        Write-Host ""
        
        # Processos Ollama
        # ASCII-only section header
        Write-Host "OLLAMA PROCESSES" -ForegroundColor Blue
        $ollamaProc = Get-OllamaProcess
        if ($ollamaProc.Running) {
            Write-Host "   Status:      Running ($($ollamaProc.Count) process(es))"
            Write-Host "   CPU Time (s): $($ollamaProc.CPU)"
            Write-Host "   RAM:         $($ollamaProc.MemoryMB) MB"
        } else {
            Write-Host "   Status:      Not running" -ForegroundColor Red
        }
        Write-Host ""
        
        # Estatísticas do monitoramento
        # ASCII-only section header
        Write-Host "STATISTICS" -ForegroundColor Cyan
        $uptime = (Get-Date) - $startTime
        # Correct formatting: use -f on the string before passing to Write-Host
        Write-Host ("   Uptime: {0:D2}:{1:D2}:{2:D2}" -f $uptime.Hours, $uptime.Minutes, $uptime.Seconds)
        Write-Host "   Updates: $updateCount"
        $timeStr = (Get-Date).ToString("HH:mm:ss")
        Write-Host "   Last update: $timeStr"
        Write-Host ""
        
        # Rodapé
        # ASCII-only footer
        Write-Host "================================================================" -ForegroundColor DarkGray
        Write-Host "Updating every $Interval second(s) | Press Ctrl+C to exit" -ForegroundColor DarkGray
        
        $updateCount++
        $lastUpdate = Get-Date
        Start-Sleep -Seconds $Interval
    }
} catch {
    Write-Host ""
    Write-Host "Monitoramento interrompido." -ForegroundColor Yellow
}

