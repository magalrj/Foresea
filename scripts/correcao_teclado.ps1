#Requires -Version 5.1
<#
.SYNOPSIS
    Correcao Teclado Tecla "?" (Padrao ABNT2) - scripts/correcao_teclado.ps1
.DESCRIPTION
    Diagnostica os layouts de teclado ativos na sessao do usuario, configura
    Portugues (Brasil) com layout fisico ABNT2 (0416:00010416) como padrao,
    ajusta o registro HKCU:\Keyboard Layout\Preload e remove layouts conflitantes
    que desconfiguram a tecla "? / °" em notebooks corporativos.
#>

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

$InicioExecucao = Get-Date
$Hostname       = $env:COMPUTERNAME
$Usuario        = "$env:USERDOMAIN\$env:USERNAME"

Write-Host "=== TI FORESEA N2 - CORRECAO TECLADO TECLA '?' (ABNT2) ===" -ForegroundColor Cyan
Write-Host "Estacao: $Hostname | Usuario: $Usuario" -ForegroundColor Gray

# 1. Diagnostico atual dos layouts de teclado do usuario
Write-Host "`n[1/3] Verificando idiomas e layouts de teclado atuais..." -ForegroundColor Yellow
$ListaAtual = Get-WinUserLanguageList
foreach ($Lang in $ListaAtual) {
    Write-Host "  Idioma: $($Lang.LanguageTag) | Layouts: $($Lang.InputMethodTips -join ', ')" -ForegroundColor Gray
}

# 2. Aplicando layout Portugues (Brasil) - ABNT2 (0416:00010416)
Write-Host "`n[2/3] Configurando layout Portugues (Brasil - ABNT2)..." -ForegroundColor Yellow
try {
    $NovaLista = New-WinUserLanguageList -Language "pt-BR"
    $NovaLista[0].InputMethodTips.Clear()
    $NovaLista[0].InputMethodTips.Add("0416:00010416")
    Set-WinUserLanguageList -LanguageList $NovaLista -Force

    # Garante o Preload no registro do usuario atual (sem exigir Admin)
    $PreloadPath = "HKCU:\Keyboard Layout\Preload"
    if (-not (Test-Path -LiteralPath $PreloadPath)) {
        New-Item -Path $PreloadPath -Force | Out-Null
    }
    Set-ItemProperty -Path $PreloadPath -Name "1" -Value "00000416" -Force

    $SubstPath = "HKCU:\Keyboard Layout\Substitutes"
    if (-not (Test-Path -LiteralPath $SubstPath)) {
        New-Item -Path $SubstPath -Force | Out-Null
    }
    Set-ItemProperty -Path $SubstPath -Name "00000416" -Value "00010416" -Force

    Write-Host "  [OK] Layout ABNT2 (0416:00010416) aplicado com sucesso." -ForegroundColor Green
}
catch {
    Write-Host "  [ALERTA] Nao foi possivel atualizar via Set-WinUserLanguageList: $($_.Exception.Message)" -ForegroundColor Red
}

# 3. Validacao final do layout configurado
Write-Host "`n[3/3] Validando configuracao aplicada..." -ForegroundColor Yellow
$ListaFinal = Get-WinUserLanguageList
foreach ($Lang in $ListaFinal) {
    Write-Host "  Idioma Ativo: $($Lang.LanguageTag) | InputMethod: $($Lang.InputMethodTips -join ', ')" -ForegroundColor Green
}

Write-Host "`n[DICA] Teste agora a tecla '?' (AltGr + W ou tecla ao lado do Shift direito)." -ForegroundColor Cyan
Write-Host "[INFO] Caso algum aplicativo aberto ainda use o layout antigo, feche-o e abra novamente." -ForegroundColor Gray

$DuracaoSeg = [Math]::Round(((Get-Date) - $InicioExecucao).TotalSeconds, 2)
Write-Host "`nCorrecao de teclado concluida em ${DuracaoSeg}s! -->> TI FORESEA N2 <<--" -ForegroundColor Green
Read-Host "`nPressione ENTER para voltar ao menu"
