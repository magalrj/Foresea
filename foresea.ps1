#Requires -Version 5.1
<#
.SYNOPSIS
    Painel Corporativo Field Service N2 - foresea.ps1
.DESCRIPTION
    Console interativo de suporte Field Service N2 (Foresea) para execucao
    padronizada de modulos de diagnostico, correcao e configuracao de estacoes,
    com suporte a execucao local e remota (GitHub / Azure Repos) e catalogo
    escalavel de servicos.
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
        Id           = '1'
        Categoria    = "Rede e Conectividade"
        Nome         = "Reparo de Rede Wi-Fi (Requer Admin)"
        Arquivo      = "reparo_rede.ps1"
        RequerAdmin  = $true
        Descricao    = "Diagnostico de adaptadores/DNS, reset de pilha e ajuste LSA"
    }
    [PSCustomObject]@{
        Id           = '2'
        Categoria    = "Manutencao e Desempenho"
        Nome         = "Limpeza de Temporarios e Cache"
        Arquivo      = "limpeza.ps1"
        RequerAdmin  = $false
        Descricao    = "Limpeza de perfil, navegadores/Teams e pastas do sistema (se Admin)"
    }
    [PSCustomObject]@{
        Id           = '3'
        Categoria    = "Manutencao e Desempenho"
        Nome         = "Ajuste de Desempenho e Energia (Requer Admin)"
        Arquivo      = "desempenho.ps1"
        RequerAdmin  = $false
        Descricao    = "Otimizacao de plano de energia e ajustes de desempenho da estacao"
    }
    [PSCustomObject]@{
        Id           = '4'
        Categoria    = "Acesso Remoto e VDI"
        Nome         = "Configuracao AVD / RemoteApp"
        Arquivo      = "avd.ps1"
        RequerAdmin  = $false
        Descricao    = "Configuracao de acesso e atalhos para ambiente virtual / RemoteApp"
    }
    [PSCustomObject]@{
        Id           = '5'
        Categoria    = "Perifericos e Interface"
        Nome         = 'Correcao Teclado Tecla "?" (ABNT2) (Requer Admin)'
        Arquivo      = "correcao_teclado.ps1"
        RequerAdmin  = $false
        Descricao    = "Forca layout ABNT2 (0416:00010416) e orienta padrao Lenovo"
    }
    [PSCustomObject]@{
        Id           = '6'
        Categoria    = "Perifericos e Interface"
        Nome         = "Correcao de Quadrados / Fontes no Login (Requer Admin)"
        Arquivo      = "Fix-LoginQuadrados.ps1"
        RequerAdmin  = $true
        Descricao    = "Corrige falhas visuais de caracteres/fontes na tela de logon"
    }
    [PSCustomObject]@{
        Id           = '7'
        Categoria    = "Intune e Seguranca (BitLocker)"
        Nome         = "Intune - Forçar Sync BitLocker"
        Arquivo      = "intune_sync_bitlocker.ps1"
        RequerAdmin  = $true
        Descricao    = "Forca sincronizacao MDM/Intune e escrow/status das chaves do BitLocker"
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
        [PSCustomObject]$Modulo,
        [Parameter(Mandatory = $true)]
        [bool]$IsAdmin
    )

    if ($Modulo.RequerAdmin -and -not $IsAdmin) {
        Write-Host "`n[AVISO] O modulo '$($Modulo.Nome)' requer sessao executada como ADMINISTRADOR." -ForegroundColor Yellow
        Write-Host "Abra o PowerShell como Administrador para executar este modulo com seguranca." -ForegroundColor Gray
        Read-Host "`nPressione ENTER para voltar ao menu"
        return
    }

    $LocalPath = Get-ForeseaModuleLocalPath -ScriptName $Modulo.Arquivo
    if (-not [string]::IsNullOrWhiteSpace($LocalPath) -and (Test-Path -LiteralPath $LocalPath)) {
        Write-Host "`n[MODULO LOCAL] Executando '$($Modulo.Arquivo)'..." -ForegroundColor Cyan
        & $LocalPath
        return
    }

    $RemoteUrl = "$BaseRepoUrl/$($Modulo.Arquivo)"
    try {
        Write-Host "`n[MODULO REMOTO] Carregando '$($Modulo.Arquivo)'..." -ForegroundColor Cyan
        $Code = Invoke-RestMethod -Uri $RemoteUrl -Method Get -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($Code)) {
            throw "O conteudo retornado para '$($Modulo.Arquivo)' esta vazio."
        }
        Invoke-Expression $Code
    }
    catch {
        Write-Host "[ERRO] Falha ao carregar '$($Modulo.Arquivo)': $($_.Exception.Message)" -ForegroundColor Red
        Read-Host "`nPressione ENTER para voltar ao menu"
    }
}

