# Script para monitorar VRAM ao longo do tempo
# Uso: .\scripts\monitor-vram.ps1 [-Interval 30] [-Duration 600]

Param(
    [int]$Interval = 30,      # Segundos entre medições
    [int]$Duration = 600      # Duração total em segundos (padrão 10 minutos)
)

function Get-GPU {
    if (-not (Get-Command nvidia-smi -ErrorAction SilentlyContinue)) {
        return $null
    }
    try {
        $g = nvidia-smi --query-gpu=name,memory.used,memory.total --format=csv,noheader,nounits 2>$null
        $parts = $g -split ',\s*'
        [pscustomobject]@{
            Name = $parts[0]
            MemUsedMB = [int]$parts[1]
            MemTotalMB = [int]$parts[2]
        }
    } catch { return $null }
}

Write-Host "Monitorando VRAM a cada $Interval segundos por $Duration segundos..."
Write-Host "Pressione Ctrl+C para parar antes do tempo."
Write-Host ""

$startTime = Get-Date
$endTime = $startTime.AddSeconds($Duration)
$count = 0

while ((Get-Date) -lt $endTime) {
    $gpu = Get-GPU
    if ($gpu) {
        $percent = [math]::Round(($gpu.MemUsedMB / $gpu.MemTotalMB) * 100, 1)
        $elapsed = [math]::Round(((Get-Date) - $startTime).TotalSeconds, 0)
        Write-Host "[$elapsed s] VRAM: $($gpu.MemUsedMB) / $($gpu.MemTotalMB) MB ($percent%)"
    } else {
        Write-Warning "nvidia-smi não disponível"
        break
    }
    
    $count++
    Start-Sleep -Seconds $Interval
}

Write-Host ""
Write-Host "Monitoramento concluído. Total de medições: $count"





