1) Modelfile (preset padrão – 8k, seguro em 12 GB)
# Mistral NeMo 12B — preset 8k (seguro para 12 GB VRAM)
# Observação: comentários em linha separada evitam problemas de parsing.

FROM mistral-nemo:12b
PARAMETER num_ctx 8192
PARAMETER num_gpu 999

2) presets\Modelfile.12k (um pouco mais de contexto; teste VRAM)
# Mistral NeMo 12B — preset 12k (use se sobrar VRAM; caso dê OOM, reduza)
FROM mistral-nemo:12b
PARAMETER num_ctx 12288
PARAMETER num_gpu 999

3) presets\Modelfile.16k (limite para 12 GB; talvez precise reduzir)
# Mistral NeMo 12B — preset 16k (pode estourar VRAM em 12 GB; use com cautela)
FROM mistral-nemo:12b
PARAMETER num_ctx 16384
PARAMETER num_gpu 999


Dica: se faltar VRAM, primeiro reduza num_ctx (ex.: 4096–8192). num_gpu 999 apenas “pede” para offloadar tudo que couber; o Ollama ajusta para o máximo possível.

4) scripts\create.ps1
Param(
  [string]$Name = "nemo-12b-local",
  [string]$File = "Modelfile"
)

if (-not (Test-Path $File)) {
  Write-Error "Arquivo '$File' não encontrado."
  exit 1
}

Write-Host "Criando/atualizando modelo '$Name' a partir de '$File'..."
# Se o FROM não estiver baixado, o Ollama fará o download automaticamente.
$proc = Start-Process -FilePath "ollama" -ArgumentList @("create", $Name, "-f", $File) -NoNewWindow -PassThru -Wait
if ($proc.ExitCode -ne 0) {
  Write-Error "Falha ao criar o modelo (exit $($proc.ExitCode))."
  exit $proc.ExitCode
}

Write-Host "OK. Modelos disponíveis:"
ollama list

5) scripts\run.ps1
Param(
  [string]$Name = "nemo-12b-local"
)
Write-Host "Executando '$Name'..."
ollama run $Name

6) scripts\show.ps1
Param(
  [string]$Name = "nemo-12b-local"
)
ollama show $Name

7) scripts\recreate-from-preset.ps1 (para gerar variações com outro ctx)
Param(
  [ValidateSet("8k","12k","16k")]
  [string]$Preset = "12k",
  [string]$Name = ""
)

$map = @{
  "8k"  = ".\Modelfile"
  "12k" = ".\presets\Modelfile.12k"
  "16k" = ".\presets\Modelfile.16k"
}

$mf = $map[$Preset]
if (-not (Test-Path $mf)) { Write-Error "Preset '$Preset' não encontrado."; exit 1 }

if ([string]::IsNullOrWhiteSpace($Name)) {
  $Name = "nemo-12b-$Preset"
}

Write-Host "Criando modelo '$Name' do preset '$Preset'..."
& "$PSScriptRoot\create.ps1" -Name $Name -File $mf

8) .gitignore
# Não versionar artefatos de ambiente e scripts temporários
*.log
*.tmp
*.bak

