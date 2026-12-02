
# ==============================================================================
# Descrição: Corrige caracteres "quadrados" (tofu) na tela de login Microsoft/Entra ID
# Ações: Limpa FontCache, exclui FNTCACHE.DAT e reseta o AAD.BrokerPlugin (WAM)
# ==============================================================================

# 1. Auto-elevação para Administrador
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Solicitando privilégios de Administrador..." -ForegroundColor Yellow
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit
}

Write-Host "=== Iniciando Reparo de Fontes e Autenticação Entra ID ===" -ForegroundColor Cyan

# 2. Parar serviços de Cache de Fontes
Write-Host "[1/4] Parando serviços de cache de fontes..." -ForegroundColor Yellow
Stop-Service -Name "FontCache" -Force -ErrorAction SilentlyContinue
Stop-Service -Name "FontCache3.0.0.0" -Force -ErrorAction SilentlyContinue

# 3. Limpar arquivos de cache corrompidos
Write-Host "[2/4] Limpando arquivos de cache antigos..." -ForegroundColor Yellow
Remove-Item -Path "$env:WinDir\ServiceProfiles\LocalService\AppData\Local\FontCache\*" -Force -Recurse -ErrorAction SilentlyContinue
Remove-Item -Path "$env:WinDir\System32\FNTCACHE.DAT" -Force -ErrorAction SilentlyContinue

# 4. Reiniciar serviço FontCache
Write-Host "[3/4] Reiniciando serviço FontCache..." -ForegroundColor Yellow
Start-Service -Name "FontCache" -ErrorAction SilentlyContinue

# 5. Redefinir o Broker de Identidade (WAM / Entra ID)
Write-Host "[4/4] Redefinindo pacote de autenticação Microsoft (AAD.BrokerPlugin)..." -ForegroundColor Yellow
Get-AppxPackage Microsoft.AAD.BrokerPlugin | Reset-AppxPackage -ErrorAction SilentlyContinue

Write-Host "`n[SUCESSO] Limpeza concluída! O cache será reconstruído ao reiniciar." -ForegroundColor Green

# 6. Solicitar reinicialização
$Resposta = Read-Host "`nDeseja reiniciar o computador agora para aplicar? (S/N)"
if ($Resposta -match "^[Ss]$") {
    Write-Host "Reiniciando em 5 segundos..." -ForegroundColor Cyan
    Start-Sleep -Seconds 5
    Restart-Computer -Force
}
else {
    Write-Host "Lembre-se de reiniciar o PC antes de testar o login novamente." -ForegroundColor Gray
    Pause
}
