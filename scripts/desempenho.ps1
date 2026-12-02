#Requires -Version 5.1
<#
.SYNOPSIS
    Diagnostico e Ajuste de Desempenho da Estacao - scripts/desempenho.ps1
.DESCRIPTION
    Avalia uptime, uso de RAM, espaco em disco e informacoes de hardware/CPU,
    aplica ajustes seguros de desempenho (plano de energia na tomada quando disponivel,
    configuracao dos Efeitos Visuais em modo Personalizar conforme padrao definido e
    atualizacao de cache visual via SystemParametersInfo / ie4uinit), exibe orientacoes
    para o usuario/tecnico e salva um relatorio de desempenho em C:\Temp.
#>

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

$InicioExecucao = Get-Date
$Hostname       = $env:COMPUTERNAME
$UsuarioExec    = "$env:USERDOMAIN\$env:USERNAME"

function Get-LoggedInWindowsUser {
    try {
        $ExplorerProc = Get-CimInstance -ClassName Win32_Process -Filter "Name = 'explorer.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $ExplorerProc) {
            $Owner = Invoke-CimMethod -InputObject $ExplorerProc -MethodName GetOwner -ErrorAction SilentlyContinue
            if ($null -ne $Owner -and -not [string]::IsNullOrWhiteSpace($Owner.User)) {
                $UserName = $Owner.User
                $Domain   = $Owner.Domain
                $FullName = if ([string]::IsNullOrWhiteSpace($Domain)) { $UserName } else { "$Domain\$UserName" }
                return [PSCustomObject]@{
                    Username = $UserName
                    FullName = $FullName
                }
            }
        }
    }
    catch { }

    return [PSCustomObject]@{
        Username = $env:USERNAME
        FullName = $UsuarioExec
    }
}

function Sanitize-FileNameSegment {
    param([string]$Valor)
    if ([string]::IsNullOrWhiteSpace($Valor)) { return "Desconhecido" }
    return ($Valor -replace '[\\/:*?"<>|]', '_').Trim()
}

$UsuarioSessao = Get-LoggedInWindowsUser
$Usuario       = $UsuarioSessao.FullName
$HostLimpo     = Sanitize-FileNameSegment -Valor $Hostname
$UsuarioLimpo  = Sanitize-FileNameSegment -Valor $UsuarioSessao.Username

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$ModoTexto = if ($IsAdmin) { "Administrador" } else { "Usuario Padrao (Sem UAC)" }

Write-Host "=== TI FORESEA N2 - AJUSTE DE DESEMPENHO ($ModoTexto) ===" -ForegroundColor Cyan

# ==============================================================================
# 1. COLETA DE TELEMETRIA E UPTIME
# ==============================================================================
Write-Host "[1/4] Coletando diagnostico de hardware, RAM, disco e uptime..." -ForegroundColor Yellow

$OSInfo    = Get-CimInstance -ClassName Win32_OperatingSystem
$CSInfo    = Get-CimInstance -ClassName Win32_ComputerSystem
$CPUInfo   = Get-CimInstance -ClassName Win32_Processor | Select-Object -First 1
$DiscoC    = Get-PSDrive -Name C

$Uptime        = (Get-Date) - $OSInfo.LastBootUpTime
$UptimeStr     = "{0}d {1}h {2}m" -f $Uptime.Days, $Uptime.Hours, $Uptime.Minutes
$TotalRAM_GB   = [Math]::Round(($CSInfo.TotalPhysicalMemory / 1GB), 2)
$FreeRAM_GB    = [Math]::Round(($OSInfo.FreePhysicalMemory * 1KB / 1GB), 2)
$UsedRAM_Pct   = [Math]::Round((($CSInfo.TotalPhysicalMemory - ($OSInfo.FreePhysicalMemory * 1KB)) / $CSInfo.TotalPhysicalMemory) * 100, 1)
$FreeDisk_GB   = [Math]::Round(($DiscoC.Free / 1GB), 2)
$TotalDisk_GB  = [Math]::Round((($DiscoC.Used + $DiscoC.Free) / 1GB), 2)

Write-Host "  Host/Modelo : $Hostname | $($CSInfo.Manufacturer) $($CSInfo.Model)" -ForegroundColor Gray
Write-Host "  CPU         : $($CPUInfo.Name)" -ForegroundColor Gray
Write-Host "  RAM         : $UsedRAM_Pct% em uso ($FreeRAM_GB GB livres de $TotalRAM_GB GB)" -ForegroundColor Gray
Write-Host "  Disco C:    : $FreeDisk_GB GB livres de $TotalDisk_GB GB" -ForegroundColor Gray
Write-Host "  Uptime      : $UptimeStr" -ForegroundColor Gray

# ==============================================================================
# 2. PLANO DE ENERGIA NA TOMADA (ALTO DESEMPENHO)
# ==============================================================================
Write-Host "[2/4] Configurando plano de energia na tomada (AC) para Alto Desempenho..." -ForegroundColor Yellow

