#Requires -Version 5.1
<#
.SYNOPSIS
    Sincronizacao MDM / Intune e Escrow de Chaves BitLocker - scripts/intune_sync_bitlocker.ps1
.DESCRIPTION
    Modulo universal para qualquer estacao Windows: verifica e reinicia o servico
    IntuneManagementExtension (se existir), executa o backup/escrow de chaves
    de recuperacao BitLocker para o Entra ID/AD conforme disponibilidade,
    dispara sincronizacao MDM (PushLaunch / dmwappushservice) e salva relatorio
    em C:\temp.
#>

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

$InicioExecucao = Get-Date
$Hostname       = $env:COMPUTERNAME
$UsuarioExec    = if ([string]::IsNullOrWhiteSpace($env:USERDOMAIN)) { $env:USERNAME } else { "$($env:USERDOMAIN)\$($env:USERNAME)" }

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

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $IsAdmin) {
    Write-Host ""
    Write-Host "[AVISO] Este modulo requer sessao executada como ADMINISTRADOR." -ForegroundColor Yellow
    Read-Host "Pressione ENTER para voltar ao menu"
    return
}

$UsuarioSessao = Get-LoggedInWindowsUser
$Usuario       = $UsuarioSessao.FullName
$HostLimpo     = Sanitize-FileNameSegment -Valor $Hostname
$UsuarioLimpo  = Sanitize-FileNameSegment -Valor $UsuarioSessao.Username

Write-Host "=== TI FORESEA N2 - INTUNE SYNC E BITLOCKER ===" -ForegroundColor Cyan
Write-Host ""
Write-Host "O que este modulo faz: verifica o agente Intune (IME), tenta o escrow da chave de recuperacao BitLocker, dispara a sincronizacao MDM na estacao e grava o relatorio em C:\temp." -ForegroundColor Gray
Write-Host ""

# [1/3] Servico Intune Management Extension (IME)
Write-Host "[1/3] Verificando e reiniciando servico IntuneManagementExtension..." -ForegroundColor Yellow
$ImeServico = Get-Service -Name "IntuneManagementExtension" -ErrorAction SilentlyContinue
$ImeStatus  = "Servico IntuneManagementExtension nao instalado nesta estacao"

if ($null -ne $ImeServico) {
    try {
        Restart-Service -Name "IntuneManagementExtension" -Force -ErrorAction Stop
        Start-Sleep -Seconds 2
        $ImeAtual   = Get-Service -Name "IntuneManagementExtension" -ErrorAction SilentlyContinue
        $EstadoText = if ($null -ne $ImeAtual) { $ImeAtual.Status } else { "Desconhecido" }
        $ImeStatus  = "Reiniciado com sucesso (Estado atual: $EstadoText)"
        Write-Host "  [OK] $ImeStatus" -ForegroundColor Green
    }
    catch {
        $ImeStatus = "Falha ao reiniciar IME: $($_.Exception.Message)"
        Write-Host "  [AVISO] $ImeStatus" -ForegroundColor Yellow
    }
}
else {
    Write-Host "  [INFO] $ImeStatus" -ForegroundColor Cyan
}

# [2/3] Escrow de chaves BitLocker (RecoveryPassword) em qualquer volume disponivel
Write-Host "`n[2/3] Verificando volumes BitLocker e chaves de recuperacao..." -ForegroundColor Yellow
$BitLockerResumo = New-Object System.Collections.Generic.List[string]

Import-Module -Name BitLocker -ErrorAction SilentlyContinue

$CmdGetBL    = Get-Command -Name "Get-BitLockerVolume" -ErrorAction SilentlyContinue
$CmdBackupBL = Get-Command -Name "BackupToAAD-BitLockerKeyProtector" -ErrorAction SilentlyContinue

if ($null -ne $CmdGetBL) {
    try {
        $VolumesBL = @(Get-BitLockerVolume -ErrorAction Stop | Sort-Object -Property MountPoint)
        if ($VolumesBL.Count -eq 0) {
            $msg = "Nenhum volume detectado pelo BitLocker nesta estacao."
            $BitLockerResumo.Add($msg)
            Write-Host "  [INFO] $msg" -ForegroundColor Cyan
        }
        else {
            foreach ($Vol in $VolumesBL) {
                $ProtetoresRP = @($Vol.KeyProtector | Where-Object { $_.KeyProtectorType -eq 'RecoveryPassword' })
                if ($ProtetoresRP.Count -gt 0) {
                    if ($null -ne $CmdBackupBL) {
                        foreach ($Kp in $ProtetoresRP) {
                            try {
                                BackupToAAD-BitLockerKeyProtector -MountPoint $Vol.MountPoint -KeyProtectorId $Kp.KeyProtectorId -ErrorAction Stop | Out-Null
                                $msg = "Volume $($Vol.MountPoint) | Protetor $($Kp.KeyProtectorId): Escrow enviado"
                                $BitLockerResumo.Add($msg)
                                Write-Host "  [OK] $msg" -ForegroundColor Green
                            }
                            catch {
                                $msg = "Volume $($Vol.MountPoint) | Protetor $($Kp.KeyProtectorId): Falha no escrow ($($_.Exception.Message))"
                                $BitLockerResumo.Add($msg)
                                Write-Host "  [AVISO] $msg" -ForegroundColor Yellow
                            }
                        }
                    }
                    else {
                        $msg = "Volume $($Vol.MountPoint): Protetor RecoveryPassword presente, mas cmdlet de backup AAD indisponivel"
                        $BitLockerResumo.Add($msg)
                        Write-Host "  [INFO] $msg" -ForegroundColor Cyan
                    }
                }
                else {
                    $msg = "Volume $($Vol.MountPoint): Protecao $($Vol.ProtectionStatus) | Sem chave RecoveryPassword"
                    $BitLockerResumo.Add($msg)
                    Write-Host "  [INFO] $msg" -ForegroundColor Cyan
                }
            }
        }
    }
    catch {
        $msg = "Erro ao consultar volumes BitLocker: $($_.Exception.Message)"
        $BitLockerResumo.Add($msg)
        Write-Host "  [AVISO] $msg" -ForegroundColor Yellow
    }
}
else {
    $msg = "Recurso/modulo BitLocker nao disponivel nesta estacao."
    $BitLockerResumo.Add($msg)
    Write-Host "  [INFO] $msg" -ForegroundColor Cyan
}

