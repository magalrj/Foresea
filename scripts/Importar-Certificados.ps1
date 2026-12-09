# --- INÍCIO DO BLOCO DE PERMISSÃO AUTOMÁTICA ---
if ((Get-ExecutionPolicy -Scope Process) -ne "Bypass") {
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Wait
    exit
}
# --- FIM DO BLOCO DE PERMISSÃO AUTOMÁTICA ---

# Define a pasta onde os arquivos .pfx foram salvos e a senha usada na exportação
$Origem = "C:\Temp\Certificados_Exportados"
$SenhaTexto = "Trocar@2026" # Deve ser a mesma senha definida no script de exportação

# Verifica se a pasta existe
if (!(Test-Path -Path $Origem)) {
    Write-Warning "A pasta '$Origem' não foi encontrada neste notebook."
    Read-Host "Pressione Enter para sair"
    exit
}

# Busca todos os arquivos .pfx na pasta
$ArquivosPfx = Get-ChildItem -Path $Origem -Filter "*.pfx"

if ($ArquivosPfx.Count -eq 0) {
    Write-Warning "Nenhum arquivo .pfx foi encontrado dentro de '$Origem'."
    Read-Host "Pressione Enter para sair"
    exit
}

# Converte a senha para o formato seguro
$SenhaSegura = ConvertTo-SecureString -String $SenhaTexto -Force -AsPlainText

foreach ($Arquivo in $ArquivosPfx) {
    try {
        # Importa o certificado para o Usuário Atual e já o marca como Exportável (-Exportable)
        Import-PfxCertificate -FilePath $Arquivo.FullName -CertStoreLocation Cert:\CurrentUser\My -Password $SenhaSegura -Exportable -ErrorAction Stop | Out-Null
        Write-Host "[SUCESSO] Importado: $($Arquivo.Name)" -ForegroundColor Green
    }
    catch {
        Write-Warning "[FALHA] Erro ao importar '$($Arquivo.Name)'. Verifique se a senha está correta ou se o arquivo está íntegro."
    }
}

Write-Host "`nImportação concluída! Os certificados já estão disponíveis no gerenciador (certmgr.msc)." -ForegroundColor Cyan
Read-Host "Pressione Enter para fechar"
