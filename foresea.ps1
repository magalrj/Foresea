#Requires -Version 5.1
<#
.SYNOPSIS
    Console Principal de Suporte TI Foresea N2 - foresea.ps1
.DESCRIPTION
    O QUE ESTE CODIGO FAZ:
    1. Exibe o menu interativo da suite Foresea organizado por categorias e
       modulos (localmente ou via repositorio magalrj/Foresea no GitHub).
    2. Valida privilegios de Administrador para os modulos marcados com (Admin)
       e executa o modulo escolhido exibindo sua finalidade.
    3. Permite sair ou retornar ao menu com seguranca apos cada execucao.

    O QUE ESTE CODIGO NAO FAZ:
    1. Nao altera politicas de GPO no Active Directory nem modifica regras de
       rede/firewall corporativas no servidor.
    2. Nao substitui permissao administrativa local quando uma operacao exige
       elevacao de privilegio.
#>

$ErrorActionPreference = 'Continue'

$RepoBaseUrl = "https://raw.githubusercontent.com/magalrj/Foresea/main/scripts"
$LocalBaseDir = Join-Path -Path $PSScriptRoot -ChildPath "scripts"

function Test-ForeseaIsAdmin {
    $Identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $Principal = New-Object Security.Principal.WindowsPrincipal($Identity)
    return $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-ForeseaModulo {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$Nome,
        [Parameter(Mandatory = $true)][string]$Categoria,
        [Parameter(Mandatory = $true)][string]$Arquivo,
        [Parameter(Mandatory = $true)][string]$Descricao,
        [Parameter(Mandatory = $true)][bool]$RequerAdmin
    )

    Clear-Host
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host " EXECUTANDO : $Nome" -ForegroundColor White
    Write-Host " CATEGORIA  : $Categoria | MODULO: $Arquivo" -ForegroundColor Gray
    Write-Host " DESCRICAO  : $Descricao" -ForegroundColor DarkGray
    Write-Host "================================================================================" -ForegroundColor Cyan

    if ($RequerAdmin -and -not (Test-ForeseaIsAdmin)) {
        Write-Warning "Este modulo exige sessao do PowerShell executada como Administrador."
        Read-Host "`nPressione ENTER para voltar ao menu principal"
        return
    }

    $CaminhoLocal = Join-Path -Path $LocalBaseDir -ChildPath $Arquivo
    $UrlRemota    = "$RepoBaseUrl/$Arquivo"

    try {
        if (Test-Path -LiteralPath $CaminhoLocal) {
            Write-Host " ORIGEM     : [LOCAL] $CaminhoLocal`n" -ForegroundColor Green
            & $CaminhoLocal
        }
        else {
            Write-Host " ORIGEM     : [REMOTO] $UrlRemota`n" -ForegroundColor Yellow
            $ScriptRemoto = Invoke-RestMethod -Uri $UrlRemota -UseBasicParsing -ErrorAction Stop
            $BlocoScript  = [scriptblock]::Create($ScriptRemoto)
            & $BlocoScript
        }
    }
    catch {
        Write-Host ""
        Write-Host "[ERRO] Falha ao carregar '$Arquivo': $($_.Exception.Message)" -ForegroundColor Red
    }

    Read-Host "`nPressione ENTER para retornar ao menu principal"
}

