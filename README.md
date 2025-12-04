# Mistral NeMo 12B — projeto local (Ollama)

Este projeto versiona **Modelfiles** e **scripts** para criar/rodar o Mistral NeMo 12B no **Ollama (Windows)**.

## Pré-requisitos
- Ollama instalado no Windows (app oficial).
- GPU NVIDIA (RTX 3080 Ti 12 GB recomendada).
- (Opcional) `nvidia-smi` disponível no PATH para checar VRAM.

## Primeiro uso

### 1) (Opcional) Baixar o modelo base
Você pode simplesmente pular este passo e deixar o `ollama create` baixar o `FROM` sozinho.

```powershell
ollama pull mistral-nemo:12b
```

### 2) Criar o modelo local (preset padrão 8k)

```powershell
pwsh -File .\scripts\create.ps1 -Name nemo-12b-local -File .\Modelfile
```

Ou usando o script principal:

```powershell
.\make.ps1 create -Name nemo-12b-local -File .\Modelfile
```

### 3) Rodar

```powershell
pwsh -File .\scripts\run.ps1 -Name nemo-12b-local
```

Ou:

```powershell
.\make.ps1 run -Name nemo-12b-local
```

### 4) Ver parâmetros/snapshot

```powershell
pwsh -File .\scripts\show.ps1 -Name nemo-12b-local
```

Ou:

```powershell
.\make.ps1 show -Name nemo-12b-local
```

## Presets de contexto
- `Modelfile` (8k) — **seguro** para 12 GB VRAM.
- `presets/Modelfile.4k` — **FAST** para chat curto e rápido.
- `presets/Modelfile.12k` — usa mais VRAM; teste.
- `presets/Modelfile.16k` — pode estourar VRAM; use com cautela.

Crie um modelo a partir de um preset:

```powershell
pwsh -File .\scripts\recreate-from-preset.ps1 -Preset 12k -Name nemo-12b-12k
```

Ou usando o script principal:

```powershell
.\make.ps1 recreate -Preset 12k -Name nemo-12b-12k
```

## Script principal (make.ps1)

O script `make.ps1` centraliza todas as operações:

### Comandos disponíveis

- `pull` - Baixa o modelo base do Ollama
- `create` - Cria um modelo a partir de um Modelfile
- `run` - Executa o modelo interativamente
- `show` - Mostra informações do modelo
- `list` - Lista todos os modelos locais
- `recreate` - Cria modelo a partir de um preset (4k, 8k, 12k, 16k)
- `mem` - Verifica uso de VRAM (requer nvidia-smi)
- `bench` - Executa benchmark de performance
- `help` - Mostra ajuda (padrão)

### Exemplos de uso

```powershell
# Baixar modelo base
.\make.ps1 pull

# Criar modelo padrão (8k)
.\make.ps1 create -Name nemo-12b-local

# Criar modelo rápido (4k)
.\make.ps1 recreate -Preset 4k -Name nemo-fast

# Rodar modelo
.\make.ps1 run -Name nemo-12b-local

# Verificar VRAM
.\make.ps1 mem

# Benchmark padrão (3 repetições, 256 tokens)
.\make.ps1 bench -Name nemo-12b-local

# Benchmark customizado
.\make.ps1 bench -Name nemo-fast -Tokens 512 -Repeat 5 -Prompt "Resuma a história do Brasil em 10 frases."

# Listar modelos
.\make.ps1 list
```

## Dicas de estabilidade e performance
- Se ocorrer **OOM** ou travar ao gerar, reduza `num_ctx`.
- `num_gpu 999` pede offload máximo à GPU; o Ollama limita ao que couber.
- Após o **primeiro download**, o uso é **offline** (o Ollama não envia prompts para a internet).
- Para guardar os modelos em outro disco (SSD rápido), defina a variável de ambiente:
  - Sessão atual:
    ```powershell
    $env:OLLAMA_MODELS = "D:\ollama-models"
    ```
  - Permanente (novo terminal):
    ```powershell
    setx OLLAMA_MODELS "D:\ollama-models"
    ```
  Depois, feche e reabra o Ollama/app/terminal para valer.

## Comandos úteis

```powershell
ollama list # lista modelos locais
ollama show mistral-nemo:12b
ollama show nemo-12b-local
```

## Troubleshooting
- **Baixo throughput / lentidão**: verifique se o modelo está na GPU (VRAM ocupada em `nvidia-smi`). Reduza `num_ctx`.
- **Falha ao criar**: rode `ollama pull mistral-nemo:12b` e repita `create`.
- **Conflito de nomes**: use `-Name` diferente para manter variações (ex.: `nemo-12b-12k`).
- **OOM (Out of Memory)**: use o preset 4k ou reduza `num_predict` nas chamadas.

## Perfis recomendados

### Chat rápido e curto
```powershell
.\make.ps1 recreate -Preset 4k -Name nemo-fast
.\make.ps1 run -Name nemo-fast
```

### Uso geral (padrão)
```powershell
.\make.ps1 create -Name nemo-12b-local -File .\Modelfile
.\make.ps1 run -Name nemo-12b-local
```

### Comparar performance
```powershell
.\make.ps1 bench -Name nemo-fast -Tokens 256
.\make.ps1 bench -Name nemo-12b-local -Tokens 256
```

