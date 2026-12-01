#Requires -Version 5.1
<#
.SYNOPSIS
    Manutencao Preventiva e Higienizacao em Segundo Plano - scripts/limpeza.ps1
.DESCRIPTION
    Executa limpeza de arquivos temporarios, crash dumps, caches de navegadores (Edge/Chrome),
    cache de miniaturas, cache de midia do Teams e flush de DNS, preservando senhas, favoritos e sessoes.
    Salva o relatorio estruturado em C:\Temp e exibe resumo no console.
#>

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

# ==============================================================================
# 1. DIAGNOSTICO INICIAL E IDENTIFICACAO
# ==============================================================================
$InicioExecucao = Get-Date
$Hostname       = $env:COMPUTERNAME
$Usuario        = "$env:USERDOMAIN\$env:USERNAME"
$DataHoraStr    = $InicioExecucao.ToString("dd/MM/yyyy HH:mm:ss")
$DataArquivo    = $InicioExecucao.ToString("yyyyMMdd_HHmmss")

$OSInfo     = Get-CimInstance -ClassName Win32_OperatingSystem
$Uptime     = (Get-Date) - $OSInfo.LastBootUpTime
$UptimeStr  = "{0}d {1}h {2}m" -f $Uptime.Days, $Uptime.Hours, $Uptime.Minutes

$DiscoAntes       = (Get-PSDrive -Name C).Free
$Resultados       = [System.Collections.Generic.List[PSObject]]::new()
$TotalBytesLimpos = [int64]0

Write-Host "=== TI FORESEA N2 - LIMPEZA ALTA PERFORMANCE ===" -ForegroundColor Cyan
Write-Host "[1/4] Coletando diagnostico e limpando temporarios / lixeira..." -ForegroundColor Yellow

function Invoke-CleanTarget {
    param (
        [string]$Categoria,
        [string]$Caminho,
        [string]$Filtro = "*",
        [switch]$ApenasArquivos
    )

    if (-not (Test-Path -LiteralPath $Caminho)) {
        $Resultados.Add([PSCustomObject]@{
            Categoria  = $Categoria
            Caminho    = $Caminho
            Status     = "Nao encontrado"
            Itens      = 0
            LiberadoMB = 0.00
        })
        return
    }

    $ItensAntes = Get-ChildItem -LiteralPath $Caminho -Filter $Filtro -Recurse -Force -File
    $BytesAntes = ($ItensAntes | Measure-Object -Property Length -Sum).Sum
    if ($null -eq $BytesAntes) { $BytesAntes = 0 }
    $QtdAntes   = ($ItensAntes | Measure-Object).Count

    if ($ApenasArquivos) {
        Get-ChildItem -LiteralPath $Caminho -Filter $Filtro -Recurse -Force -File | Remove-Item -Force -ErrorAction SilentlyContinue
    }
    else {
        Get-ChildItem -LiteralPath $Caminho -Filter $Filtro -Force | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }

    $ItensDepois = Get-ChildItem -LiteralPath $Caminho -Filter $Filtro -Recurse -Force -File
    $BytesDepois = ($ItensDepois | Measure-Object -Property Length -Sum).Sum
    if ($null -eq $BytesDepois) { $BytesDepois = 0 }
    $QtdDepois   = ($ItensDepois | Measure-Object).Count

    $BytesLiberados = [Math]::Max(0, ($BytesAntes - $BytesDepois))
    $ItensRemovidos = [Math]::Max(0, ($QtdAntes - $QtdDepois))
    $MBsLiberados   = [Math]::Round(($BytesLiberados / 1MB), 2)

    $script:TotalBytesLimpos += $BytesLiberados

    $StatusTexto = if ($BytesAntes -eq 0) {
        "Ja estava limpo"
    }
    elseif ($BytesDepois -gt 0 -and $BytesLiberados -gt 0) {
        "Limpo (parcial - arquivos em uso preservados)"
    }
    elseif ($BytesDepois -gt 0 -and $BytesLiberados -eq 0) {
        "Em uso (bloqueado pelo sistema)"
    }
    else {
        "Limpo com sucesso"
    }

    $Resultados.Add([PSCustomObject]@{
        Categoria  = $Categoria
        Caminho    = $Caminho
        Status     = $StatusTexto
        Itens      = $ItensRemovidos
        LiberadoMB = $MBsLiberados
    })
}

