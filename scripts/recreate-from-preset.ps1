Param(
  [ValidateSet("8k","12k","16k","4k")]
  [string]$Preset = "12k",
  [string]$Name = ""
)

# Resolve caminhos relativos à raiz do projeto
$projectRoot = Split-Path -Parent $PSScriptRoot

$map = @{
  "4k"  = Join-Path $projectRoot "presets\Modelfile.4k"
  "8k"  = Join-Path $projectRoot "Modelfile"
  "12k" = Join-Path $projectRoot "presets\Modelfile.12k"
  "16k" = Join-Path $projectRoot "presets\Modelfile.16k"
}

$mf = $map[$Preset]
if (-not (Test-Path $mf)) { Write-Error "Preset '$Preset' não encontrado em '$mf'."; exit 1 }

if ([string]::IsNullOrWhiteSpace($Name)) {
  $Name = "nemo-12b-$Preset"
}

Write-Host "Criando modelo '$Name' do preset '$Preset'..."
& "$PSScriptRoot\create.ps1" -Name $Name -File $mf

