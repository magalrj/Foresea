# --- INÍCIO DO BLOCO DE PERMISSÃO AUTOMÁTICA ---
if ((Get-ExecutionPolicy -Scope Process) -ne "Bypass") {
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Wait
    exit
}
# --- FIM DO BLOCO DE PERMISSÃO AUTOMÁTICA ---

# Define o diretório de destino e a senha padrão para os arquivos .pfx
$Destino = "C:\Temp\Certificados_Exportados"
$SenhaTexto = "Trocar@2026" # Altere esta senha conforme sua preferência

# Cria a pasta de destino caso não exista
if (!(Test-Path -Path $Destino)) {
    New-Item -ItemType Directory -Path $Destino -Force | Out-Null
}

# Converte a senha para o formato seguro exigido pelo PowerShell
$SenhaSegura = ConvertTo-SecureString -String $SenhaTexto -Force -AsPlainText

# Busca todos os certificados pessoais do usuário atual que possuem chave privada
$Certificados = Get-ChildItem -Path Cert:\CurrentUser\My | Where-Object { $_.HasPrivateKey -eq $true }

if ($Certificados.Count -eq 0) {
    Write-Warning "Nenhum certificado com chave privada foi encontrado para este usuário."
    Read-Host "Pressione Enter para sair"
    exit
}

foreach ($Cert in $Certificados) {
    # Limpa o nome do titular para evitar caracteres inválidos no nome do arquivo
    $NomeLimpo = ($Cert.Subject -split ",")[0] -replace "CN=", "" -replace '[\\/:*?"<>|]', "_"
    $DataValidade = $Cert.NotAfter.ToString("yyyy-MM-dd")
    $CaminhoArquivo = Join-Path -Path $Destino -ChildPath "$($NomeLimpo)_ValidoAte_$($DataValidade)_$($Cert.Thumbprint.Substring(0,6)).pfx"

    try {
        Export-PfxCertificate -Cert $Cert -FilePath $CaminhoArquivo -Password $SenhaSegura -ErrorAction Stop | Out-Null
        Write-Host "[SUCESSO] Exportado: $CaminhoArquivo" -ForegroundColor Green
    }
    catch {
        Write-Warning "[FALHA] Não foi possível exportar '$NomeLimpo'. Motivo: Chave marcada como não exportável ou Token A3."
    }
}

Write-Host "`nProcesso concluído! Verifique os arquivos na pasta: $Destino" -ForegroundColor Cyan
Read-Host "Pressione Enter para fechar"
