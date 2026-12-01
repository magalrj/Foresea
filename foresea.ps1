param([string]$Acao)

# Solicita elevacao de Administrador automaticamente
if (!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"& ([scriptblock]::Create((irm 'https://githubusercontent.com'))) '$Acao'`"" -Verb RunAs
    exit
}

$BaseUrl = "https://githubusercontent.com"

# Se nao passar nenhum parametro, exibe o menu
if ([string]::IsNullOrWhiteSpace($Acao)) {
    Clear-Host
    Write-Host "=== TI FORESEA N2 - PAINEL DE CORRECOES ===" -ForegroundColor Cyan
    Write-Host " Reparo de Rede Wi-Fi"
    Write-Host " Limpeza Alta Performance"
    Write-Host " Ajuste de Desempenho"
    Write-Host " Instalacao de AVD"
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
    Write-Host "Comando '$Acao' nao encontrado no repositorio." -ForegroundColor Red
    Start-Sleep -Seconds 3
}

