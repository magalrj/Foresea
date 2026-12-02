#Requires -Version 5.1
<#
.SYNOPSIS
    Limpeza de Temporarios e Cache com Relatorio em C:\Temp - scripts/limpeza.ps1
.DESCRIPTION
    Executa limpeza segura de arquivos temporarios e caches da sessao atual
    (compativel com Usuario Padrao e execucao em memoria via Invoke-Expression),
    amplia para pastas do sistema quando executado como Administrador e salva
    um relatorio detalhado da execucao em C:\Temp para o usuario logado.
#>

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

$InicioExecucao = Get-Date
$Hostname       = $env:COMPUTERNAME
$UsuarioLogado  = $env:USERNAME
$DominioUsuario = $env:USERDOMAIN
$UsuarioFull    = if ([string]::IsNullOrWhiteSpace($DominioUsuario)) { $UsuarioLogado } else { "$DominioUsuario\$UsuarioLogado" }
$IsAdmin        = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# Diretorio de relatorio em C:\Temp do usuario logado
$PastaRelatorio = "C:\Temp"
$UsuarioLimpo   = ($UsuarioLogado -replace '[^a-zA-Z0-9._-]', '_')
$DataHoraStamp  = $InicioExecucao.ToString("yyyyMMdd_HHmmss")
$CaminhoRelatorio = [System.IO.Path]::Combine($PastaRelatorio, "Relatorio_Limpeza_${UsuarioLimpo}_${DataHoraStamp}.txt")
$CaminhoUltimoRelatorio = [System.IO.Path]::Combine($PastaRelatorio, "Ultimo_Relatorio_Limpeza_${UsuarioLimpo}.txt")

$LinhasRelatorio = New-Object System.Collections.Generic.List[string]

function Add-LogLinha {
    param(
        [string]$Texto,
        [string]$Cor = "Gray",
        [switch]$ApenasArquivo
    )

    if (-not $ApenasArquivo) {
        Write-Host $Texto -ForegroundColor $Cor
    }
    $LinhasRelatorio.Add($Texto) | Out-Null
}

function Ensure-TempReportFolder {
    param([string]$FolderPath)

    if (-not (Test-Path -LiteralPath $FolderPath)) {
        try {
            New-Item -Path $FolderPath -ItemType Directory -Force -ErrorAction Stop | Out-Null
        }
        catch {
            return $false
        }
    }
    return (Test-Path -LiteralPath $FolderPath)
}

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
        Add-LogLinha -Texto "  [SKIP] $Label (caminho nao encontrado)" -Cor "DarkGray"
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

    Add-LogLinha -Texto "  [OK] $Label -> ${LiberadoMB} MB liberados" -Cor "Green"
    return $Liberado
}

$ModoDescricao = if ($IsAdmin) { "ADMINISTRADOR (Limpeza Completa)" } else { "USUARIO PADRAO (Limpeza de Perfil)" }

Add-LogLinha -Texto "==========================================================" -Cor "Cyan"
Add-LogLinha -Texto "      TI FORESEA N2 - LIMPEZA DE TEMPORARIOS E CACHE      " -Cor "White"
Add-LogLinha -Texto "==========================================================" -Cor "Cyan"
Add-LogLinha -Texto "Data/Hora      : $($InicioExecucao.ToString('dd/MM/yyyy HH:mm:ss'))" -Cor "Gray"
Add-LogLinha -Texto "Estacao        : $Hostname" -Cor "Gray"
Add-LogLinha -Texto "Usuario Sessao : $UsuarioFull ($UsuarioLogado)" -Cor "Gray"
Add-LogLinha -Texto "Modo Execucao  : $ModoDescricao" -Cor "Gray"
Add-LogLinha -Texto "" -Cor "Gray" -ApenasArquivo

$TotalLiberadoBytes = 0L

