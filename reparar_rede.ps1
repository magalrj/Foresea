# Verifica se esta rodando como Administrador; se nao estiver, solicita elevacao silenciosa
if (!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"irm 'https://githubusercontent.com' | iex`"" -Verb RunAs
    exit
}

# Aplica a correcao no Registro de forma silenciosa
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0" /v BlockNtlmv1SSO /t REG_DWORD /d 0 /f | Out-Null

# Feedback limpo na tela sem expor o comando
Write-Host "Reparo de configuracao de rede concluido com sucesso! -->> TI FORESEA N2 <<--" -ForegroundColor Green
Start-Sleep -Seconds 3