$Modulos = @(
    @{ Id = "1";  Nome = "Acesso Externo (Admin)";              Categoria = "ACESSO EXTERNO";   Arquivo = "acesso_externo.ps1";          Descricao = "Verifica e prepara recursos e servicos de acesso remoto/externo na estacao.";                 RequerAdmin = $true  }
    @{ Id = "2";  Nome = "Diagnostico e Rede (Admin)";         Categoria = "REDE";             Arquivo = "rede_diagnostico.ps1";        Descricao = "Diagnostica conectividade, DNS, IP e rotas de rede da estacao.";                             RequerAdmin = $true  }
    @{ Id = "3";  Nome = "Otimizacao OneDrive (Admin)";        Categoria = "MANUTENCAO";       Arquivo = "Otimizar-OneDrive.ps1";       Descricao = "Analisa status de arquivos do OneDrive, exibe progresso e permite limpeza confirmada.";        RequerAdmin = $true  }
    @{ Id = "4";  Nome = "Manutencao da Estacao (Admin)";      Categoria = "MANUTENCAO";       Arquivo = "manutencao_estacao.ps1";      Descricao = "Executa rotinas de limpeza e verificacao de saude operacional do Windows.";                   RequerAdmin = $true  }
    @{ Id = "5";  Nome = "Perifericos e Conferencia";          Categoria = "PERIFERICOS";      Arquivo = "perifericos_conferencia.ps1"; Descricao = "Verifica dispositivos de audio, video e perifericos conectados na estacao.";                   RequerAdmin = $false }
    @{ Id = "6";  Nome = "Ajustes Visuais e Sessao";           Categoria = "VISUAL";           Arquivo = "ajustes_visuais.ps1";         Descricao = "Aplica ou consulta ajustes visuais e de exibicao da interface do Windows.";                   RequerAdmin = $false }
    @{ Id = "7";  Nome = "Intune Sync e BitLocker (Admin)";    Categoria = "SYNC DE SERVIÇOS"; Arquivo = "intune_sync_bitlocker.ps1";   Descricao = "Reinicia o servico IME, envia escrow da chave BitLocker e dispara sincronizacao MDM.";          RequerAdmin = $true  }
    @{ Id = "8";  Nome = "Sync GPO & REDE (Admin)";            Categoria = "SYNC DE SERVIÇOS"; Arquivo = "atualizar_gpo_rede.ps1";      Descricao = "Verifica edicao/versao do Windows, forca gpupdate /force, atualiza DNS e dispara Windows Update."; RequerAdmin = $true }
    @{ Id = "9";  Nome = "Exportadores de Certificados (Admin)"; Categoria = "EXPORTADORES";   Arquivo = "exportar_certificados.ps1";   Descricao = "Exporta certificados da estacao para backup ou migracao padronizada.";                        RequerAdmin = $true  }
    @{ Id = "10"; Nome = "Importadores de Certificados (Admin)"; Categoria = "IMPORTADORES";   Arquivo = "importar_certificados.ps1";   Descricao = "Importa certificados nos repositorios correspondentes da estacao.";                            RequerAdmin = $true  }
)

do {
    Clear-Host
    $StatusAdmin = if (Test-ForeseaIsAdmin) { "ADMINISTRADOR" } else { "USUARIO PADRAO" }
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "                SUITE DE SUPORTE TI FORESEA N2 - MENU PRINCIPAL                 " -ForegroundColor White
    Write-Host " Estacao: $env:COMPUTERNAME | Usuario: $env:USERNAME | Modo: $StatusAdmin" -ForegroundColor Gray
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host " O que faz: executa os 10 modulos da suite por categoria (local ou GitHub)." -ForegroundColor Gray
    Write-Host " O que nao faz: nao altera GPOs no servidor AD nem concede privilégio Admin sozinho." -ForegroundColor DarkGray
    Write-Host "--------------------------------------------------------------------------------" -ForegroundColor Cyan

    foreach ($m in $Modulos) {
        Write-Host (" [{0,2}] {1,-38} | {2}" -f $m.Id, $m.Nome, $m.Categoria) -ForegroundColor White
    }

    Write-Host "--------------------------------------------------------------------------------" -ForegroundColor Cyan
    Write-Host " [ 0] Sair do menu" -ForegroundColor Yellow
    Write-Host ""

    $Opcao = (Read-Host "Escolha o numero do modulo desejado").Trim()

    if ($Opcao -eq "0") {
        Write-Host "`nEncerrando o console Foresea. Ate logo!" -ForegroundColor Green
        break
    }

    $Selecionado = $Modulos | Where-Object { $_.Id -eq $Opcao } | Select-Object -First 1
    if ($null -ne $Selecionado) {
        Invoke-ForeseaModulo `
            -Id $Selecionado.Id `
            -Nome $Selecionado.Nome `
            -Categoria $Selecionado.Categoria `
            -Arquivo $Selecionado.Arquivo `
            -Descricao $Selecionado.Descricao `
            -RequerAdmin $Selecionado.RequerAdmin
    }
    else {
        Write-Warning "Opcao '$Opcao' invalida. Selecione um numero de 0 a 10."
        Start-Sleep -Seconds 1
    }
} while ($true)
