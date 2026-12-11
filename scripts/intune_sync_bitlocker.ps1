#Requires -Version 5.1
<#
.SYNOPSIS
    Sincronizacao MDM / Intune e Escrow de Chaves BitLocker - scripts/intune_sync_bitlocker.ps1
.DESCRIPTION
    Descricao do que este codigo realiza:
    1. Reinicia o servico IntuneManagementExtension (IME) e exibe seu status atual.
    2. Consulta os protetores do BitLocker no volume C: e envia as chaves do tipo
       RecoveryPassword (escrow) para o Entra ID / Intune via
       BackupToAAD-BitLockerKeyProtector.
    3. Dispara o ciclo de sincronizacao MDM/Intune executando a tarefa agendada
       PushLaunch localizada em \Microsoft\Windows\EnterpriseMgmt\*.
#>

$ErrorActionPreference = 'Stop'

Write-Host "================================================================================" -ForegroundColor Cyan
Write-Host " TI FORESEA N2 - INTUNE SYNC E BITLOCKER" -ForegroundColor White
Write-Host "================================================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "O que este codigo realiza: reinicia o servico IntuneManagementExtension, envia a chave de recuperacao do BitLocker (C:) para o Entra ID/Intune e dispara a tarefa PushLaunch para sincronizacao MDM." -ForegroundColor Gray
Write-Host ""

# ==============================================================================
# 1. REINICIAR O SERVICO INTUNE MANAGEMENT EXTENSION (IME)
# ==============================================================================
Write-Host "[Progresso 1/3 - 33%] Reiniciando o serviço IntuneManagementExtension..." -ForegroundColor Cyan
Write-Host "  -> Técnico: aguarde enquanto o agente IME é reiniciado para destravar políticas pendentes." -ForegroundColor DarkGray
Restart-Service -Name "IntuneManagementExtension" -Force
$imeStatus = (Get-Service -Name "IntuneManagementExtension").Status
Write-Host "  -> Técnico: etapa 1/3 concluída. Status atual do IME: $imeStatus." -ForegroundColor Green
Write-Host ""

# ==============================================================================
# 2. VERIFICAR BITLOCKER E FORCAR ESCROW DA CHAVE NO ENTRA ID / INTUNE
# ==============================================================================
Write-Host "[Progresso 2/3 - 66%] Verificando protetores do BitLocker no volume C:..." -ForegroundColor Cyan
Write-Host "  -> Técnico: validando se há RecoveryPassword ativa no volume C: para enviar ao Entra ID/Intune." -ForegroundColor DarkGray
$blVolume = Get-BitLockerVolume -MountPoint "C:"
$recoveryProtector = $blVolume.KeyProtector | Where-Object { $_.KeyProtectorType -eq 'RecoveryPassword' }

if ($recoveryProtector) {
    foreach ($kp in $recoveryProtector) {
        Write-Host "  -> Técnico: enviando RecoveryPassword ID $($kp.KeyProtectorId) para o Entra ID/Intune..." -ForegroundColor Yellow
        BackupToAAD-BitLockerKeyProtector -MountPoint "C:" -KeyProtectorId $kp.KeyProtectorId
    }
    Write-Host "  -> Técnico: etapa 2/3 concluída. Chave(s) de recuperação enviada(s) para o Entra ID/Intune." -ForegroundColor Green
}
else {
    Write-Warning "Nenhuma RecoveryPassword encontrada em C:. Verifique se o BitLocker está ativo com Get-BitLockerVolume."
    Write-Host "  -> Técnico: etapa 2/3 concluída com aviso. Confirme se a criptografia do C: já foi finalizada antes de repetir." -ForegroundColor Yellow
}
Write-Host ""

# ==============================================================================
# 3. FORCAR O CICLO DE SINCRONIZACAO MDM / INTUNE (PUSHLAUNCH)
# ==============================================================================
Write-Host "[Progresso 3/3 - 90%] Disparando sincronização MDM (PushLaunch)..." -ForegroundColor Cyan
Write-Host "  -> Técnico: acionando a tarefa PushLaunch em \Microsoft\Windows\EnterpriseMgmt\* para forçar o check-in com o Intune." -ForegroundColor DarkGray
Get-ScheduledTask -TaskPath "\Microsoft\Windows\EnterpriseMgmt\*" |
    Where-Object { $_.TaskName -eq "PushLaunch" } |
    Start-ScheduledTask
Write-Host "  -> Técnico: etapa 3/3 concluída. Disparo MDM enviado com sucesso." -ForegroundColor Green
Write-Host ""

# ==============================================================================
# CONCLUSAO DO PROCESSO (100%)
# ==============================================================================
Write-Host "[Progresso 3/3 - 100%] Processo finalizado." -ForegroundColor Green
Write-Host "  -> Técnico: orientação para atendimento — aguarde 1 a 2 minutos, atualize o dispositivo no portal do Intune/Entra ID e confira o backup da chave." -ForegroundColor White
Write-Host ""
Write-Host "Concluído. Aguarde 1 a 2 minutos e atualize o dispositivo no portal do Intune. Suporte N2 Foresea agradece a confiança a paciência." -ForegroundColor Green
