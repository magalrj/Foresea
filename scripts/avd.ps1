#Requires -Version 5.1
<#
.SYNOPSIS
    Instalacao e padronizacao do Windows App (AVD Foresea) - Modulo scripts/avd.ps1
.DESCRIPTION
    Executado via controlador foresea.ps1.
    1. Verifica se o Windows App (MicrosoftCorporationII.Windows365) esta instalado.
    2. Instala via winget ou pacote oficial da Microsoft (go.microsoft.com/fwlink/?linkid=2262633) caso ausente.
    3. Grava o padrao de video (Dispositivos > Desktop Virtual > Exibicao unica / Ajustar sessao a janela).
    4. Cria o atalho 'AVD Foresea' na Area de Trabalho com icone de Conexao Remota (mstsc.exe,0).
    5. Abre o Windows App e finaliza.
#>

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

Write-Host "=== TI FORESEA N2 - INSTALACAO E PADRONIZACAO AVD (WINDOWS APP) ===" -ForegroundColor Cyan

# ==============================================================================
# 1. VERIFICACAO DE INSTALACAO DO WINDOWS APP
# ==============================================================================
function Get-WindowsAppInfo {
    $pkgName   = "MicrosoftCorporationII.Windows365"
    $defaultId = "MicrosoftCorporationII.Windows365_8wekyb3d8bbwe!Windows365"

    $pkg = Get-AppxPackage -AllUsers -Name $pkgName -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $pkg) {
        $pkg = Get-AppxPackage -Name $pkgName -ErrorAction SilentlyContinue | Select-Object -First 1
    }

    $prov = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -eq $pkgName } |
        Select-Object -First 1

    $appId = if ($pkg) { "$($pkg.PackageFamilyName)!Windows365" } else { $defaultId }

    return [PSCustomObject]@{
        Instalado = [bool]($pkg -or $prov)
        AppID     = $appId
        Versao    = if ($pkg) { $pkg.Version } elseif ($prov) { $prov.Version } else { "Nao instalado" }
    }
}

Write-Host "[1/4] Verificando presenca do Windows App na estacao..." -ForegroundColor Yellow
$appInfo = Get-WindowsAppInfo

# ==============================================================================
# 2. INSTALACAO AUTOMATICA CASO AUSENTE (WINGET OU DOWNLOAD DIRETO MICROSOFT)
# ==============================================================================
if (-not $appInfo.Instalado) {
    Write-Host "[INFO] Windows App nao encontrado. Iniciando instalacao..." -ForegroundColor Cyan

    # Tentativa 1: winget
    $winget = Get-Command -Name "winget.exe" -ErrorAction SilentlyContinue
    if ($winget) {
        Write-Host "[INFO] Tentando instalacao silenciosa via winget..."
        & $winget.Source install --id "9N1F85V9T8BN" --source msstore --accept-package-agreements --accept-source-agreements --silent | Out-Null
        Start-Sleep -Seconds 4
        $appInfo = Get-WindowsAppInfo
    }

    # Tentativa 2: Download oficial direto da Microsoft (caso Store/winget esteja restrito)
    if (-not $appInfo.Instalado) {
        Write-Host "[INFO] Baixando pacote oficial do Windows App direto da Microsoft..."
        $tempDir  = "C:\Temp\AVD_Setup"
        $msixPath = Join-Path -Path $tempDir -ChildPath "WindowsApp.msixbundle"

        if (-not (Test-Path -LiteralPath $tempDir)) {
            New-Item -Path $tempDir -ItemType Directory -Force | Out-Null
        }

        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri "https://go.microsoft.com/fwlink/?linkid=2262633" -OutFile $msixPath -UseBasicParsing -ErrorAction Stop

            if (Test-Path -LiteralPath $msixPath) {
                Add-AppxProvisionedPackage -Online -PackagePath $msixPath -SkipLicense -ErrorAction SilentlyContinue | Out-Null
                Add-AppxPackage -Path $msixPath -ErrorAction SilentlyContinue | Out-Null
                Start-Sleep -Seconds 3
                $appInfo = Get-WindowsAppInfo
            }
        }
        catch {
            Write-Host "[AVISO] Falha no download direto: $($_.Exception.Message)" -ForegroundColor Red
        }
    }
}