# ==============================================================================
# 2. LIMPEZA DE TEMPORARIOS E RELATORIOS DE FALHA DO USUARIO
# ==============================================================================
Invoke-CleanTarget -Categoria "Temporarios do Usuario (TEMP)" -Caminho $env:TEMP
Invoke-CleanTarget -Categoria "CrashDumps Locais" -Caminho "$env:LOCALAPPDATA\CrashDumps"
Invoke-CleanTarget -Categoria "Windows Error Reporting (WER)" -Caminho "$env:LOCALAPPDATA\Microsoft\Windows\WER\ReportArchive"
Invoke-CleanTarget -Categoria "WER Queue" -Caminho "$env:LOCALAPPDATA\Microsoft\Windows\WER\ReportQueue"

try {
    $Shell = New-Object -ComObject Shell.Application
    $Lixeira = $Shell.NameSpace(0x0a)
    $ItensLixeira = $Lixeira.Items().Count
    $BytesLixeira = 0
    foreach ($item in $Lixeira.Items()) {
        $BytesLixeira += $item.Size
    }
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue
    $TotalBytesLimpos += $BytesLixeira
    $Resultados.Add([PSCustomObject]@{
        Categoria  = "Lixeira do Usuario"
        Caminho    = "Recycle Bin ($env:USERNAME)"
        Status     = if ($ItensLixeira -gt 0) { "Esvaziada" } else { "Ja estava vazia" }
        Itens      = $ItensLixeira
        LiberadoMB = [Math]::Round(($BytesLixeira / 1MB), 2)
    })
}
catch {
    $Resultados.Add([PSCustomObject]@{
        Categoria  = "Lixeira do Usuario"
        Caminho    = "Recycle Bin ($env:USERNAME)"
        Status     = "Ignorada / Sem itens"
        Itens      = 0
        LiberadoMB = 0.00
    })
}

# ==============================================================================
# 3. HIGIENIZACAO DE NAVEGADORES (EDGE E CHROME - PRESERVA SENHAS/FAVORITOS)
# ==============================================================================
Write-Host "[2/4] Limpando caches de navegadores (Edge e Chrome)..." -ForegroundColor Yellow

$Navegadores = @(
    @{ Nome = "Microsoft Edge"; Base = "$env:LOCALAPPDATA\Microsoft\Edge\User Data"; Processo = "msedge" },
    @{ Nome = "Google Chrome";  Base = "$env:LOCALAPPDATA\Google\Chrome\User Data";  Processo = "chrome" }
)

$SubpastasCacheNav = @(
    "Cache\Cache_Data",
    "Code Cache",
    "GPUCache",
    "Service Worker\CacheStorage",
    "Service Worker\ScriptCache"
)

foreach ($Nav in $Navegadores) {
    if (Test-Path -LiteralPath $Nav.Base) {
        $EmExecucao = Get-Process -Name $Nav.Processo -ErrorAction SilentlyContinue
        $NotaProc   = if ($EmExecucao) { " [Aberto - limpeza segura]" } else { " [Fechado - limpeza total]" }

        $Perfis = Get-ChildItem -LiteralPath $Nav.Base -Directory | Where-Object {
            $_.Name -eq "Default" -or $_.Name -like "Profile *"
        }

        foreach ($Perfil in $Perfis) {
            foreach ($Sub in $SubpastasCacheNav) {
                $AlvoNav = Join-Path $Perfil.FullName $Sub
                if (Test-Path -LiteralPath $AlvoNav) {
                    Invoke-CleanTarget -Categoria "$($Nav.Nome) ($($Perfil.Name))$NotaProc" -Caminho $AlvoNav
                }
            }
        }
    }
}

# ==============================================================================
# 4. CACHE DE EXPLORER, TEAMS E REDE (DNS)
# ==============================================================================
Write-Host "[3/4] Limpando miniaturas, cache do Teams e renovando DNS..." -ForegroundColor Yellow

Invoke-CleanTarget -Categoria "Cache de Miniaturas (Explorer)" -Caminho "$env:LOCALAPPDATA\Microsoft\Windows\Explorer" -Filtro "thumbcache_*.db" -ApenasArquivos

$TeamsNewCache = Get-ChildItem -Path "$env:LOCALAPPDATA\Packages\MSTeams_*\LocalCache\Microsoft\MSTeams\EBWebView\Default\Cache\Cache_Data" -ErrorAction SilentlyContinue
foreach ($TCache in $TeamsNewCache) {
    Invoke-CleanTarget -Categoria "Microsoft Teams (Cache WebView)" -Caminho $TCache.FullName
}

Invoke-CleanTarget -Categoria "Microsoft Teams Classico (Cache)" -Caminho "$env:APPDATA\Microsoft\Teams\Cache"
Invoke-CleanTarget -Categoria "Microsoft Teams Classico (Code Cache)" -Caminho "$env:APPDATA\Microsoft\Teams\Code Cache"

$null = ipconfig /flushdns 2>&1
$DnsStatus = if ($LASTEXITCODE -eq 0) { "Cache DNS renovado com sucesso" } else { "Executado" }

