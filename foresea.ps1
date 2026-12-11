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
        Categoria   = "MANUTENCAO E DESEMPENHO"
        Nome        = "Otimização OneDrive (Admin)"
        Arquivo     = "Otimizar-OneDrive.ps1"
        RequerAdmin = $true
        Descricao   = "Otimizacao e manutencao da sincronizacao e cache do OneDrive"
    }
    [PSCustomObject]@{
        Id          = '6'
        Categoria   = "PERIFERICOS E INTERFACE"
        Nome        = 'Lenovo T14 - Correcao Teclado Tecla "?" (ABNT2) (Admin)'
        Arquivo     = "correcao_teclado.ps1"
        RequerAdmin = $false
        Descricao   = "Forca layout ABNT2 (0416:00010416) e orienta padrao Lenovo"
    }
    [PSCustomObject]@{
        Id          = '7'
        Categoria   = "Visual | Letras Descaracterizadas (Web)"
        Nome        = "Correcao de Quadrados / Fontes no Login (Admin)"
        Arquivo     = "Fix-LoginQuadrados.ps1"
        RequerAdmin = $true
        Descricao   = "Corrige falhas visuais de caracteres/fontes na tela de logon"
    }
    [PSCustomObject]@{
        Id          = '8'
        Categoria   = "INTUNE E SEGURANCA (BITLOCKER)"
        Nome        = "Intune - Forçar Sync BitLocker"
        Arquivo     = "intune_sync_bitlocker.ps1"
        RequerAdmin = $true
        Descricao   = "Forca sincronizacao MDM/Intune e escrow/status das chaves do BitLocker"
    }
    [PSCustomObject]@{
        Id          = '9'
        Categoria   = "INTUNE E SEGURANCA (BITLOCKER)"
        Nome        = "SYNC GPO & REDE"
        Arquivo     = "atualizar_gpo_rede.ps1"
        RequerAdmin = $true
        Descricao   = "Verifica edicao/versao do Windows, forca gpupdate /force, atualiza DNS e dispara Windows Update"
    }
    [PSCustomObject]@{
        Id          = '10'
        Categoria   = "EXPORTADORES"
        Nome        = "Exportador de Certificados (Admin)"
        Arquivo     = "Exportar-Certificados.ps1"
        RequerAdmin = $true
        Descricao   = "Exporta certificados instalados na estacao/usuario"
    }
    [PSCustomObject]@{
        Id          = '11'
        Categoria   = "IMPORTADORES"
        Nome        = "Importador de Certificados (Admin)"
        Arquivo     = "Importar-Certificados.ps1"
        RequerAdmin = $true
        Descricao   = "Importa certificados para os repositorios da estacao/usuario"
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
        $DirComando = Split-Path -Parent -Path $PSCommandPath -ErrorAction SilentlyContinue
        if (-not [string]::IsNullOrWhiteSpace($DirComando)) {
            return $DirComando
        }
    }
    if ($PWD -and -not [string]::IsNullOrWhiteSpace($PWD.Path)) {
        return $PWD.Path
    }
    return $null
}

