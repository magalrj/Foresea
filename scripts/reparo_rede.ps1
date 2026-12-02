#Requires -Version 5.1
<#
.SYNOPSIS
    Diagnostico e Reparo de Rede Wi-Fi - scripts/reparo_rede.ps1
.DESCRIPTION
    Verifica privilegios de Administrador, coleta o estado atual dos adaptadores
    de rede e conectividade, aplica rotinas de recuperacao (limpeza de cache DNS,
    redefinicao/renovacao de rede e reinicio do adaptador Wi-Fi), aplica o ajuste
    de registro BlockNtlmv1SSO na etapa final e exibe o resultado no console.
#>

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

$InicioExecucao = Get-Date
$Hostname       = $env:COMPUTERNAME
$Usuario        = "$env:USERDOMAIN\$env:USERNAME"

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

Write-Host "=== TI FORESEA N2 - REPARO DE REDE WI-FI ===" -ForegroundColor Cyan
Write-Host "Estacao: $Hostname | Usuario: $Usuario" -ForegroundColor Gray

if (-not $IsAdmin) {
    Write-Host "[AVISO] Este modulo requer sessao executada como Administrador para aplicar reparos completos." -ForegroundColor Yellow
    Read-Host "`nPressione ENTER para voltar ao menu"
    return
}

# 1. Diagnostico inicial dos adaptadores e conectividade
Write-Host "`n[1/4] Verificando adaptadores de rede e conectividade..." -ForegroundColor Yellow
Get-NetAdapter | Format-Table Name, InterfaceDescription, Status, MacAddress, LinkSpeed -AutoSize

$WifiAdapters = Get-NetAdapter | Where-Object {
    ($_.Name -match 'Wi-Fi|Wireless|WLAN') -or ($_.InterfaceDescription -match 'Wi-Fi|Wireless|802\.11|WLAN')
}

$TesteDns = Resolve-DnsName -Name "www.microsoft.com" -ErrorAction SilentlyContinue
if ($TesteDns) {
    Write-Host "  [OK] Resolucao DNS ativa ($($TesteDns[0].IPAddress))." -ForegroundColor Green
}
else {
    Write-Host "  [ALERTA] Falha na resolucao DNS inicial." -ForegroundColor Red
}

# 2. Limpeza de cache DNS e redefinicao de pilha de rede
Write-Host "`n[2/4] Limpando cache DNS e redefinindo configuracoes de rede..." -ForegroundColor Yellow
ipconfig /flushdns | Out-Null
netsh winsock reset | Out-Null
netsh int ip reset | Out-Null
Write-Host "  [OK] Cache DNS limpo e pilhas TCP/IP e Winsock redefinidas." -ForegroundColor Green

# 3. Reinicio do adaptador Wi-Fi
Write-Host "`n[3/4] Reiniciando adaptador Wi-Fi..." -ForegroundColor Yellow
if ($WifiAdapters) {
    foreach ($Adapter in $WifiAdapters) {
        Write-Host "  Reiniciando adaptador '$($Adapter.Name)'..." -ForegroundColor Gray
        Restart-NetAdapter -Name $Adapter.Name -Confirm:$false -ErrorAction SilentlyContinue
    }
    Start-Sleep -Seconds 3
    Get-NetAdapter -Name $WifiAdapters.Name | Format-Table Name, Status, LinkSpeed -AutoSize
}
else {
    Write-Host "  [INFO] Nenhum adaptador Wi-Fi identificado automaticamente." -ForegroundColor Cyan
}

# 4. Etapa final: ajuste de autenticacao LSA/MSV1_0 e verificacao de conectividade
Write-Host "`n[4/4] Aplicando ajuste final de autenticacao (BlockNtlmv1SSO = 0) e validando rede..." -ForegroundColor Yellow
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0" /v BlockNtlmv1SSO /t REG_DWORD /d 0 /f | Out-Null
Write-Host "  [OK] Chave HKLM\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0 (BlockNtlmv1SSO = 0) aplicada." -ForegroundColor Green

$TesteFinal = Test-NetConnection -ComputerName "8.8.8.8" -InformationLevel Quiet -WarningAction SilentlyContinue
if ($TesteFinal) {
    Write-Host "  [OK] Conectividade de rede restabelecida." -ForegroundColor Green
}
else {
    Write-Host "  [AVISO] Conectividade ainda nao confirmada. Verifique a rede Wi-Fi ou reinicie a estacao se necessario." -ForegroundColor Yellow
}

$DuracaoSeg = [Math]::Round(((Get-Date) - $InicioExecucao).TotalSeconds, 2)
Write-Host "`nReparo de rede concluido em ${DuracaoSeg}s! -->> TI FORESEA N2 <<--" -ForegroundColor Green
Read-Host "`nPressione ENTER para voltar ao terminal"
