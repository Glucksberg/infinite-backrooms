[CmdletBinding()]
param(
  # Tarefas disponíveis
  [Parameter(Position=0)]
  [ValidateSet('create','run','show','pull','recreate','list','bench','mem','monitor','watch','chat','help')]
  [string]$Task = 'help',

  # Nome do modelo local
  [string]$Name = 'nemo-12b-local',

  # Modelfile a usar (para create); ignorado se -Preset for usado no 'recreate'
  [string]$File = '.\Modelfile',

  # Preset para 'recreate' (mapeia para arquivos em .\presets\)
  [ValidateSet('4k','8k','12k','16k')]
  [string]$Preset = '8k',

  # Modelo base do Ollama (para pull e create)
  [string]$Base = 'mistral-nemo:12b',

  # (Opcional) Caminho para OLLAMA_MODELS — útil para guardar os modelos em outro disco
  [string]$ModelsPath,

  # ---- Parâmetros do bench ----
  [int]$Repeat = 3,                 # número de medições (após 1 warmup)
  [int]$Tokens = 256,               # max_tokens por execução
  [string]$Prompt = "Explique, em portugues claro, em cerca de 8 frases, como funciona a fotossintese. Seja conciso.",
  [switch]$NoWarmup,                # se setado, nao faz aquecimento
  
  # ---- Parametros do monitor ----
  [int]$Interval = 30,               # segundos entre medicoes de VRAM (para monitor)
  [int]$Duration = 600,              # duracao total do monitoramento em segundos
  
  # ---- Parametros do watch ----
  [int]$WatchInterval = 2            # segundos entre atualizacoes (para watch)
)

# Diretório do script (raiz do projeto)
$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path

function Test-Ollama {
  if (-not (Get-Command ollama -ErrorAction SilentlyContinue)) {
    Write-Error "Ollama não encontrado no PATH. Abra o app/instalador do Ollama ou adicione ao PATH."
    exit 1
  }
}

function Use-Preset {
  # Resolve caminhos relativos à raiz do projeto (onde está o make.ps1)
  switch ($Preset) {
    '4k'  { return (Join-Path $ScriptRoot 'presets\Modelfile.4k') }
    '8k'  { return (Join-Path $ScriptRoot 'Modelfile') }
    '12k' { return (Join-Path $ScriptRoot 'presets\Modelfile.12k') }
    '16k' { return (Join-Path $ScriptRoot 'presets\Modelfile.16k') }
  }
}

function Set-ModelsPath {
  if ($ModelsPath) {
    $env:OLLAMA_MODELS = (Resolve-Path $ModelsPath).Path
    Write-Host "Usando OLLAMA_MODELS = $($env:OLLAMA_MODELS)"
  }
}

function Do-Create {
  Test-Ollama
  Set-ModelsPath
  # Resolve caminho relativo para absoluto
  if (-not ([System.IO.Path]::IsPathRooted($File))) {
    $File = (Resolve-Path $File -ErrorAction SilentlyContinue).Path
    if (-not $File) {
      Write-Error "Modelfile '$File' não encontrado no diretório atual."
      exit 1
    }
  }
  if (-not (Test-Path $File)) { Write-Error "Modelfile '$File' não encontrado."; exit 1 }
  Write-Host "Criando/atualizando modelo '$Name' a partir de '$File'..."
  & ollama create $Name -f $File
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & ollama list
}

function Do-Run {
  Test-Ollama
  Set-ModelsPath
  Write-Host "Executando '$Name'..."
  & ollama run $Name
}

function Do-Show {
  Test-Ollama
  Set-ModelsPath
  & ollama show $Name
}

function Do-Pull {
  Test-Ollama
  Set-ModelsPath
  Write-Host "Baixando modelo base '$Base'..."
  & ollama pull $Base
}

function Do-Recreate {
  Test-Ollama
  Set-ModelsPath
  $mf = Use-Preset
  if (-not (Test-Path $mf)) { Write-Error "Preset '$Preset' não encontrado em '$mf'."; exit 1 }
  Write-Host "Criando modelo '$Name' a partir do preset '$Preset' ($mf)..."
  & ollama create $Name -f $mf
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & ollama list
}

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

function Do-Mem {
  $gpu = Get-GPU
  if ($null -eq $gpu) {
    Write-Warning "nvidia-smi não encontrado. Pule este passo ou instale o driver NVIDIA."
    return
  }
  "{0} | VRAM: {1} / {2} MB ({3:P1})" -f $gpu.Name, $gpu.MemUsedMB, $gpu.MemTotalMB, ($gpu.MemUsedMB/$gpu.MemTotalMB)
}

function Ensure-OllamaServer {
  try {
    $resp = Invoke-RestMethod -Method GET -Uri "http://localhost:11434/api/tags" -TimeoutSec 2
    return $true
  } catch {
    Write-Host "Iniciando o servidor do Ollama em background (se a app estiver instalada, já deve subir sozinho)..."
    # Em Windows com app oficial, o serviço já roda. Caso contrário, apenas avisa.
    return $true
  }
}

