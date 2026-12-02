#Requires -Version 5.1
<#
.SYNOPSIS
    Limpeza de Temporarios e Cache - scripts/limpeza.ps1
.DESCRIPTION
    Executa limpeza segura de arquivos temporarios e caches da sessao atual
    (compativel com Usuario Padrao e execucao em memoria via Invoke-Expression)
    e, quando executado como Administrador, amplia a limpeza para pastas do sistema.
#>

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

$InicioExecucao = Get-Date
$Hostname       = $env:COMPUTERNAME
$Usuario        = "$env:USERDOMAIN\$env:USERNAME"
$IsAdmin        = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Write-Host "=== TI FORESEA N2 - LIMPEZA DE TEMPORARIOS E CACHE ===" -ForegroundColor Cyan
Write-Host "Estacao: $Hostname | Usuario: $Usuario" -ForegroundColor Gray
Write-Host ("Modo   : " + $(if ($IsAdmin) { "ADMINISTRADOR (Limpeza Completa)" } else { "USUARIO PADRAO (Limpeza de Perfil)" })) -ForegroundColor Gray

function Get-SafeFolderBytes {
    param([string]$TargetPath)

    if ([string]::IsNullOrWhiteSpace($TargetPath) -or -not (Test-Path -LiteralPath $TargetPath)) {
        return 0L
    }

    try {
        $Measure = Get-ChildItem -LiteralPath $TargetPath -Recurse -Force -File -ErrorAction SilentlyContinue |
            Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue
        if ($null -ne $Measure -and $null -ne $Measure.Sum) {
            return [int64]$Measure.Sum
        }
    }
    catch {
        return 0L
    }

    return 0L
}

function Clear-SafeDirectory {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Label,
        [AllowEmptyString()]
        [string]$TargetPath
    )

    if ([string]::IsNullOrWhiteSpace($TargetPath) -or -not (Test-Path -LiteralPath $TargetPath)) {
        Write-Host "  [SKIP] $Label (caminho nao encontrado)" -ForegroundColor DarkGray
        return 0L
    }

    $Antes = Get-SafeFolderBytes -TargetPath $TargetPath

    try {
        Get-ChildItem -LiteralPath $TargetPath -Force -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
            }
            catch {
                # Ignora arquivos atualmente bloqueados por processos em execucao
            }
        }
    }
    catch {
        # Evita interrupcao do fluxo caso algum subdiretorio negue listagem
    }

    $Depois     = Get-SafeFolderBytes -TargetPath $TargetPath
    $Liberado   = [Math]::Max(0L, ($Antes - $Depois))
    $LiberadoMB = [Math]::Round(($Liberado / 1MB), 2)

    Write-Host "  [OK] $Label -> ${LiberadoMB} MB liberados" -ForegroundColor Green
    return $Liberado
}

$TotalLiberadoBytes = 0L

# 1. Limpeza de temporarios do usuario atual (funciona sem Admin)
Write-Host "`n[1/3] Limpando arquivos temporarios do perfil do usuario..." -ForegroundColor Yellow
$TotalLiberadoBytes += Clear-SafeDirectory -Label "TEMP do Usuario (%TEMP%)" -TargetPath $env:TEMP
$TotalLiberadoBytes += Clear-SafeDirectory -Label "Cache INetCache" -TargetPath ([System.IO.Path]::Combine($env:LOCALAPPDATA, "Microsoft", "Windows", "INetCache"))
$TotalLiberadoBytes += Clear-SafeDirectory -Label "Cache CrashDumps" -TargetPath ([System.IO.Path]::Combine($env:LOCALAPPDATA, "CrashDumps"))

# 2. Limpeza de caches de navegadores e Microsoft Teams (sem apagar perfis/favoritos/senhas)
Write-Host "`n[2/3] Limpando caches temporarios de navegadores e Teams..." -ForegroundColor Yellow
$CaminhosCacheApps = @(
    @{ Nome = "Edge Cache";        Caminho = [System.IO.Path]::Combine($env:LOCALAPPDATA, "Microsoft", "Edge", "User Data", "Default", "Cache", "Cache_Data") },
    @{ Nome = "Edge Code Cache";   Caminho = [System.IO.Path]::Combine($env:LOCALAPPDATA, "Microsoft", "Edge", "User Data", "Default", "Code Cache") },
    @{ Nome = "Chrome Cache";      Caminho = [System.IO.Path]::Combine($env:LOCALAPPDATA, "Google", "Chrome", "User Data", "Default", "Cache", "Cache_Data") },
    @{ Nome = "Chrome Code Cache"; Caminho = [System.IO.Path]::Combine($env:LOCALAPPDATA, "Google", "Chrome", "User Data", "Default", "Code Cache") },
    @{ Nome = "Teams Cache";       Caminho = [System.IO.Path]::Combine($env:LOCALAPPDATA, "Packages", "MSTeams_8wekyb3d8bbwe", "LocalCache", "Microsoft", "MSTeams", "Cache") }
)

foreach ($Item in $CaminhosCacheApps) {
    $TotalLiberadoBytes += Clear-SafeDirectory -Label $Item.Nome -TargetPath $Item.Caminho
}

# 3. Limpeza de Lixeira e temporarios do sistema (nivel sistema apenas com Admin)
Write-Host "`n[3/3] Limpando Lixeira e temporarios do sistema..." -ForegroundColor Yellow
try {
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue | Out-Null
    Write-Host "  [OK] Lixeira verificada/esvaziada." -ForegroundColor Green
}
catch {
    Write-Host "  [INFO] Lixeira ja vazia ou indisponivel." -ForegroundColor DarkGray
}

if ($IsAdmin) {
    $TotalLiberadoBytes += Clear-SafeDirectory -Label "Windows Temp (C:\Windows\Temp)" -TargetPath ([System.IO.Path]::Combine($env:SystemRoot, "Temp"))
    $TotalLiberadoBytes += Clear-SafeDirectory -Label "Prefetch (C:\Windows\Prefetch)" -TargetPath ([System.IO.Path]::Combine($env:SystemRoot, "Prefetch"))
    $TotalLiberadoBytes += Clear-SafeDirectory -Label "Cache Windows Update" -TargetPath ([System.IO.Path]::Combine($env:SystemRoot, "SoftwareDistribution", "Download"))
}
else {
    Write-Host "  [INFO] Pastas do sistema (C:\Windows\Temp e Update) ignoradas no modo Usuario Padrao." -ForegroundColor Cyan
}

$TotalMB    = [Math]::Round(($TotalLiberadoBytes / 1MB), 2)
$DuracaoSeg = [Math]::Round(((Get-Date) - $InicioExecucao).TotalSeconds, 2)

Write-Host "`nEspaco total liberado: ${TotalMB} MB" -ForegroundColor Cyan
Write-Host "Limpeza concluida em ${DuracaoSeg}s! -->> TI FORESEA N2 <<--" -ForegroundColor Green
Read-Host "`nPressione ENTER para voltar ao menu"