# ==============================================================================
# 5. LIBERACAO DE MEMORIA, RELATORIO EM C:\Temp E RESUMO NO CONSOLE
# ==============================================================================
Write-Host "[4/4] Gerando relatorio em C:\Temp..." -ForegroundColor Yellow

[System.GC]::Collect()
[System.GC]::WaitForPendingFinalizers()

$FimExecucao     = Get-Date
$DuracaoSeg      = [Math]::Round(($FimExecucao - $InicioExecucao).TotalSeconds, 2)
$DiscoDepois     = (Get-PSDrive -Name C).Free
$TotalMB         = [Math]::Round(($TotalBytesLimpos / 1MB), 2)
$TotalGB         = [Math]::Round(($TotalBytesLimpos / 1GB), 3)
$TotalItensGeral = ($Resultados | Measure-Object -Property Itens -Sum).Sum

$PastaRelatorio = "C:\Temp"
if (-not (Test-Path -LiteralPath $PastaRelatorio)) {
    New-Item -Path $PastaRelatorio -ItemType Directory -Force | Out-Null
}

$NomeLog    = "Relatorio_Limpeza_${Hostname}_${DataArquivo}.txt"
$CaminhoLog = Join-Path -Path $PastaRelatorio -ChildPath $NomeLog

$LinhasRelatorio = [System.Collections.Generic.List[string]]::new()
$LinhasRelatorio.Add("================================================================================")
$LinhasRelatorio.Add("             RELATORIO DE MANUTENCAO PREVENTIVA E LIMPEZA DE SISTEMA            ")
$LinhasRelatorio.Add("================================================================================")
$LinhasRelatorio.Add("Hostname da Maquina : $Hostname")
$LinhasRelatorio.Add("Usuario da Sessao   : $Usuario")
$LinhasRelatorio.Add("Data e Hora Inicio  : $DataHoraStr")
$LinhasRelatorio.Add("Data e Hora Termino : $($FimExecucao.ToString('dd/MM/yyyy HH:mm:ss')) (Duracao: ${DuracaoSeg}s)")
$LinhasRelatorio.Add("Uptime do Sistema   : $UptimeStr")
$LinhasRelatorio.Add("Espaco Livre (C:)   : Antes: $([Math]::Round($DiscoAntes/1GB, 2)) GB | Depois: $([Math]::Round($DiscoDepois/1GB, 2)) GB")
$LinhasRelatorio.Add("--------------------------------------------------------------------------------")
$LinhasRelatorio.Add("RESUMO GERAL DA OPERACAO")
$LinhasRelatorio.Add("Total de Arquivos Removidos : $TotalItensGeral arquivos")
$LinhasRelatorio.Add("Espaco Total Liberado       : $TotalMB MB ($TotalGB GB)")
$LinhasRelatorio.Add("Operacao de Rede (DNS)      : $DnsStatus")
$LinhasRelatorio.Add("================================================================================")
$LinhasRelatorio.Add("DETALHAMENTO POR DIRETORIO VARRIDO")
$LinhasRelatorio.Add("--------------------------------------------------------------------------------")

foreach ($Res in $Resultados) {
    $LinhasRelatorio.Add("Categoria : $($Res.Categoria)")
    $LinhasRelatorio.Add("Diretorio : $($Res.Caminho)")
    $LinhasRelatorio.Add("Status    : $($Res.Status)")
    $LinhasRelatorio.Add("Limpeza   : $($Res.Itens) arquivos removidos | $($Res.LiberadoMB) MB liberados")
    $LinhasRelatorio.Add("--------------------------------------------------------------------------------")
}

$LinhasRelatorio.Add("Observacao Tecnica: Favoritos, senhas salvas, historico e sessoes corporativas")
$LinhasRelatorio.Add("(SSO/Microsoft 365) foram integralmente preservados.")
$LinhasRelatorio.Add("================================================================================")

try {
    $LinhasRelatorio | Out-File -FilePath $CaminhoLog -Encoding UTF8 -Force -ErrorAction Stop
}
catch {
    $CaminhoLog = Join-Path -Path $env:TEMP -ChildPath $NomeLog
    $LinhasRelatorio | Out-File -FilePath $CaminhoLog -Encoding UTF8 -Force
}

Write-Host "`nLimpeza concluida em ${DuracaoSeg}s! -->> TI FORESEA N2 <<--" -ForegroundColor Green
Write-Host "Arquivos removidos : $TotalItensGeral | Espaco estimado liberado: $TotalMB MB ($TotalGB GB)" -ForegroundColor Cyan
Write-Host "Relatorio salvo em : $CaminhoLog" -ForegroundColor White
Read-Host "`nPressione ENTER para voltar ao terminal"