# 1. Limpeza de temporarios do usuario atual (funciona sem Admin)
Add-LogLinha -Texto "[1/3] Limpando arquivos temporarios do perfil do usuario..." -Cor "Yellow"
$TotalLiberadoBytes += Clear-SafeDirectory -Label "TEMP do Usuario (%TEMP%)" -TargetPath $env:TEMP
$TotalLiberadoBytes += Clear-SafeDirectory -Label "Cache INetCache" -TargetPath ([System.IO.Path]::Combine($env:LOCALAPPDATA, "Microsoft", "Windows", "INetCache"))
$TotalLiberadoBytes += Clear-SafeDirectory -Label "Cache CrashDumps" -TargetPath ([System.IO.Path]::Combine($env:LOCALAPPDATA, "CrashDumps"))

# 2. Limpeza de caches de navegadores e Microsoft Teams (sem apagar perfis/favoritos/senhas)
Add-LogLinha -Texto "`n[2/3] Limpando caches temporarios de navegadores e Teams..." -Cor "Yellow"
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
Add-LogLinha -Texto "`n[3/3] Limpando Lixeira e temporarios do sistema..." -Cor "Yellow"
try {
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue | Out-Null
    Add-LogLinha -Texto "  [OK] Lixeira verificada/esvaziada." -Cor "Green"
}
catch {
    Add-LogLinha -Texto "  [INFO] Lixeira ja vazia ou indisponivel." -Cor "DarkGray"
}

if ($IsAdmin) {
    $TotalLiberadoBytes += Clear-SafeDirectory -Label "Windows Temp (C:\Windows\Temp)" -TargetPath ([System.IO.Path]::Combine($env:SystemRoot, "Temp"))
    $TotalLiberadoBytes += Clear-SafeDirectory -Label "Prefetch (C:\Windows\Prefetch)" -TargetPath ([System.IO.Path]::Combine($env:SystemRoot, "Prefetch"))
    $TotalLiberadoBytes += Clear-SafeDirectory -Label "Cache Windows Update" -TargetPath ([System.IO.Path]::Combine($env:SystemRoot, "SoftwareDistribution", "Download"))
}
else {
    Add-LogLinha -Texto "  [INFO] Pastas do sistema (C:\Windows\Temp e Update) ignoradas no modo Usuario Padrao." -Cor "Cyan"
}

$FimExecucao = Get-Date
$TotalMB     = [Math]::Round(($TotalLiberadoBytes / 1MB), 2)
$DuracaoSeg  = [Math]::Round(($FimExecucao - $InicioExecucao).TotalSeconds, 2)

Add-LogLinha -Texto "`nEspaco total liberado: ${TotalMB} MB" -Cor "Cyan"
Add-LogLinha -Texto "Limpeza concluida em ${DuracaoSeg}s! -->> TI FORESEA N2 <<--" -Cor "Green"

# Gravacao do relatorio em C:\Temp do usuario logado na sessao
if (Ensure-TempReportFolder -FolderPath $PastaRelatorio) {
    $LinhasRelatorio.Add("") | Out-Null
    $LinhasRelatorio.Add("----------------------------------------------------------") | Out-Null
    $LinhasRelatorio.Add("Arquivo Gerado : $CaminhoRelatorio") | Out-Null
    $LinhasRelatorio.Add("Conclusao      : $($FimExecucao.ToString('dd/MM/yyyy HH:mm:ss')) (${DuracaoSeg}s)") | Out-Null

    try {
        $ConteudoRelatorio = $LinhasRelatorio -join [Environment]::NewLine
        Set-Content -LiteralPath $CaminhoRelatorio -Value $ConteudoRelatorio -Encoding UTF8 -Force -ErrorAction Stop
        Copy-Item -LiteralPath $CaminhoRelatorio -Destination $CaminhoUltimoRelatorio -Force -ErrorAction SilentlyContinue

        Write-Host "`n[RELATORIO] Salvo em: $CaminhoRelatorio" -ForegroundColor Cyan
        Write-Host "[RELATORIO] Atalho do ultimo log do usuario: $CaminhoUltimoRelatorio" -ForegroundColor Gray
    }
    catch {
        Write-Host "`n[AVISO] Nao foi possivel gravar o relatorio em C:\Temp: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}
else {
    Write-Host "`n[AVISO] Diretorio C:\Temp indisponivel para gravacao do relatorio." -ForegroundColor Yellow
}

Read-Host "`nPressione ENTER para voltar ao menu"