function Get-ForeseaModuleLocalPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptName
    )

    if ([string]::IsNullOrWhiteSpace($ScriptName)) {
        return $null
    }

    $BaseDir = Get-ForeseaBaseDirectory
    if ([string]::IsNullOrWhiteSpace($BaseDir)) {
        return $null
    }

    $PastaScripts = [System.IO.Path]::Combine($BaseDir, "scripts")
    if (-not (Test-Path -LiteralPath $PastaScripts -PathType Container -ErrorAction SilentlyContinue)) {
        return $null
    }

    return [System.IO.Path]::Combine($PastaScripts, $ScriptName)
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

    $LocalPath = Get-ForeseaModuleLocalPath -ScriptName $Modulo.Arquivo
    if (-not [string]::IsNullOrWhiteSpace($LocalPath) -and (Test-Path -LiteralPath $LocalPath -PathType Leaf -ErrorAction SilentlyContinue)) {
        Show-ForeseaExecutionBanner -Modulo $Modulo -ModoOrigem "LOCAL" -DetalheOrigem $LocalPath
        & $LocalPath
        return
    }

    $RemoteUrl = "$BaseRepoUrl/$($Modulo.Arquivo)"
    try {
        Show-ForeseaExecutionBanner -Modulo $Modulo -ModoOrigem "REMOTO" -DetalheOrigem $RemoteUrl
        $Code = Invoke-RestMethod -Uri $RemoteUrl -Method Get -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($Code)) {
            throw "O conteudo retornado para '$($Modulo.Arquivo)' esta vazio."
        }
        $ScriptBlock = [scriptblock]::Create($Code)
        & $ScriptBlock
    }
    catch {
        Write-Host "`n[ERRO] Falha ao carregar '$($Modulo.Arquivo)': $($_.Exception.Message)" -ForegroundColor Red
        Read-Host "`nPressione ENTER para retornar ao menu"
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

    $SessaoLabel = if ($IsAdmin) { "ADMINISTRADOR (ELEVADO)" } else { "USUARIO PADRAO" }
    $SessaoCor   = if ($IsAdmin) { "Green" } else { "Yellow" }
    $BaseDir     = Get-ForeseaBaseDirectory
    $OrigemLabel = if (-not [string]::IsNullOrWhiteSpace($BaseDir)) { "Repositorio Local" } else { "Remoto (Memoria)" }
    $UsuarioFmt  = if ([string]::IsNullOrWhiteSpace($env:USERDOMAIN)) { $env:USERNAME } else { "$($env:USERDOMAIN)\$($env:USERNAME)" }

    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "          FORESEA TECNOLOGIA  |  FIELD SERVICE N2 - CONSOLE OPERACIONAL         " -ForegroundColor White
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host ("  Estacao : {0,-24} Usuario : {1}" -f $env:COMPUTERNAME, $UsuarioFmt) -ForegroundColor Gray
    Write-Host -NoNewline "  Sessao  : " -ForegroundColor Gray
    Write-Host -NoNewline ("{0,-24} " -f $SessaoLabel) -ForegroundColor $SessaoCor
    Write-Host ("Modo    : {0}" -f $OrigemLabel) -ForegroundColor Gray
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host ("  {0,-4} {1,-36} {2,-24} {3}" -f "ID", "SERVICO / MODULO", "CATEGORIA", "PERMISSAO") -ForegroundColor Cyan
    Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkCyan
}

function Show-ForeseaMenu {
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject[]]$Modulos
    )

    # Menu montado diretamente a partir dos Nomes dos modulos, exibindo Categoria e Permissao
    foreach ($Modulo in $Modulos) {
        $CatAtual     = if ([string]::IsNullOrWhiteSpace($Modulo.Categoria)) { "GERAL" } else { $Modulo.Categoria }
        $TagPermissao = if ($Modulo.RequerAdmin) { "[ADMIN]" } else { "[PADRAO/ADMIN]" }
        $CorPermissao = if ($Modulo.RequerAdmin) { "Yellow" } else { "DarkGray" }

        $NomeExibido = if ($Modulo.Nome.Length -gt 36) { $Modulo.Nome.Substring(0, 33) + "..." } else { $Modulo.Nome }
        $CatExibida  = if ($CatAtual.Length -gt 24) { $CatAtual.Substring(0, 21) + "..." } else { $CatAtual }

        Write-Host -NoNewline ("   {0,-4} {1,-36} {2,-24} " -f "[$($Modulo.Id)]", $NomeExibido, $CatExibida) -ForegroundColor White
        Write-Host $TagPermissao -ForegroundColor $CorPermissao
    }

    Write-Host ""
    Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkCyan
    Write-Host ("   {0,-4} {1}" -f "[0]", "Sair do console Field Service N2") -ForegroundColor Yellow
    Write-Host "================================================================================" -ForegroundColor Cyan
}

do {
    Clear-Host
    $IsAdmin = Test-ForeseaIsAdmin

    Show-ForeseaHeader -IsAdmin $IsAdmin
    Show-ForeseaMenu   -Modulos $ModulosForesea

    $Entrada = Read-Host "`nSelecione o ID do servico"
    $Opcao   = if ($null -ne $Entrada) { $Entrada.Trim() } else { "" }

    if ($Opcao -eq '0') {
        Write-Host "`nEncerrando console Field Service N2..." -ForegroundColor Cyan
        break
    }

    $ModuloSelecionado = $ModulosForesea | Where-Object { $_.Id -eq $Opcao } | Select-Object -First 1

    if ($null -ne $ModuloSelecionado) {
        Invoke-ForeseaModule -Modulo $ModuloSelecionado -IsAdmin $IsAdmin
    }
    else {
        Write-Host "`n[AVISO] Opcao '$Opcao' invalida. Digite um ID de 1 a $($ModulosForesea.Count) ou 0 para sair." -ForegroundColor Red
        Start-Sleep -Seconds 1
    }
} while ($true)
