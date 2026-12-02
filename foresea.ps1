#Requires -Version 5.1
<#
.SYNOPSIS
    Painel Central de Suporte Field Service N2 - foresea.ps1
.DESCRIPTION
    Menu interativo para execucao padronizada dos modulos de suporte TI Foresea N2:
    [1] Reparo de Rede Wi-Fi (Requer Admin)
    [2] Limpeza de Temporarios e Cache
    [3] Ajuste de Desempenho e Energia
    [4] Configuracao AVD / RemoteApp
    [5] Correcao Teclado Tecla "?" (ABNT2)
    [6] Correcao de Fontes / Quadrados na Tela de Login
#>

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

# Base URL do repositorio (altere para o endpoint do Azure Repos quando migrar)
$BaseRepoUrl = "https://raw.githubusercontent.com/magalrj/Foresea/main/scripts"

function Get-ForeseaModuleLocalPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptName
    )

    $BaseDir = $PSScriptRoot
    if ([string]::IsNullOrWhiteSpace($BaseDir) -and -not [string]::IsNullOrWhiteSpace($PSCommandPath)) {
        $BaseDir = Split-Path -Parent -Path $PSCommandPath
    }

    if ([string]::IsNullOrWhiteSpace($BaseDir)) {
        return $null
    }

    return [System.IO.Path]::Combine($BaseDir, "scripts", $ScriptName)
}

function Invoke-ForeseaModule {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptName
    )

    $LocalPath = Get-ForeseaModuleLocalPath -ScriptName $ScriptName
    if (-not [string]::IsNullOrWhiteSpace($LocalPath) -and (Test-Path -LiteralPath $LocalPath)) {
        Write-Host "`nExecutando modulo local '$ScriptName'..." -ForegroundColor Cyan
        & $LocalPath
        return
    }

    $RemoteUrl = "$BaseRepoUrl/$ScriptName"
    try {
        Write-Host "`nCarregando modulo '$ScriptName'..." -ForegroundColor Cyan
        $Code = Invoke-RestMethod -Uri $RemoteUrl -Method Get -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($Code)) {
            throw "O conteudo retornado para '$ScriptName' esta vazio."
        }
        Invoke-Expression $Code
    }
    catch {
        Write-Host "[ERRO] Falha ao carregar '$ScriptName': $($_.Exception.Message)" -ForegroundColor Red
        Read-Host "`nPressione ENTER para voltar ao menu"
    }
}

do {
    Clear-Host
    $IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $SessaoTexto = if ($IsAdmin) { "ADMINISTRADOR" } else { "USUARIO PADRAO" }

    Write-Host "==========================================================" -ForegroundColor Cyan
    Write-Host "            TI FORESEA N2 - PAINEL DE SUPORTE             " -ForegroundColor White
    Write-Host "==========================================================" -ForegroundColor Cyan
    Write-Host " Estacao : $env:COMPUTERNAME | Usuario: $env:USERNAME" -ForegroundColor Gray
    Write-Host " Sessao  : $SessaoTexto" -ForegroundColor Gray
    Write-Host "----------------------------------------------------------" -ForegroundColor Cyan
    Write-Host " [1] Reparo de Rede Wi-Fi (Requer Admin)" -ForegroundColor White
    Write-Host " [2] Limpeza de Temporarios e Cache" -ForegroundColor White
    Write-Host " [3] Ajuste de Desempenho e Energia" -ForegroundColor White
    Write-Host " [4] Configuracao AVD / RemoteApp" -ForegroundColor White
    Write-Host " [5] Correcao Teclado Tecla `"?`" | Lenovo T14 (ABNT2) (Requer Admin)" -ForegroundColor White
    Write-Host " [6] Correcao de Fontes / Quadrados na Tela de Login" -ForegroundColor White
    Write-Host " [0] Sair" -ForegroundColor Yellow
    Write-Host "==========================================================" -ForegroundColor Cyan

    $Opcao = Read-Host "`nEscolha uma opcao"

    switch ($Opcao) {
        '1' { Invoke-ForeseaModule -ScriptName "reparo_rede.ps1" }
        '2' { Invoke-ForeseaModule -ScriptName "limpeza.ps1" }
        '3' { Invoke-ForeseaModule -ScriptName "desempenho.ps1" }
        '4' { Invoke-ForeseaModule -ScriptName "avd.ps1" }
        '5' { Invoke-ForeseaModule -ScriptName "correcao_teclado.ps1" }
        '6' { Invoke-ForeseaModule -ScriptName "Fix-LoginQuadrados.ps1" }
        '0' { Write-Host "Encerrando painel TI Foresea N2..." -ForegroundColor Cyan }
        default {
            Write-Host "Opcao invalida. Tente novamente." -ForegroundColor Red
            Start-Sleep -Seconds 1
        }
    }
} while ($Opcao -ne '0')
