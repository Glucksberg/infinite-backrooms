Param(
  [string]$Name = "nemo-12b-local",
  [string]$File = "Modelfile"
)

# Resolve caminho relativo para absoluto (baseado na raiz do projeto)
if (-not ([System.IO.Path]::IsPathRooted($File))) {
  # Se o arquivo não for absoluto, tenta resolver a partir do diretório atual
  $File = (Resolve-Path $File -ErrorAction SilentlyContinue).Path
  if (-not $File) {
    # Se falhar, tenta a partir da raiz do projeto (assumindo que scripts/ está em scripts/)
    $projectRoot = Split-Path -Parent $PSScriptRoot
    $File = Join-Path $projectRoot $File
  }
}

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