$HighPerfGuid = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"
$PlanoStatus  = "Nao alterado"

$PlanoExiste = powercfg /list 2>$null | Select-String -Pattern $HighPerfGuid
if (-not $PlanoExiste -and $IsAdmin) {
    powercfg /duplicatescheme $HighPerfGuid 2>$null | Out-Null
    $PlanoExiste = powercfg /list 2>$null | Select-String -Pattern $HighPerfGuid
}

if ($PlanoExiste) {
    powercfg /setacvalueindex $HighPerfGuid SUB_PROCESSOR PROCTHROTTLEMIN 100 2>$null | Out-Null
    powercfg /setacvalueindex $HighPerfGuid SUB_PROCESSOR PROCTHROTTLEMAX 100 2>$null | Out-Null
    powercfg /setactive $HighPerfGuid 2>$null | Out-Null

    $AtivoAtual = powercfg /getactivescheme 2>$null
    if ($AtivoAtual -match $HighPerfGuid) {
        $PlanoStatus = "Ativado na tomada (AC) - Alto desempenho"
        Write-Host "  [OK] Plano 'Alto desempenho' ativo na tomada." -ForegroundColor Green
    }
    else {
        $PlanoStatus = "Ajustado para AC (ativacao bloqueada por politica corporativa)"
        Write-Host "  [INFO] Plano 'Alto desempenho' ajustado para tomada; ativacao global controlada por politica." -ForegroundColor Cyan
    }
}
else {
    $PlanoStatus = "Plano 'Alto desempenho' indisponivel ou restrito nesta estacao"
    Write-Host "  [INFO] Plano 'Alto desempenho' nao disponivel para alteracao nesta sessao." -ForegroundColor Cyan
}

# ==============================================================================
# 3. EFEITOS VISUAIS (PADRAO 'PERSONALIZAR' CONFORME CONFIGURACAO SOLICITADA)
# ==============================================================================
Write-Host "[3/4] Aplicando configuracao 'Personalizar' nos Efeitos Visuais..." -ForegroundColor Yellow

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public class NativeVisualEffects {
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    public static extern bool SystemParametersInfo(int uAction, int uParam, IntPtr lpvParam, int fuWinIni);
}
"@ -ErrorAction SilentlyContinue

$DesktopReg      = "HKCU:\Control Panel\Desktop"
$ExplorerVisReg  = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects"
$ExplorerAdvReg  = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
$TaskbarThumbReg = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband"
$DwmReg          = "HKCU:\Software\Microsoft\Windows\DWM"

foreach ($regPath in @($ExplorerVisReg, $ExplorerAdvReg, $TaskbarThumbReg, $DwmReg)) {
    if (-not (Test-Path -LiteralPath $regPath)) {
        New-Item -Path $regPath -Force | Out-Null
    }
}

# 3 = Personalizar
New-ItemProperty -Path $ExplorerVisReg -Name "VisualFXSetting" -Value 3 -PropertyType DWord -Force | Out-Null

# Mascara de efeitos visuais alinhada ao padrao selecionado:
# Mantem rolagem suave de listagem (bit 0x02) e desativa animacoes/sombras extras
$MaskBytes = [byte[]]@(0x12, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00)
Set-ItemProperty -Path $DesktopReg -Name "UserPreferencesMask" -Value $MaskBytes -Type Binary -Force

# Desativa animacoes de janela e sombra do ponteiro; habilita fontes suaves (ClearType)
Set-ItemProperty -Path "$DesktopReg\WindowMetrics" -Name "MinAnimate" -Value "0" -Force
Set-ItemProperty -Path $DesktopReg -Name "FontSmoothing" -Value "2" -Force
Set-ItemProperty -Path $DesktopReg -Name "FontSmoothingType" -Value 2 -Type DWord -Force
Set-ItemProperty -Path $DesktopReg -Name "DragFullWindows" -Value "0" -Force

# Miniaturas em vez de icones (0 = habilitado), sombra em rotulos de icones (1 = habilitado),
# demais animacoes/selecao translucida desativadas (0) e miniaturas na barra de tarefas (3 = habilitado)
New-ItemProperty -Path $ExplorerAdvReg -Name "IconsOnly" -Value 0 -PropertyType DWord -Force | Out-Null
New-ItemProperty -Path $ExplorerAdvReg -Name "ListviewAlphaSelect" -Value 0 -PropertyType DWord -Force | Out-Null
New-ItemProperty -Path $ExplorerAdvReg -Name "ListviewShadow" -Value 1 -PropertyType DWord -Force | Out-Null
New-ItemProperty -Path $ExplorerAdvReg -Name "TaskbarAnimations" -Value 0 -PropertyType DWord -Force | Out-Null
New-ItemProperty -Path $TaskbarThumbReg -Name "NumThumbnails" -Value 3 -PropertyType DWord -Force | Out-Null