if ($appInfo.Instalado) {
    Write-Host "[OK] Windows App pronto (Versao: $($appInfo.Versao))." -ForegroundColor Green
}
else {
    Write-Host "[AVISO] Nao foi possivel concluir a instalacao automatica. Verifique a conexao com a internet." -ForegroundColor Red
}

# ==============================================================================
# 3. GRAVACAO DO PADRAO DE CONFIGURACOES (DISPOSITIVOS > DESKTOP VIRTUAL)
# ==============================================================================
Write-Host "[2/4] Aplicando padrao de configuracoes Foresea..." -ForegroundColor Yellow

$foreseaDir = "C:\ProgramData\Foresea\AVD"
if (-not (Test-Path -LiteralPath $foreseaDir)) {
    New-Item -Path $foreseaDir -ItemType Directory -Force | Out-Null
}

$padraoConfig = [ordered]@{
    AbaPrincipal                     = "Dispositivos"
    Recurso                          = "Desktop Virtual"
    UsarConfiguracoesPadrao          = $false
    ConfiguracoesDeVideo             = [ordered]@{
        ExibirConfiguracao           = "Exibicao unica"
        IniciarEmTelaCheia           = $false
        AjustarSessaoAJanela         = $true
        AtualizarResolucaoAoRedimens = $true
    }
    AtualizadoEm                     = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    ExecutadoPor                     = "$env:USERDOMAIN\$env:USERNAME"
}

$padraoConfig | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $foreseaDir "avd-desktop-config.json") -Encoding UTF8

# Ajuste de compatibilidade RDP no perfil atual
$rdpReg = "HKCU:\Software\Microsoft\Terminal Server Client"
if (-not (Test-Path -LiteralPath $rdpReg)) {
    New-Item -Path $rdpReg -Force | Out-Null
}
New-ItemProperty -Path $rdpReg -Name "SmartSizing" -Value 1 -PropertyType DWord -Force | Out-Null
New-ItemProperty -Path $rdpReg -Name "UseMultimon" -Value 0 -PropertyType DWord -Force | Out-Null

Write-Host "[OK] Padrao registrado com sucesso." -ForegroundColor Green

# ==============================================================================
# 4. CRIACAO DO ATALHO 'AVD Foresea' NA AREA DE TRABALHO
# ==============================================================================
Write-Host "[3/4] Criando atalho 'AVD Foresea' na Area de Trabalho..." -ForegroundColor Yellow

$publicDesktop = [Environment]::GetFolderPath("CommonDesktopDirectory")
$shortcutPath  = Join-Path -Path $publicDesktop -ChildPath "AVD Foresea.lnk"

$wshShell = New-Object -ComObject WScript.Shell
$shortcut = $wshShell.CreateShortcut($shortcutPath)
$shortcut.TargetPath       = "explorer.exe"
$shortcut.Arguments        = "shell:AppsFolder\$($appInfo.AppID)"
$shortcut.WorkingDirectory = $env:USERPROFILE

$mstscExe = Join-Path -Path $env:SystemRoot -ChildPath "System32\mstsc.exe"
if (Test-Path -LiteralPath $mstscExe) {
    $shortcut.IconLocation = "$mstscExe,0"
}

$shortcut.Description = "AVD Foresea - Dispositivos > Desktop Virtual (Exibicao unica | Ajustar sessao a janela | Atualizar resolucao ao redimensionar)"
$shortcut.Save()

Start-Process -FilePath "ie4uinit.exe" -ArgumentList "-show" -WindowStyle Hidden
Write-Host "[OK] Atalho 'AVD Foresea' criado em: $shortcutPath" -ForegroundColor Green

# ==============================================================================
# 5. INICIALIZACAO DO WINDOWS APP E FINALIZACAO
# ==============================================================================
Write-Host "[4/4] Iniciando Windows App..." -ForegroundColor Yellow
if ($appInfo.Instalado) {
    Start-Process -FilePath "explorer.exe" -ArgumentList "shell:AppsFolder\$($appInfo.AppID)"
}

Write-Host "Instalacao e configuracao do AVD concluidas! -->> TI FORESEA N2 <<--" -ForegroundColor Green
Start-Sleep -Seconds 2
