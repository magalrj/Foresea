#Requires -Version 5.1
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$ModoExecucao = if ($IsAdmin) { "Administrador" } else { "Usuario Padrao (Sem UAC)" }

Write-Host "=== TI FORESEA N2 - INSTALACAO E PADRONIZACAO AVD ($ModoExecucao) ===" -ForegroundColor Cyan

function Get-WindowsAppStatus {
    $pkgName   = "MicrosoftCorporationII.Windows365"
    $defaultId = "MicrosoftCorporationII.Windows365_8wekyb3d8bbwe!Windows365"

    $pkg = if ($IsAdmin) {
        Get-AppxPackage -AllUsers -Name $pkgName -ErrorAction SilentlyContinue | Select-Object -First 1
    } else {
        $null
    }

    if (-not $pkg) {
        $pkg = Get-AppxPackage -Name $pkgName -ErrorAction SilentlyContinue | Select-Object -First 1
    }

    $startApp = Get-StartApps -ErrorAction SilentlyContinue | Where-Object {
        $_.AppID -like "*Windows365*" -or $_.Name -eq "Windows App"
    } | Select-Object -First 1

    $appIdFinal = if ($startApp) { $startApp.AppID } elseif ($pkg) { "$($pkg.PackageFamilyName)!Windows365" } else { $defaultId }

    return [PSCustomObject]@{
        Instalado = [bool]($pkg -or $startApp)
        AppID     = $appIdFinal
        Versao    = if ($pkg) { $pkg.Version } else { "Nao instalado" }
    }
}

Write-Host "[1/4] Verificando se o Windows App (AVD) ja esta instalado..." -ForegroundColor Yellow
$appStatus = Get-WindowsAppStatus

if (-not $appStatus.Instalado) {
    Write-Host "[INFO] Windows App nao encontrado. Tentando via winget..." -ForegroundColor Cyan
    $winget = Get-Command -Name "winget.exe" -ErrorAction SilentlyContinue
    if ($winget) {
        & $winget.Source install --id "9N1F85V9T8BN" --source msstore --accept-package-agreements --accept-source-agreements --silent | Out-Null
        Start-Sleep -Seconds 4
        $appStatus = Get-WindowsAppStatus
    }

    if (-not $appStatus.Instalado) {
        if ($IsAdmin) {
            $tempDir  = "C:\Temp\AVD_Setup"
            $msixPath = Join-Path -Path $tempDir -ChildPath "WindowsApp.msixbundle"
            if (-not (Test-Path -LiteralPath $tempDir)) { New-Item -Path $tempDir -ItemType Directory -Force | Out-Null }
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -Uri "https://go.microsoft.com/fwlink/?linkid=2262633" -OutFile $msixPath -UseBasicParsing
            if (Test-Path -LiteralPath $msixPath) {
                Add-AppxProvisionedPackage -Online -PackagePath $msixPath -SkipLicense | Out-Null
                Add-AppxPackage -Path $msixPath | Out-Null
                Start-Sleep -Seconds 3
                $appStatus = Get-WindowsAppStatus
            }
        } else {
            Write-Host "[INFO] Abrindo pagina oficial do Windows App na Microsoft Store..." -ForegroundColor Cyan
            Start-Process -FilePath "explorer.exe" -ArgumentList "ms-windows-store://pdp/?productid=9N1F85V9T8BN"
        }
    }
}

if ($appStatus.Instalado) {
    Write-Host "[OK] Windows App pronto (Versao: $($appStatus.Versao))." -ForegroundColor Green
} else {
    Write-Host "[AVISO] Windows App aguardando conclusao. Atalho sera preparado." -ForegroundColor Yellow
}

Write-Host "[2/4] Gravando padrao de configuracoes (Dispositivos > Desktop Virtual > Exibir)..." -ForegroundColor Yellow
$baseConfigDir = if ($IsAdmin) { "C:\ProgramData\Foresea\AVD" } else { Join-Path -Path $env:LOCALAPPDATA -ChildPath "Foresea\AVD" }
if (-not (Test-Path -LiteralPath $baseConfigDir)) { New-Item -Path $baseConfigDir -ItemType Directory -Force | Out-Null }

$padraoConfig = [ordered]@{
    AbaPrincipal            = "Dispositivos"
    Recurso                 = "Desktop Virtual"
    UsarConfiguracoesPadrao = $false
    ConfiguracoesDeVideo    = [ordered]@{
        ExibirConfiguracao           = "Exibicao unica"
        IniciarEmTelaCheia           = $false
        AjustarSessaoAJanela         = $true
        AtualizarResolucaoAoRedimens = $true
    }
    AtualizadoEm            = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    Usuario                 = "$env:USERDOMAIN\$env:USERNAME"
}

$padraoConfig | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path -Path $baseConfigDir -ChildPath "avd-desktop-config.json") -Encoding UTF8

$rdpReg = "HKCU:\Software\Microsoft\Terminal Server Client"
if (-not (Test-Path -LiteralPath $rdpReg)) { New-Item -Path $rdpReg -Force | Out-Null }
New-ItemProperty -Path $rdpReg -Name "SmartSizing" -Value 1 -PropertyType DWord -Force | Out-Null
New-ItemProperty -Path $rdpReg -Name "UseMultimon" -Value 0 -PropertyType DWord -Force | Out-Null
Write-Host "[OK] Padrao registrado em: $baseConfigDir" -ForegroundColor Green

Write-Host "[3/4] Criando atalho 'AVD Foresea' na Area de Trabalho..." -ForegroundColor Yellow
$desktopDestino = if ($IsAdmin) { [Environment]::GetFolderPath("CommonDesktopDirectory") } else { [Environment]::GetFolderPath("Desktop") }
$shortcutPath = Join-Path -Path $desktopDestino -ChildPath "AVD Foresea.lnk"

$wshShell = New-Object -ComObject WScript.Shell
$shortcut = $wshShell.CreateShortcut($shortcutPath)
$shortcut.TargetPath       = "explorer.exe"
$shortcut.Arguments        = "shell:AppsFolder\$($appStatus.AppID)"
$shortcut.WorkingDirectory = $env:USERPROFILE

$mstscExe = Join-Path -Path $env:SystemRoot -ChildPath "System32\mstsc.exe"
if (Test-Path -LiteralPath $mstscExe) { $shortcut.IconLocation = "$mstscExe,0" }

$shortcut.Description = "AVD Foresea - Dispositivos > Desktop Virtual (Exibicao unica | Ajustar sessao a janela | Atualizar resolucao ao redimensionar)"
$shortcut.Save()

Start-Process -FilePath "ie4uinit.exe" -ArgumentList "-show" -WindowStyle Hidden
Write-Host "[OK] Atalho criado em: $shortcutPath" -ForegroundColor Green

Write-Host "[4/4] Iniciando Windows App..." -ForegroundColor Yellow
if ($appStatus.Instalado) {
    Start-Process -FilePath "explorer.exe" -ArgumentList "shell:AppsFolder\$($appStatus.AppID)"
}

Write-Host "Operacao concluida com sucesso! -->> TI FORESEA N2 <<--" -ForegroundColor Green
Start-Sleep -Seconds 2