# Desabilita o Peek quando nao selecionado
New-ItemProperty -Path $DwmReg -Name "EnableAeroPeek" -Value 0 -PropertyType DWord -Force | Out-Null

# Notifica o Windows sobre mudanca de parametros (SPIF_UPDATEINIFILE = 0x01, SPIF_SENDCHANGE = 0x02)
$SPIF_SEND = 0x03
$SPI_SETFONTSMOOTHING     = 0x004B
$SPI_SETFONTSMOOTHINGTYPE = 0x200B
$SPI_SETDRAGFULLWINDOWS   = 0x0025

[NativeVisualEffects]::SystemParametersInfo($SPI_SETFONTSMOOTHING, 1, [IntPtr]::Zero, $SPIF_SEND) | Out-Null
[NativeVisualEffects]::SystemParametersInfo($SPI_SETFONTSMOOTHINGTYPE, 0, [IntPtr]::new(2), $SPIF_SEND) | Out-Null
[NativeVisualEffects]::SystemParametersInfo($SPI_SETDRAGFULLWINDOWS, 0, [IntPtr]::Zero, $SPIF_SEND) | Out-Null

Start-Process -FilePath "ie4uinit.exe" -ArgumentList "-show" -WindowStyle Hidden

Write-Host "  [OK] Parametros de Efeitos Visuais gravados e notificados ao Windows." -ForegroundColor Green
$respExplorer = Read-Host "  Deseja reiniciar o Windows Explorer agora para atualizar a tela de Efeitos Visuais? (S/N)"
if ($respExplorer -match '^[Ss]$') {
    Stop-Process -Name "explorer" -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    if (-not (Get-Process -Name "explorer" -ErrorAction SilentlyContinue)) {
        Start-Process -FilePath "explorer.exe"
    }
    Write-Host "  [OK] Windows Explorer reiniciado." -ForegroundColor Green
}

$AlertaReinicio = if ($Uptime.Days -ge 7) {
    "RECOMENDADO: Uptime de $($Uptime.Days) dias. Reiniciar a estacao ajuda a liberar RAM e renovar processos."
}
else {
    "Dentro do esperado ($UptimeStr)."
}

[System.GC]::Collect()
[System.GC]::WaitForPendingFinalizers()

# ==============================================================================
# 4. RELATORIO EM C:\Temp E RESUMO FINAL
# ==============================================================================
Write-Host "[4/4] Gravando relatorio de desempenho em C:\Temp..." -ForegroundColor Yellow

$PastaRelatorio = "C:\Temp"
if (-not (Test-Path -LiteralPath $PastaRelatorio)) {
    New-Item -Path $PastaRelatorio -ItemType Directory -Force | Out-Null
}

$NomeLog    = "Relatório de Desempenho, $HostLimpo, $UsuarioLimpo.txt"
$CaminhoLog = Join-Path -Path $PastaRelatorio -ChildPath $NomeLog

$PlanoAtivoRaw = powercfg /getactivescheme 2>$null

$Linhas = @(
    "================================================================================",
    "                   RELATORIO DE DIAGNOSTICO E DESEMPENHO                      ",
    "================================================================================",
    "Hostname         : $Hostname",
    "Usuario Sessao   : $Usuario",
    "Conta PowerShell : $UsuarioExec",
    "Contexto         : $ModoTexto",
    "Data / Hora      : $((Get-Date).ToString('dd/MM/yyyy HH:mm:ss'))",
    "Fabricante/Modelo: $($CSInfo.Manufacturer) $($CSInfo.Model)",
    "Processador      : $($CPUInfo.Name)",
    "Memoria RAM      : $UsedRAM_Pct% em uso ($FreeRAM_GB GB livres / $TotalRAM_GB GB total)",
    "Espaco Disco C:  : $FreeDisk_GB GB livres / $TotalDisk_GB GB total",
    "Uptime           : $UptimeStr",
    "Plano na Tomada  : $PlanoStatus",
    "Plano Ativo (raw): $PlanoAtivoRaw",
    "Efeitos Visuais  : Personalizar (Miniaturas, Rolagem suave, Miniaturas barra tarefas, Fontes suaves, Sombras icones)",
    "Diagnostico Uptime: $AlertaReinicio",
    "================================================================================"
)

try {
    $Linhas | Out-File -FilePath $CaminhoLog -Encoding UTF8 -Force -ErrorAction Stop
}
catch {
    $CaminhoLog = Join-Path -Path $env:TEMP -ChildPath $NomeLog
    $Linhas | Out-File -FilePath $CaminhoLog -Encoding UTF8 -Force
}

$DuracaoSeg = [Math]::Round(((Get-Date) - $InicioExecucao).TotalSeconds, 2)
Write-Host "`nAjuste de desempenho concluido em ${DuracaoSeg}s! -->> TI FORESEA N2 <<--" -ForegroundColor Green
Write-Host "Relatorio salvo em : $CaminhoLog" -ForegroundColor White
Read-Host "`nPressione ENTER para voltar ao terminal"
