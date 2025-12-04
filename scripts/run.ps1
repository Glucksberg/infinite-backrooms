Param(
  [string]$Name = "nemo-12b-local"
)
Write-Host "Executando '$Name'..."
ollama run $Name

