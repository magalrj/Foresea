param([string]$Acao)

# Solicita elevacao de Administrador automaticamente
if (!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/magalrj/Foresea/main/foresea.ps1'))) '$Acao'`"" -Verb RunAs
    exit
}

$BaseUrl = "https://raw.githubusercontent.com/magalrj/Foresea/main/scripts"

# Se nao passar nenhum parametro, exibe o menu
if ([string]::IsNullOrWhiteSpace($Acao)) {
    Clear-Host
    Write-Host "=== TI FORESEA N2 - PAINEL DE CORRECOES ===" -ForegroundColor Cyan
    Write-Host "[1] Reparo de Rede Wi-Fi"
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

# Executa o script correspondente direto da nuvem
try {
    irm "$BaseUrl/$Acao.ps1" | iex
} catch {
    Write-Host "Comando '$Acao' nao encontrado no repositorio ($BaseUrl/$Acao.ps1)." -ForegroundColor Red
    Start-Sleep -Seconds 3
}