function Do-Bench {
  Test-Ollama
  Set-ModelsPath
  Ensure-OllamaServer | Out-Null

  # Verifica se o modelo existe localmente
  $exists = (& ollama list) -match "^\s*$Name\s"
  if (-not $exists) {
    Write-Host "Modelo '$Name' não encontrado localmente. Criando a partir de '$File'..."
    if (-not (Test-Path $File)) {
      Write-Error "Modelfile '$File' não encontrado. Crie o modelo com a tarefa 'create' ou informe -File."
      exit 1
    }
    & ollama create $Name -f $File
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  }

  # Warmup (carrega o modelo em VRAM, evita contaminar a média com load)
  if (-not $NoWarmup) {
    Write-Host "Warmup..."
    $warmupBody = @{
      model = $Name
      prompt = "Diga apenas: ok."
      stream = $false
      options = @{ temperature = 0; num_predict = 32; }
    } | ConvertTo-Json -Depth 5
    try { Invoke-RestMethod -Method POST -Uri "http://localhost:11434/api/generate" -Body $warmupBody -ContentType "application/json" | Out-Null } catch {}
    Start-Sleep -Milliseconds 300
  }

  # Benchmark
  $runs = @()
  for ($i = 1; $i -le $Repeat; $i++) {
    Write-Host ("Execução {0}/{1}..." -f $i, $Repeat)
    $body = @{
      model = $Name
      prompt = $Prompt
      stream = $false
      options = @{
        temperature = 0
        num_predict = $Tokens
      }
    } | ConvertTo-Json -Depth 6

    $t0 = Get-Date
    $resp = Invoke-RestMethod -Method POST -Uri "http://localhost:11434/api/generate" -Body $body -ContentType "application/json"
    $t1 = Get-Date

    # Campos úteis retornados pela API do Ollama:
    # load_duration (ns), prompt_eval_count, prompt_eval_duration (ns), eval_count, eval_duration (ns)
    $evalTokens = [int]($resp.eval_count)
    $evalMs = [double]($resp.eval_duration) / 1e6
    $loadMs = if ($resp.load_duration) { [double]$resp.load_duration / 1e6 } else { 0 }
    $wallMs = ($t1 - $t0).TotalMilliseconds
    $tokPerSec = if ($evalMs -gt 0) { $evalTokens / ($evalMs/1000.0) } else { 0 }

    $gpu = Get-GPU
    $memStr = if ($gpu) { ("{0}/{1} MB" -f $gpu.MemUsedMB, $gpu.MemTotalMB) } else { "nvidia-smi indisponível" }

    $runs += [pscustomobject]@{
      run = $i
      tokens = $evalTokens
      eval_ms = [math]::Round($evalMs,0)
      load_ms = [math]::Round($loadMs,0)
      wall_ms = [math]::Round($wallMs,0)
      tok_s = [math]::Round($tokPerSec,2)
      vram = $memStr
    }
  }

  # Resumo
  $avgTokS = "{0:N2}" -f ($runs.tok_s | Measure-Object -Average | Select-Object -ExpandProperty Average)
  $avgWall = "{0:N0}" -f ($runs.wall_ms | Measure-Object -Average | Select-Object -ExpandProperty Average)
  Write-Host ""
  Write-Host "===== RESULTADOS ====="
  $runs | Format-Table -AutoSize
  Write-Host ("Média: {0} tok/s | {1} ms wall" -f $avgTokS, $avgWall)
}

function Do-List {
  Test-Ollama
  & ollama list
}

function Do-Monitor {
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
}

function Do-Watch {
  # Executa o script watch.ps1
  $watchScript = Join-Path $ScriptRoot "scripts\watch.ps1"
  if (-not (Test-Path $watchScript)) {
    Write-Error "Script watch.ps1 não encontrado em $watchScript"
    exit 1
  }
  
  & $watchScript -Interval $WatchInterval -Model $Name
}

function Do-Chat {
  # Executa o script chat.ps1 (registra sessão e limpa ao sair)
  $chatScript = Join-Path $ScriptRoot "scripts\chat.ps1"
  if (-not (Test-Path $chatScript)) {
    Write-Error "Script chat.ps1 não encontrado em $chatScript"
    exit 1
  }
  & $chatScript -Model $Name
}

switch ($Task) {
  'create'   { Do-Create; break }
  'run'      { Do-Run; break }
  'show'     { Do-Show; break }
  'pull'     { Do-Pull; break }
  'recreate' { Do-Recreate; break }
  'bench'    { Do-Bench; break }
  'mem'      { Do-Mem; break }
  'monitor'  { Do-Monitor; break }
  'watch'    { Do-Watch; break }
  'chat'     { Do-Chat; break }
  'list'     { Do-List; break }
  default {
    Write-Host @"
Uso:
  .\make.ps1 pull [-Base mistral-nemo:12b]
  .\make.ps1 create   [-Name nemo-12b-local] [-File .\Modelfile] [-ModelsPath D:\ollama-models]
  .\make.ps1 run      [-Name nemo-12b-local]
  .\make.ps1 show     [-Name nemo-12b-local]
  .\make.ps1 list
  .\make.ps1 recreate [-Preset 4k|8k|12k|16k] [-Name nemo-12k]
  .\make.ps1 mem
  .\make.ps1 watch    [-Name nemo-12b-local] [-WatchInterval 2]
  .\make.ps1 chat     [-Name nemo-12b-local]  # inicia chat com logging automático em sessions\<Name>.messages.json
  .\make.ps1 monitor  [-Interval 30] [-Duration 600]
  .\make.ps1 bench    [-Name nemo-12b-local] [-Tokens 256] [-Repeat 3] [-Prompt '...'] [-NoWarmup] [-ModelsPath D:\...]
Exemplos:
  .\make.ps1 pull
  .\make.ps1 create -Name nemo-12b-local -File .\Modelfile
  .\make.ps1 recreate -Preset 12k -Name nemo-12k
  .\make.ps1 run -Name nemo-12b-local
  .\make.ps1 show -Name nemo-12b-local
  .\make.ps1 mem
  .\make.ps1 watch -Name nemo-12b-local -WatchInterval 2
  .\make.ps1 chat -Name nemo-12b-local
  .\make.ps1 monitor -Interval 30 -Duration 300
  .\make.ps1 bench -Name nemo-12b-local -Tokens 512 -Repeat 3
"@
  }
}

