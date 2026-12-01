#Requires -Version 5.1
$ErrorActionPreference = 'Continue'

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# 1. Solicita elevacao de Administrador presencialmente caso ainda nao esteja elevado
if (-not $IsAdmin) {
    Write-Host "[INFO] Solicitando elevacao de Administrador (UAC) para reparo de rede corporativa..." -ForegroundColor Yellow
    $remoteUrl = "https://raw.githubusercontent.com/magalrj/Foresea/main/scripts/reparo_rede.ps1?v=$(Get-Random)"
    try {
        Start-Process -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"& ([scriptblock]::Create((irm '$remoteUrl')))`"" -Verb RunAs -Wait | Out-Null
    }
    catch {
        Write-Host "[ERRO] Elevacao cancelada ou nao autorizada: $($_.Exception.Message)" -ForegroundColor Red
        Start-Sleep -Seconds 3
    }
    return
}

Clear-Host
Write-Host "=== TI FORESEA N2 - REPARO DE REDE CORPORATIVA / WI-FI ===" -ForegroundColor Cyan

# 2. Ajuste da chave MSV1_0 (BlockNtlmv1SSO)
Write-Host "[1/4] Verificando e aplicando ajuste em HKLM\...\MSV1_0 (BlockNtlmv1SSO)..." -ForegroundColor Yellow
$RegPath   = "HKLM\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0"
$ValueName = "BlockNtlmv1SSO"

reg.exe add $RegPath /v $ValueName /t REG_DWORD /d 0 /f | Out-Null
if ($LASTEXITCODE -eq 0) {
    Write-Host "  [OK] $ValueName definido como 0." -ForegroundColor Green
}
else {
    Write-Host "  [AVISO] Falha ao gravar $ValueName (Codigo: $LASTEXITCODE)." -ForegroundColor Red
}

# 3. Limpeza de caches de rede (DNS, ARP, NetBIOS)
Write-Host "[2/4] Limpando caches de DNS, ARP e NetBIOS..." -ForegroundColor Yellow
ipconfig /flushdns | Out-Null
arp -d * 2>$null
nbtstat -R 2>$null | Out-Null
Write-Host "  [OK] Caches de rede limpos." -ForegroundColor Green

# 4. Reset de pilha TCP/IP e Winsock
Write-Host "[3/4] Executando reset de Winsock e pilha IP..." -ForegroundColor Yellow
netsh winsock reset | Out-Null
netsh int ip reset | Out-Null
Write-Host "  [OK] Winsock e IP resetados." -ForegroundColor Green

# 5. Reinicio de servicos de rede, Wi-Fi e DHCP/DNS
Write-Host "[4/4] Reiniciando servicos de conectividade (WlanSvc, Wcmsvc, Dhcp, Dnscache)..." -ForegroundColor Yellow
$servicos = @("WlanSvc", "Wcmsvc", "Dhcp", "Dnscache")
foreach ($svc in $servicos) {
    $objSvc = Get-Service -Name $svc -ErrorAction SilentlyContinue
    if ($objSvc -and $objSvc.Status -eq 'Running') {
        Restart-Service -Name $svc -Force -ErrorAction SilentlyContinue
        Write-Host "  [OK] Servico $svc reiniciado." -ForegroundColor Green
    }
}

Write-Host "`nReparo de rede corporativa concluido! -->> TI FORESEA N2 - Bom trabalho! <<--" -ForegroundColor Green
Write-Host "Nota: Caso a rede corporativa exija nova autenticacao 802.1X ou reinicio completo, reconecte o Wi-Fi/cabo ou reinicie o notebook." -ForegroundColor Cyan
Read-Host "`nPressione ENTER para encerrar"
