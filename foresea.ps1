#Requires -Version 5.1
<#
.SYNOPSIS
    Console Principal de Suporte TI Foresea N2 - Foresea.ps1
.DESCRIPTION
    Menu interativo da suite de suporte Foresea N2 com carregamento local ou
    remoto (repositorio magalrj/Foresea) e validacao de privilegios Admin.
#>

$ErrorActionPreference = 'Continue'

$RepoBaseUrl  = "https://raw.githubusercontent.com/magalrj/Foresea/main/scripts"
$LocalBaseDir = Join-Path -Path $PSScriptRoot -ChildPath "scripts"

function Test-ForeseaIsAdmin {
    $Identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $Principal = New-Object Security.Principal.WindowsPrincipal($Identity)
    return $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-ForeseaModulo {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$Nome,
        [Parameter(Mandatory = $true)][string]$Categoria,
        [Parameter(Mandatory = $true)][string]$Arquivo,
        [Parameter(Mandatory = $true)][bool]$RequerAdmin
    )

    Clear-Host
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "EXECUTANDO : $Nome" -ForegroundColor White
    Write-Host "CATEGORIA  : $Categoria | MODULO: $Arquivo" -ForegroundColor Gray

    if ($RequerAdmin -and -not (Test-ForeseaIsAdmin)) {
        Write-Host "================================================================================" -ForegroundColor Cyan
        Write-Warning "Este modulo exige sessao do PowerShell executada como Administrador."
        Read-Host "`nPressione ENTER para retornar ao menu"
        return
    }

    $CaminhoLocal = Join-Path -Path $LocalBaseDir -ChildPath $Arquivo
    $UrlRemota    = "$RepoBaseUrl/$Arquivo"

    try {
        if (Test-Path -LiteralPath $CaminhoLocal) {
            Write-Host "ORIGEM     : [LOCAL] $CaminhoLocal" -ForegroundColor Green
            Write-Host "================================================================================" -ForegroundColor Cyan
            & $CaminhoLocal
        }
        else {
            Write-Host "ORIGEM     : [REMOTO] $UrlRemota" -ForegroundColor Yellow
            Write-Host "================================================================================" -ForegroundColor Cyan
            $ScriptRemoto = Invoke-RestMethod -Uri $UrlRemota -UseBasicParsing -ErrorAction Stop
            $BlocoScript  = [scriptblock]::Create($ScriptRemoto)
            & $BlocoScript
        }
    }
    catch {
        Write-Host ""
        Write-Host "[ERRO] Falha ao carregar '$Arquivo': $($_.Exception.Message)" -ForegroundColor Red
    }

    Read-Host "`nPressione ENTER para retornar ao menu"
}

$Modulos = @(
    @{ Id = "1";  Nome = "Acesso Externo (Admin)";              Categoria = "ACESSO EXTERNO";                 Arquivo = "acesso_externo.ps1";          RequerAdmin = $true  }
    @{ Id = "2";  Nome = "Diagnostico e Rede (Admin)";         Categoria = "REDE E CONECTIVIDADE";           Arquivo = "rede_diagnostico.ps1";        RequerAdmin = $true  }
    @{ Id = "3";  Nome = "Otimização OneDrive (Admin)";        Categoria = "MANUTENCAO E ARMAZENAMENTO";     Arquivo = "Otimizar-OneDrive.ps1";       RequerAdmin = $true  }
    @{ Id = "4";  Nome = "Manutencao da Estacao (Admin)";      Categoria = "MANUTENCAO E ARMAZENAMENTO";     Arquivo = "manutencao_estacao.ps1";      RequerAdmin = $true  }
    @{ Id = "5";  Nome = "Perifericos e Conferencia";          Categoria = "PERIFERICOS E AUDIO/VIDEO";      Arquivo = "perifericos_conferencia.ps1"; RequerAdmin = $false }
    @{ Id = "6";  Nome = "Ajustes Visuais e Sessao";           Categoria = "INTERFACE E SESSAO";             Arquivo = "ajustes_visuais.ps1";         RequerAdmin = $false }
    @{ Id = "7";  Nome = "Atualizar GPO e Rede (Admin)";       Categoria = "REDE E CONECTIVIDADE";           Arquivo = "atualizar_gpo_rede.ps1";      RequerAdmin = $true  }
    @{ Id = "8";  Nome = "Intune - Forçar Sync BitLocker";     Categoria = "INTUNE E SEGURANCA (BITLOCKER)"; Arquivo = "intune_sync_bitlocker.ps1";   RequerAdmin = $true  }
    @{ Id = "9";  Nome = "Exportadores de Certificados (Admin)"; Categoria = "EXPORTADORES";                 Arquivo = "exportar_certificados.ps1";   RequerAdmin = $true  }
    @{ Id = "10"; Nome = "Importadores de Certificados (Admin)"; Categoria = "IMPORTADORES";                 Arquivo = "importar_certificados.ps1";   RequerAdmin = $true  }
)

do {
    Clear-Host
    $StatusAdmin = if (Test-ForeseaIsAdmin) { "ADMINISTRADOR" } else { "USUARIO PADRAO" }
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "                SUITE DE SUPORTE TI FORESEA N2 - MENU PRINCIPAL                 " -ForegroundColor White
    Write-Host " Estacao: $env:COMPUTERNAME | Usuario: $env:USERNAME | Sessao: $StatusAdmin" -ForegroundColor Gray
    Write-Host "================================================================================" -ForegroundColor Cyan

    $Categorias = $Modulos | Select-Object -ExpandProperty Categoria -Unique
    foreach ($Cat in $Categorias) {
        Write-Host ""
        Write-Host " [ $Cat ]" -ForegroundColor Yellow
        $ItensCat = $Modulos | Where-Object { $_.Categoria -eq $Cat }
        foreach ($m in $ItensCat) {
            Write-Host ("   {0,2} - {1}" -f $m.Id, $m.Nome) -ForegroundColor White
        }
    }

    Write-Host ""
    Write-Host "--------------------------------------------------------------------------------" -ForegroundColor Cyan
    Write-Host "    0 - Sair" -ForegroundColor DarkYellow
    Write-Host "================================================================================" -ForegroundColor Cyan

    $Opcao = (Read-Host "Selecione uma opcao").Trim()

    if ($Opcao -eq "0") {
        Write-Host "`nEncerrando console Foresea..." -ForegroundColor Green
        break
    }

    $Selecionado = $Modulos | Where-Object { $_.Id -eq $Opcao } | Select-Object -First 1
    if ($null -ne $Selecionado) {
        Invoke-ForeseaModulo `
            -Id $Selecionado.Id `
            -Nome $Selecionado.Nome `
            -Categoria $Selecionado.Categoria `
            -Arquivo $Selecionado.Arquivo `
            -RequerAdmin $Selecionado.RequerAdmin
    }
    else {
        Write-Warning "Opcao '$Opcao' invalida."
        Start-Sleep -Seconds 1
    }
} while ($true)
