#Requires -Version 5.1
<#
.SYNOPSIS
    Console Corporativo Field Service N2 - foresea.ps1
.DESCRIPTION
    Console interativo de suporte Field Service N2 (Foresea) para execucao
    padronizada de modulos de diagnostico, correcao e configuracao de estacoes,
    com suporte a execucao local e remota (GitHub / Azure Repos) e catalogo
    categorizado e escalavel de servicos.
#>

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

# ==============================================================================
# 1. CONFIGURACAO DO REPOSITORIO E CATALOGO DE MODULOS
# ==============================================================================
# Ajuste $BaseRepoUrl para o endpoint RAW do Azure Repos quando concluir a migracao
$BaseRepoUrl = "https://raw.githubusercontent.com/magalrj/Foresea/main/scripts"

$ModulosForesea = @(
    [PSCustomObject]@{
        Id          = '1'
        Categoria   = "ACESSO EXTERNO"
        Nome        = "Instalação da AVD"
        Arquivo     = "avd.ps1"
        RequerAdmin = $false
        Descricao   = "Configuracao de acesso e atalhos para ambiente virtual / RemoteApp"
    }
    [PSCustomObject]@{
        Id          = '2'
        Categoria   = "REDE E CONECTIVIDADE"
        Nome        = "Reparo de Rede Wi-Fi (Admin)"
        Arquivo     = "reparo_rede.ps1"
        RequerAdmin = $true
        Descricao   = "Diagnostico de adaptadores/DNS, reset de pilha e ajuste LSA"
    }
    [PSCustomObject]@{
        Id          = '3'
        Categoria   = "MANUTENCAO E DESEMPENHO"
        Nome        = "Limpeza de Temporarios e Cache"
        Arquivo     = "limpeza.ps1"
        RequerAdmin = $false
        Descricao   = "Limpeza de perfil, navegadores/Teams e pastas do sistema (se Admin)"
    }
    [PSCustomObject]@{
        Id          = '4'
        Categoria   = "MANUTENCAO E DESEMPENHO"
        Nome        = "Ajuste de Desempenho e Energia (Admin)"
        Arquivo     = "desempenho.ps1"
        RequerAdmin = $false
        Descricao   = "Otimizacao de plano de energia e ajustes de desempenho da estacao"
    }
    [PSCustomObject]@{
        Id          = '5'
        Categoria   = "PERIFERICOS E INTERFACE"
        Nome        = 'Lenovo T14 - Correcao Teclado Tecla "?" (ABNT2) (Admin)'
        Arquivo     = "correcao_teclado.ps1"
        RequerAdmin = $false
        Descricao   = "Forca layout ABNT2 (0416:00010416) e orienta padrao Lenovo"
    }
    [PSCustomObject]@{
        Id          = '6'
        Categoria   = "Visual | Letras Descaracterizadas (Web)"
        Nome        = "Correcao de Quadrados / Fontes no Login (Admin)"
        Arquivo     = "Fix-LoginQuadrados.ps1"
        RequerAdmin = $true
        Descricao   = "Corrige falhas visuais de caracteres/fontes na tela de logon"
    }
    [PSCustomObject]@{
        Id          = '7'
        Categoria   = "INTUNE E SEGURANCA (BITLOCKER)"
        Nome        = "Intune - Forçar Sync BitLocker"
        Arquivo     = "intune_sync_bitlocker.ps1"
        RequerAdmin = $true
        Descricao   = "Forca sincronizacao MDM/Intune e escrow/status das chaves do BitLocker"
    }
)

# ==============================================================================
# 2. FUNCOES DE SESSAO, CAMINHO E EXECUCAO DE MODULOS
# ==============================================================================
function Test-ForeseaIsAdmin {
    $Identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $Principal = New-Object Security.Principal.WindowsPrincipal($Identity)
    return $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-ForeseaBaseDirectory {
    if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        return $PSScriptRoot
    }
    if (-not [string]::IsNullOrWhiteSpace($PSCommandPath)) {
        return (Split-Path -Parent -Path $PSCommandPath)
    }
    return $null
}

function Get-ForeseaModuleLocalPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptName
    )

    $BaseDir = Get-ForeseaBaseDirectory
    if ([string]::IsNullOrWhiteSpace($BaseDir)) {
        return $null
    }

    return [System.IO.Path]::Combine($BaseDir, "scripts", $ScriptName)
}

function Show-ForeseaExecutionBanner {
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$Modulo,
        [Parameter(Mandatory = $true)]
        [string]$ModoOrigem,
        [Parameter(Mandatory = $true)]
        [string]$DetalheOrigem
    )

    Write-Host ""
    Write-Host "================================================================================" -ForegroundColor DarkCyan
    Write-Host (" EXECUTANDO : {0}" -f $Modulo.Nome) -ForegroundColor White
    Write-Host (" CATEGORIA  : {0}  |  MODULO: {1}" -f $Modulo.Categoria, $Modulo.Arquivo) -ForegroundColor Gray
    Write-Host (" ORIGEM     : [{0}] {1}" -f $ModoOrigem, $DetalheOrigem) -ForegroundColor Cyan
    Write-Host "================================================================================" -ForegroundColor DarkCyan
}

function Invoke-ForeseaModule {
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$Modulo,
        [Parameter(Mandatory = $true)]
        [bool]$IsAdmin
    )

    if ($Modulo.RequerAdmin -and -not $IsAdmin) {
        Write-Host ""
        Write-Host "================================================================================" -ForegroundColor Yellow
        Write-Host "  ACESSO RESTRITO - ELEVACA0 NECESSARIA" -ForegroundColor Yellow
        Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkYellow
        Write-Host ("  O modulo '{0}' exige sessao executada como ADMINISTRADOR." -f $Modulo.Nome) -ForegroundColor White
        Write-Host "  Abra o PowerShell como Administrador e execute o painel novamente." -ForegroundColor Gray
        Write-Host "================================================================================" -ForegroundColor Yellow
        Read-Host "`nPressione ENTER para retornar ao menu"
        return
    }

    $LocalPath = Get-ForeseaModuleLocalPath -ScriptName$Modulo.Arquivo
    if (-not [string]::IsNullOrWhiteSpace($LocalPath) -and (Test-Path -LiteralPath$LocalPath)) {
        Show-ForeseaExecutionBanner -Modulo $Modulo -ModoOrigem "LOCAL" -DetalheOrigem $LocalPath
        & $LocalPath
        return
    }

    $RemoteUrl = "$BaseRepoUrl/$($Modulo.Arquivo)"
    try {
        Show-ForeseaExecutionBanner -Modulo $Modulo -ModoOrigem "REMOTO" -DetalheOrigem $RemoteUrl
        $Code = Invoke-RestMethod -Uri$RemoteUrl -Method Get -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($Code)) {
            throw "O conteudo retornado para '$($Modulo.Arquivo)' esta vazio."
        }
        Invoke-