# Evitar acidentalmente versionar modelos pesados (se mudar OLLAMA_MODELS para dentro do projeto)
models/
downloads/
**/*.gguf
**/*.bin
**/*.safetensors

# PowerShell artifacts
*.ps1xml

9) README.md
# Mistral NeMo 12B — projeto local (Ollama)

Este projeto versiona **Modelfiles** e **scripts** para criar/rodar o Mistral NeMo 12B no **Ollama (Windows)**.

## Pré-requisitos
- Ollama instalado no Windows (app oficial).
- GPU NVIDIA (RTX 3080 Ti 12 GB recomendada).
- (Opcional) `nvidia-smi` disponível no PATH para checar VRAM.

## Primeiro uso

### 1) (Opcional) Baixar o modelo base
Você pode simplesmente pular este passo e deixar o `ollama create` baixar o `FROM` sozinho.


ollama pull mistral-nemo:12b


### 2) Criar o modelo local (preset padrão 8k)


pwsh -File .\scripts\create.ps1 -Name nemo-12b-local -File .\Modelfile


### 3) Rodar


pwsh -File .\scripts\run.ps1 -Name nemo-12b-local


### 4) Ver parâmetros/snapshot


pwsh -File .\scripts\show.ps1 -Name nemo-12b-local


## Presets de contexto
- `Modelfile` (8k) — **seguro** para 12 GB VRAM.
- `presets/Modelfile.12k` — usa mais VRAM; teste.
- `presets/Modelfile.16k` — pode estourar VRAM; use com cautela.

Crie um modelo a partir de um preset:


pwsh -File .\scripts\recreate-from-preset.ps1 -Preset 12k -Name nemo-12b-12k


## Dicas de estabilidade e performance
- Se ocorrer **OOM** ou travar ao gerar, reduza `num_ctx`.
- `num_gpu 999` pede offload máximo à GPU; o Ollama limita ao que couber.
- Após o **primeiro download**, o uso é **offline** (o Ollama não envia prompts para a internet).
- Para guardar os modelos em outro disco (SSD rápido), defina a variável de ambiente:
  - Sessão atual:
    ```
    $env:OLLAMA_MODELS = "D:\ollama-models"
    ```
  - Permanente (novo terminal):
    ```
    setx OLLAMA_MODELS "D:\ollama-models"
    ```
  Depois, feche e reabra o Ollama/app/terminal para valer.

## Comandos úteis


ollama list # lista modelos locais
ollama show mistral-nemo:12b
ollama show nemo-12b-local


## Troubleshooting
- **Baixo throughput / lentidão**: verifique se o modelo está na GPU (VRAM ocupada em `nvidia-smi`). Reduza `num_ctx`.
- **Falha ao criar**: rode `ollama pull mistral-nemo:12b` e repita `create`.
- **Conflito de nomes**: use `-Name` diferente para manter variações (ex.: `nemo-12b-12k`).

Como usar agora (passo-a-passo rapidinho)

No PowerShell, dentro da pasta do projeto:

# criar pastas
mkdir -Force .\presets, .\scripts | Out-Null

# (cole os arquivos conforme acima)

# opcional: se o pull já estiver rodando, pode deixar concluir;
# se não, siga direto para criar a partir do Modelfile:
pwsh -File .\scripts\create.ps1 -Name nemo-12b-local -File .\Modelfile

# rodar
pwsh -File .\scripts\run.ps1 -Name nemo-12b-local



bora! segue o make.ps1 atualizado com o atalho bench (benchmark de tokens/s) e mem (VRAM). Pode substituir o arquivo anterior por este — nada do que você já fez é invalidado.

make.ps1 (coloque na raiz do projeto; substitua o anterior)
[CmdletBinding()]
param(
  # Tarefas disponíveis
  [Parameter(Position=0)]
  [ValidateSet('create','run','show','pull','recreate','list','bench','mem','help')]
  [string]$Task = 'help',

  # Nome do modelo local
  [string]$Name = 'nemo-12b-local',

  # Modelfile a usar (para create); ignorado se -Preset for usado no 'recreate'
  [string]$File = '.\Modelfile',

  # Preset para 'recreate' (mapeia para arquivos em .\presets\)
  [ValidateSet('8k','12k','16k')]
  [string]$Preset = '8k',

  # Modelo base do Ollama (para pull e create)
  [string]$Base = 'mistral-nemo:12b',

  # (Opcional) Caminho para OLLAMA_MODELS — útil para guardar os modelos em outro disco
  [string]$ModelsPath,

  # ---- Parâmetros do bench ----
  [int]$Repeat = 3,                 # número de medições (após 1 warmup)
  [int]$Tokens = 256,               # max_tokens por execução
  [string]$Prompt = "Explique, em português claro, em cerca de 8 frases, como funciona a fotossíntese. Seja conciso.",
  [switch]$NoWarmup                 # se setado, não faz aquecimento
)

function Test-Ollama {
  if (-not (Get-Command ollama -ErrorAction SilentlyContinue)) {
    Write-Error "Ollama não encontrado no PATH. Abra o app/instalador do Ollama ou adicione ao PATH."
    exit 1
  }
}

function Use-Preset {
  switch ($Preset) {
    '8k'  { return '.\Modelfile' }
    '12k' { return '.\presets\Modelfile.12k' }
    '16k' { return '.\presets\Modelfile.16k' }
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

switch ($Task) {
  'create'   { Do-Create; break }
  'run'      { Do-Run; break }
  'show'     { Do-Show; break }
  'pull'     { Do-Pull; break }
  'recreate' { Do-Recreate; break }
  'bench'    { Do-Bench; break }
  'mem'      { Do-Mem; break }
  'list'     { Do-List; break }
  default {
    Write-Host @"
Uso:
  .\make.ps1 pull [-Base mistral-nemo:12b]
  .\make.ps1 create   [-Name nemo-12b-local] [-File .\Modelfile] [-ModelsPath D:\ollama-models]
  .\make.ps1 run      [-Name nemo-12b-local]
  .\make.ps1 show     [-Name nemo-12b-local]
  .\make.ps1 list
  .\make.ps1 recreate [-Preset 8k|12k|16k] [-Name nemo-12k]
  .\make.ps1 mem
  .\make.ps1 bench    [-Name nemo-12b-local] [-Tokens 256] [-Repeat 3] [-Prompt '...'] [-NoWarmup] [-ModelsPath D:\...]
Exemplos:
  .\make.ps1 pull
  .\make.ps1 create -Name nemo-12b-local -File .\Modelfile
  .\make.ps1 recreate -Preset 12k -Name nemo-12k
  .\make.ps1 run -Name nemo-12b-local
  .\make.ps1 show -Name nemo-12b-local
  .\make.ps1 mem
  .\make.ps1 bench -Name nemo-12b-local -Tokens 512 -Repeat 3
"@
  }
}

Como usar (exemplos)
# benchmark padrão (3 repetições, 256 tokens, com warmup)
.\make.ps1 bench

# benchmark com prompt customizado e 512 tokens
.\make.ps1 bench -Tokens 512 -Prompt "Resuma a história do Brasil em 10 frases."

# sem warmup (mede inclusive o primeiro carregamento)
.\make.ps1 bench -NoWarmup

# checar VRAM rapidamente
.\make.ps1 mem


Dica: os números de tokens/s usam os campos eval_count e eval_duration da API do Ollama (tempo puro de decodificação, sem carga). O wall_ms inclui tudo (HTTP, parse, etc.).


Boa! Pra chat curto e rápido, a regra é: reduzir o que pesa (KV-cache e texto gerado) e deixar defaults “enxutos”. Abaixo te passo um preset 4k FAST e como escolher no dia-a-dia.

O que acelera de verdade em chat curto

num_ctx menor → menos KV-cache na VRAM → mais folga e tokens/s.

Limitar num_predict (tamanho máximo da resposta).

System prompt enxuto pedindo respostas curtas (reduz tokens gerados).

num_gpu 999 pra offload total do que couber na 3080 Ti.

(Opcional) Sampling simples: top_k, top_p, repeat_penalty — não muda muito a velocidade, mas ajuda a manter respostas objetivas.

1) Novo preset: presets/Modelfile.4k

Crie este arquivo:

# Mistral NeMo 12B — FAST 4k para chat curto
# Pensado para RTX 3080 Ti 12 GB: máximo de offload + contexto mínimo.

FROM mistral-nemo:12b

# Contexto reduzido (KV-cache pequeno) = mais velocidade/estabilidade
PARAMETER num_ctx 4096

# Tentar jogar o máximo possível na GPU
PARAMETER num_gpu 999

# Amarrar respostas curtas por padrão (pode sobrescrever via API/opções)
PARAMETER num_predict 256

# Sampling enxuto e estável
PARAMETER temperature 0.6
PARAMETER top_p 0.9
PARAMETER top_k 40
PARAMETER repeat_penalty 1.1
PARAMETER repeat_last_n 64

# System padrão focado em objetividade (pode remover se não quiser esse viés)
SYSTEM Você é objetivo e claro. Responda em até 4 frases. Use bullet points quando ajudar a leitura.


Quer a mesma coisa sem system prompt fixo? Duplique para presets/Modelfile.4k-nosys e remova a linha SYSTEM ....

2) Pequena atualização no make.ps1

No seu make.ps1, adicione '4k' às opções:

Onde tem:

[ValidateSet('8k','12k','16k')]
[string]$Preset = '8k',


troque por:

[ValidateSet('4k','8k','12k','16k')]
[string]$Preset = '8k',


Na função Use-Preset:

function Use-Preset {
  switch ($Preset) {
    '4k'  { return '.\presets\Modelfile.4k' }
    '8k'  { return '.\Modelfile' }
    '12k' { return '.\presets\Modelfile.12k' }
    '16k' { return '.\presets\Modelfile.16k' }
  }
}


Pronto: o make.ps1 passa a reconhecer o novo preset.

3) Como selecionar no dia-a-dia

Perfil rápido (chat curto): crie e use o modelo “fast”

# dentro da pasta do projeto
.\make.ps1 recreate -Preset 4k -Name nemo-fast
.\make.ps1 run -Name nemo-fast


Perfil padrão (8k):

.\make.ps1 create -Name nemo-12b-local -File .\Modelfile
.\make.ps1 run -Name nemo-12b-local


Troca “on the fly” (uma sessão específica) sem recriar modelo:

# limita a resposta a 160 tokens e segue rápido
curl http://localhost:11434/api/generate -H "content-type: application/json" -d @- << JSON
{
  "model": "nemo-fast",
  "prompt": "Explique em 3–4 frases: por que o céu é azul?",
  "stream": false,
  "options": { "num_predict": 160 }
}
JSON


Para medir e comparar:

.\make.ps1 bench -Name nemo-fast -Tokens 256
.\make.ps1 bench -Name nemo-12b-local -Tokens 256

4) Dicas rápidas de uso

Se aparecer OOM ou cair tokens/s, use o nemo-fast (4k) ou reduza num_predict na chamada.

Quer respostas ainda mais curtas? Ajuste PARAMETER num_predict 160 no preset 4k, ou passe options.num_predict por requisição.

Se, em algum caso, você precisar de resposta longa, rode com o perfil 8k (ou crie um 12k) só pra aquela conversa.