# [3/3] Sincronizacao MDM (PushLaunch / dmwappushservice)
Write-Host "`n[3/3] Disparando sincronizacao MDM..." -ForegroundColor Yellow
$MdmStatus = New-Object System.Collections.Generic.List[string]

$PushTask = Get-ScheduledTask -TaskName "PushLaunch" -ErrorAction SilentlyContinue
if ($null -ne $PushTask) {
    try {
        Start-ScheduledTask -InputObject $PushTask -ErrorAction Stop
        $msg = "Tarefa PushLaunch iniciada"
        $MdmStatus.Add($msg)
        Write-Host "  [OK] $msg" -ForegroundColor Green
    }
    catch {
        $msg = "Falha ao iniciar PushLaunch: $($_.Exception.Message)"
        $MdmStatus.Add($msg)
        Write-Host "  [AVISO] $msg" -ForegroundColor Yellow
    }
}
else {
    $msg = "Tarefa PushLaunch nao encontrada nesta estacao"
    $MdmStatus.Add($msg)
    Write-Host "  [INFO] $msg" -ForegroundColor Cyan
}

$PushSvc = Get-Service -Name "dmwappushservice" -ErrorAction SilentlyContinue
if ($null -ne $PushSvc) {
    try {
        if ($PushSvc.Status -ne 'Running') {
            Start-Service -Name "dmwappushservice" -ErrorAction Stop
        }
        $msg = "Servico dmwappushservice ativo ($($PushSvc.Status))"
        $MdmStatus.Add($msg)
        Write-Host "  [OK] $msg" -ForegroundColor Green
    }
    catch {
        $msg = "Aviso no dmwappushservice: $($_.Exception.Message)"
        $MdmStatus.Add($msg)
        Write-Host "  [AVISO] $msg" -ForegroundColor Yellow
    }
}

# Gravacao do relatorio em C:\temp
$PastaRelatorio = "C:\temp"
if (-not (Test-Path -LiteralPath $PastaRelatorio)) {
    New-Item -Path $PastaRelatorio -ItemType Directory -Force | Out-Null
}

$NomeLog    = "Relatório_Intune_BitLocker_Foresea - $HostLimpo - $UsuarioLimpo.txt"
$CaminhoLog = Join-Path -Path $PastaRelatorio -ChildPath $NomeLog

$LinhasLog = New-Object System.Collections.Generic.List[string]
$LinhasLog.Add("================================================================================")
$LinhasLog.Add("                   RELATORIO INTUNE SYNC E BITLOCKER                            ")
$LinhasLog.Add("================================================================================")
$LinhasLog.Add("Hostname         : $Hostname")
$LinhasLog.Add("Usuario Sessao   : $Usuario")
$LinhasLog.Add("Conta Execucao   : $UsuarioExec")
$LinhasLog.Add("Data / Hora      : $((Get-Date).ToString('dd/MM/yyyy HH:mm:ss'))")
$LinhasLog.Add("Servico IME      : $ImeStatus")
$LinhasLog.Add("--------------------------------------------------------------------------------")
$LinhasLog.Add("SINCRONIZACAO MDM:")
if ($MdmStatus.Count -gt 0) {
    foreach ($m in $MdmStatus) {
        $LinhasLog.Add(" - $m")
    }
}
else {
    $LinhasLog.Add(" - Nenhum componente MDM acionado")
}
$LinhasLog.Add("--------------------------------------------------------------------------------")
$LinhasLog.Add("BITLOCKER ESCROW:")
if ($BitLockerResumo.Count -gt 0) {
    foreach ($item in $BitLockerResumo) {
        $LinhasLog.Add(" - $item")
    }
}
else {
    $LinhasLog.Add(" - Nenhum registro")
}
$LinhasLog.Add("================================================================================")

$LinhasLog | Out-File -FilePath $CaminhoLog -Encoding UTF8 -Force

$DuracaoSeg = [Math]::Round(((Get-Date) - $InicioExecucao).TotalSeconds, 2)
Write-Host "`nResultado: Verificacao concluida em ${DuracaoSeg}s! -->> TI FORESEA N2 <<--" -ForegroundColor Green
Write-Host "Relatorio salvo em: $CaminhoLog" -ForegroundColor White
Read-Host "`nPressione ENTER para voltar ao menu"
