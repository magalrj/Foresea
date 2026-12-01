param([string]$Acao)

$BaseUrl = "https://raw.githubusercontent.com/magalrj/Foresea/main/scripts"
$AvdUrl  = "https://raw.githubusercontent.com/magalrj/Foresea/main/scripts/avd.ps1"

# Identifica apenas o contexto atual da sessao sem solicitar UAC
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$NivelTexto = if ($IsAdmin) { "MODO ADMINISTRADOR" } else { "MODO USUARIO PADRAO" }

# Se nao passar nenhum parametro, exibe o menu
if ([string]::IsNullOrWhiteSpace($Acao)) {
    Clear-Host
    Write-Host "=== TI FORESEA N2 - PAINEL DE CORRECOES ($NivelTexto) ===" -ForegroundColor Cyan
    Write-Host "[1] Reparo de Rede Wi-Fi (Requer Admin)"
    Write-Host "[2] Limpeza Alta Performance"
    Write-Host "[3] Ajuste de Desempenho"
    Write-Host "[4] Instalacao de AVD"
    Write-Host "[0] Sair"
    $Opcao = Read-Host "`nEscolha uma opcao"
    switch ($Opcao) {
        "1" { $Acao = "reparo_rede" }
        "2" { $Acao = "limpeza" }
        "3" { $Acao = "desempenho" }
        "4" { $Acao = "avd" }
        default { exit }
    }
}

# Define a URL de destino (rota dedicada para AVD ou padrao da pasta scripts)
$TargetUrl = if ($Acao -eq "avd") { $AvdUrl } else { "$BaseUrl/$Acao.ps1" }

# Executa o script correspondente direto da nuvem no mesmo contexto da sessao atual
try {
    irm $TargetUrl | iex
} catch {
    Write-Host "Comando '$Acao' nao encontrado no repositorio ($TargetUrl)." -ForegroundColor Red
    Start-Sleep -Seconds 3
}
