$ErrorActionPreference = 'Stop'

# 1. Reiniciar o serviço Intune Management Extension (IME)
Write-Host "Reiniciando o serviço IntuneManagementExtension..." -ForegroundColor Cyan
Restart-Service -Name "IntuneManagementExtension" -Force
(Get-Service -Name "IntuneManagementExtension").Status

# 2. Verificar o BitLocker e forçar o backup (escrow) da chave de recuperação no Entra ID/Intune
Write-Host "Verificando protetores do BitLocker no volume C:..." -ForegroundColor Cyan
$blVolume = Get-BitLockerVolume -MountPoint "C:"
$recoveryProtector = $blVolume.KeyProtector | Where-Object { $_.KeyProtectorType -eq 'RecoveryPassword' }

if ($recoveryProtector) {
    foreach ($kp in $recoveryProtector) {
        Write-Host "Enviando RecoveryPassword ID $($kp.KeyProtectorId) para o Entra ID/Intune..." -ForegroundColor Yellow
        BackupToAAD-BitLockerKeyProtector -MountPoint "C:" -KeyProtectorId $kp.KeyProtectorId
    }
} else {
    Write-Warning "Nenhuma RecoveryPassword encontrada em C:. Verifique se o BitLocker está ativo com Get-BitLockerVolume."
}

# 3. Forçar o ciclo de sincronização MDM/Intune
Write-Host "Disparando sincronização MDM (PushLaunch)..." -ForegroundColor Cyan
Get-ScheduledTask -TaskPath "\Microsoft\Windows\EnterpriseMgmt\*" |
    Where-Object { $_.TaskName -eq "PushLaunch" } |
    Start-ScheduledTask

Write-Host "Concluído. Aguarde 1 a 2 minutos e atualize o dispositivo no portal do Intune." -ForegroundColor Green