# ==============================================================================
# 3. RENDERIZACAO DO PAINEL E LOOP PRINCIPAL
# ==============================================================================
function Show-ForeseaHeader {
    param(
        [Parameter(Mandatory = $true)]
        [bool]$IsAdmin
    )

    $SessaoLabel = if ($IsAdmin) { "ADMINISTRADOR (Elevado)" } else { "USUARIO PADRAO" }
    $SessaoCor   = if ($IsAdmin) { "Green" } else { "Yellow" }
    $OrigemLabel = if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) { "Repositorio Local" } else { "Remoto (Memoria)" }

    Write-Host "==========================================================================" -ForegroundColor DarkCyan
    Write-Host "               FORESEA | FIELD SERVICE N2 - CONSOLE DE SUPORTE            " -ForegroundColor White
    Write-Host "==========================================================================" -ForegroundColor DarkCyan
    Write-Host (" Estacao : {0,-22} Usuario : {1}" -f $env:COMPUTERNAME, "$env:USERDOMAIN\$env:USERNAME") -ForegroundColor Gray
    Write-Host -NoNewline " Sessao  : " -ForegroundColor Gray
    Write-Host -NoNewline ("{0,-22} " -f $SessaoLabel) -ForegroundColor $SessaoCor
    Write-Host ("Origem  : {0}" -f $OrigemLabel) -ForegroundColor Gray
    Write-Host "--------------------------------------------------------------------------" -ForegroundColor DarkCyan
    Write-Host " ID   SERVICO / MODULO                                    CONTEXTO" -ForegroundColor Cyan
    Write-Host "--------------------------------------------------------------------------" -ForegroundColor DarkCyan
}

function Show-ForeseaMenu {
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject[]]$Modulos
    )

    $CategoriasVistas = New-Object System.Collections.Generic.HashSet[string]

    foreach ($Modulo in $Modulos) {
        $CatAtual = if ([string]::IsNullOrWhiteSpace($Modulo.Categoria)) { "Geral" } else { $Modulo.Categoria }
        if ($CategoriasVistas.Add($CatAtual)) {
            Write-Host (" -- {0} --" -f $CatAtual) -ForegroundColor Cyan
        }

        $TagContexto = if ($Modulo.RequerAdmin) { "[Requer Admin]" } else { "[Padrao/Admin]" }
        $CorContexto = if ($Modulo.RequerAdmin) { "Yellow" } else { "DarkGray" }

        Write-Host -NoNewline (" [{0}]  {1,-50} " -f $Modulo.Id, $Modulo.Nome) -ForegroundColor White
        Write-Host $TagContexto -ForegroundColor $CorContexto
    }

    Write-Host "--------------------------------------------------------------------------" -ForegroundColor DarkCyan
    Write-Host " [0]  Sair do console" -ForegroundColor Yellow
    Write-Host "==========================================================================" -ForegroundColor DarkCyan
}

do {
    Clear-Host
    $IsAdmin = Test-ForeseaIsAdmin

    Show-ForeseaHeader -IsAdmin $IsAdmin
    Show-ForeseaMenu   -Modulos $ModulosForesea

    $Opcao = (Read-Host "`nDigite o ID do servico desejado").Trim()

    if ($Opcao -eq '0') {
        Write-Host "`nEncerrando console Field Service N2..." -ForegroundColor Cyan
        break
    }

    $ModuloSelecionado = $ModulosForesea | Where-Object { $_.Id -eq $Opcao } | Select-Object -First 1

    if ($null -ne $ModuloSelecionado) {
        Invoke-ForeseaModule -Modulo $ModuloSelecionado -IsAdmin $IsAdmin
    }
    else {
        Write-Host "`n[AVISO] Opcao '$Opcao' invalida. Selecione um ID listado no menu." -ForegroundColor Red
        Start-Sleep -Seconds 1
    }
} while ($true)
