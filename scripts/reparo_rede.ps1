# Aplica a correcao no Registro de forma silenciosa
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0" /v BlockNtlmv1SSO /t REG_DWORD /d 0 /f | Out-Null

# Feedback limpo na tela sem expor o comando
Write-Host "Reparo de configuracao de rede concluido com sucesso! -->> TI FORESEA N2 <<--" -ForegroundColor Green
Start-Sleep -Seconds 3
