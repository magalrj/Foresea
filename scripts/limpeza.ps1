#Requires -Version 5.1
<#
.SYNOPSIS
    Limpeza de Temporarios e Cache com Relatorio Profissional em C:\Temp - scripts/limpeza.ps1
.DESCRIPTION
    Executa limpeza segura de arquivos temporarios e caches da estacao e do
    perfil do usuario (compativel com execucao em memoria via Invoke-Expression,
    Usuario Padrao e Administrador) e gera um relatorio tecnico estruturado em
    C:\Temp para o usuario logado na sessao do Windows.
#>

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

$InicioExecucao = Get-Date
$Hostname       = $env:COMPUTERNAME
$UsuarioExec    = if ([string]::IsNullOrWhiteSpace($env:USERDOMAIN)) { $env:USERNAME } else { "$env:USERDOMAIN\$env:USERNAME" }
$IsAdmin        = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# Identifica o usuario interativo logado na sessao do Windows (via explorer.exe), com fallback para $env:USERNAME
function Get-InteractiveSessionUser {
    try {
        $ExplorerProc = Get-CimInstance -ClassName Win32_Process -Filter "Name = 'explorer.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $ExplorerProc) {
            $Owner = Invoke-CimMethod -InputObject $ExplorerProc -MethodName GetOwner -ErrorAction SilentlyContinue
            if ($null -ne $Owner -and -not [string]::IsNullOrWhiteSpace($Owner.User)) {
                $Dom = if ([string]::IsNullOrWhiteSpace($Owner.Domain)) { "" } else { "$($Owner.Domain)\" }
                return [PSCustomObject]@{
                    Username = $Owner.User
                    FullName = "$Dom$($Owner.User)"
                    Fonte    = "Sessao Interativa (explorer.exe)"
                }
            }
        }
    }
    catch { }

    return [PSCustomObject]@{
        Username = $env:USERNAME
        FullName = $UsuarioExec
        Fonte    = "Variavel de Ambiente da Sessao"
    }
}

$SessaoUser   = Get-InteractiveSessionUser
$UsuarioAlvo  = $SessaoUser.Username
$UsuarioLimpo = ($UsuarioAlvo -replace '[^a-zA-Z0-9._-]', '_')

# Caminho obrigatorio em C:\Temp
$PastaRelatorio         = "C:\Temp"
$StampArquivo           = $InicioExecucao.ToString("yyyyMMdd_HHmmss")
$CaminhoRelatorio       = "$PastaRelatorio\Foresea_Relatorio_Limpeza_${UsuarioLimpo}_${StampArquivo}.txt"
$CaminhoUltimoRelatorio = "$PastaRelatorio\Foresea_Ultimo_Relatorio_${UsuarioLimpo}.txt"

function Ensure-ForeseaTempFolder {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FolderPath,
        [Parameter(Mandatory = $true)]
        [string]$TargetAccount
    )

    try {
        if (-not (Test-Path -LiteralPath $FolderPath)) {
            New-Item -Path $FolderPath -ItemType Directory -Force -ErrorAction Stop | Out-Null
        }

        # Garante permissao de modificacao para o usuario alvo da sessao se possivel
        if (-not [string]::IsNullOrWhiteSpace($TargetAccount)) {
            $Acl = Get-Acl -LiteralPath $FolderPath -ErrorAction SilentlyContinue
            if ($null -ne $Acl) {
                $Rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                    $TargetAccount,
                    "Modify",
                    "ContainerInherit,ObjectInherit",
                    "None",
                    "Allow"
                )
                $Acl.AddAccessRule($Rule)
                Set-Acl -LiteralPath $FolderPath -AclObject $Acl -ErrorAction SilentlyContinue
            }
        }

        # Teste real de escrita e remocao de arquivo de verificacao
        $ArquivoTeste = "$FolderPath\.foresea_write_test_$([guid]::NewGuid().ToString('N')).tmp"
        [System.IO.File]::WriteAllText($ArquivoTeste, "ok", [System.Text.Encoding]::UTF8)
        Remove-Item -LiteralPath $ArquivoTeste -Force -ErrorAction SilentlyContinue
        return $true
    }
    catch {
        return $false
    }
}

function Get-SafeFolderBytes {
    param([string]$TargetPath)

    if ([string]::IsNullOrWhiteSpace($TargetPath) -or -not (Test-Path -LiteralPath $TargetPath)) {
        return 0L
    }

    try {
        $Soma = (Get-ChildItem -LiteralPath $TargetPath -Recurse -Force -File -ErrorAction SilentlyContinue |
            Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum
        if ($null -eq $Soma) { return 0L }
        return [int64]$Soma
    }
    catch {
        return 0L
    }
}

function Invoke-LimpezaItem {
    param(
        [string]$Categoria,
        [string]$Item,
        [string]$Caminho,
        [bool]$ExigeAdmin = $false
    )

    if ($ExigeAdmin -and -not $IsAdmin) {
        Write-Host "  [IGNORADO] $Item (requer sessao Administrador)" -ForegroundColor Cyan
        return [PSCustomObject]@{
            Categoria   = $Categoria
            Item        = $Item
            Caminho     = $Caminho
            Status      = "IGNORADO (SEM ADMIN)"
            AntesMB     = 0
            DepoisMB    = 0
            LiberadoMB  = 0
            LiberadoB   = 0L
        }
    }

    if ([string]::IsNullOrWhiteSpace($Caminho) -or -not (Test-Path -LiteralPath $Caminho)) {
        Write-Host "  [AUSENTE]  $Item" -ForegroundColor DarkGray
        return [PSCustomObject]@{
            Categoria   = $Categoria
            Item        = $Item
            Caminho     = $Caminho
            Status      = "CAMINHO INEXISTENTE"
            AntesMB     = 0
            DepoisMB    = 0
            LiberadoMB  = 0
            LiberadoB   = 0L
        }
    }

    $AntesBytes = Get-SafeFolderBytes -TargetPath $Caminho

    Get-ChildItem -LiteralPath $Caminho -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
        }
        catch { }
    }

    $DepoisBytes   = Get-SafeFolderBytes -TargetPath $Caminho
    $LiberadoBytes = [Math]::Max(0L, ($AntesBytes - $DepoisBytes))
    $AntesMB       = [Math]::Round(($AntesBytes / 1MB), 2)
    $DepoisMB      = [Math]::Round(($DepoisBytes / 1MB), 2)
    $LiberadoMB    = [Math]::Round(($LiberadoBytes / 1MB), 2)

    Write-Host "  [CONCLUIDO] $Item -> ${LiberadoMB} MB liberados" -ForegroundColor Green

    return [PSCustomObject]@{
        Categoria   = $Categoria
        Item        = $Item
        Caminho     = $Caminho
        Status      = "CONCLUIDO"
        AntesMB     = $AntesMB
        DepoisMB    = $DepoisMB
        LiberadoMB  = $LiberadoMB
        LiberadoB   = $LiberadoBytes
    }
}

$ModoExecucao = if ($IsAdmin) { "ADMINISTRADOR (Elevado)" } else { "USUARIO PADRAO" }
$Resultados   = New-Object System.Collections.Generic.List[object]

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "        TI FORESEA N2 - LIMPEZA DE TEMPORARIOS E CACHE (RELATORIO)     " -ForegroundColor White
Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "Estacao            : $Hostname" -ForegroundColor Gray
Write-Host "Usuario Sessao     : $($SessaoUser.FullName) [$($SessaoUser.Fonte)]" -ForegroundColor Gray
Write-Host "Usuario Execucao   : $UsuarioExec" -ForegroundColor Gray
Write-Host "Privilegio Sessao  : $ModoExecucao" -ForegroundColor Gray
Write-Host "Destino Relatorio  : $CaminhoRelatorio" -ForegroundColor Gray

# [1/3] Perfil do Usuario
Write-Host "`n[1/3] Processando arquivos temporarios do perfil do usuario..." -ForegroundColor Yellow
$Resultados.Add((Invoke-LimpezaItem -Categoria "Perfil Usuario" -Item "TEMP do Usuario (%TEMP%)" -Caminho $env:TEMP)) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Perfil Usuario" -Item "Cache INetCache" -Caminho "$env:LOCALAPPDATA\Microsoft\Windows\INetCache")) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Perfil Usuario" -Item "CrashDumps" -Caminho "$env:LOCALAPPDATA\CrashDumps")) | Out-Null

# [2/3] Navegadores e Comunicacao
Write-Host "`n[2/3] Processando caches de navegadores e comunicacao..." -ForegroundColor Yellow
$Resultados.Add((Invoke-LimpezaItem -Categoria "Aplicativos" -Item "Microsoft Edge - Cache" -Caminho "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\Cache\Cache_Data")) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Aplicativos" -Item "Microsoft Edge - Code Cache" -Caminho "$env:LOCALAPPDATA\Microsoft\Edge\User Data\Default\Code Cache")) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Aplicativos" -Item "Google Chrome - Cache" -Caminho "$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Cache\Cache_Data")) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Aplicativos" -Item "Google Chrome - Code Cache" -Caminho "$env:LOCALAPPDATA\Google\Chrome\User Data\Default\Code Cache")) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Aplicativos" -Item "Microsoft Teams - Cache" -Caminho "$env:LOCALAPPDATA\Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams\Cache")) | Out-Null

# [3/3] Lixeira e Sistema
Write-Host "`n[3/3] Processando Lixeira e diretorios do sistema..." -ForegroundColor Yellow
$StatusLixeira = "NAO EXECUTADO"
try {
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue | Out-Null
    $StatusLixeira = "CONCLUIDO"
    Write-Host "  [CONCLUIDO] Lixeira do sistema/usuario" -ForegroundColor Green
}
catch {
    $StatusLixeira = "SEM ITENS / INDISPONIVEL"
    Write-Host "  [INFO] Lixeira vazia ou indisponivel." -ForegroundColor DarkGray
}

$Resultados.Add((Invoke-LimpezaItem -Categoria "Sistema Operacional" -Item "Windows Temp" -Caminho "$env:SystemRoot\Temp" -ExigeAdmin $true)) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Sistema Operacional" -Item "Windows Prefetch" -Caminho "$env:SystemRoot\Prefetch" -ExigeAdmin $true)) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Sistema Operacional" -Item "Windows Update Download" -Caminho "$env:SystemRoot\SoftwareDistribution\Download" -ExigeAdmin $true)) | Out-Null

$FimExecucao      = Get-Date
$DuracaoSeg       = [Math]::Round(($FimExecucao - $InicioExecucao).TotalSeconds, 2)
$TotalBytes       = ($Resultados | Measure-Object -Property LiberadoB -Sum).Sum
if ($null -eq $TotalBytes) { $TotalBytes = 0L }
$TotalMB          = [Math]::Round(([double]$TotalBytes / 1MB), 2)
$TotalGB          = [Math]::Round(([double]$TotalBytes / 1GB), 3)
$QtdConcluidos    = ($Resultados | Where-Object { $_.Status -eq "CONCLUIDO" }).Count
$QtdIgnorados     = ($Resultados | Where-Object { $_.Status -like "IGNORADO*" }).Count
$QtdAusentes      = ($Resultados | Where-Object { $_.Status -eq "CAMINHO INEXISTENTE" }).Count

$OSInfo = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
$CSInfo = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
$ModeloHardware = if ($null -ne $CSInfo) { "$($CSInfo.Manufacturer) $($CSInfo.Model)".Trim() } else { "N/A" }
$BuildSO        = if ($null -ne $OSInfo) { "$($OSInfo.Caption) (Build $($OSInfo.BuildNumber))" } else { $PSVersionTable.OS }

# Montagem do Relatorio Tecnico Profissional
$Relatorio = New-Object System.Text.StringBuilder
[void]$Relatorio.AppendLine("================================================================================")
[void]$Relatorio.AppendLine("            FORESEA TECNOLOGIA / FIELD SERVICE N2 - RELATORIO DE LIMPEZA      ")
[void]$Relatorio.AppendLine("================================================================================")
[void]$Relatorio.AppendLine("Data/Hora Inicio  : $($InicioExecucao.ToString('dd/MM/yyyy HH:mm:ss'))")
[void]$Relatorio.AppendLine("Data/Hora Termino : $($FimExecucao.ToString('dd/MM/yyyy HH:mm:ss'))")
[void]$Relatorio.AppendLine("Duracao Total     : ${DuracaoSeg}s")
[void]$Relatorio.AppendLine("--------------------------------------------------------------------------------")
[void]$Relatorio.AppendLine("1. IDENTIFICACAO DA ESTACAO E SESSAO")
[void]$Relatorio.AppendLine("--------------------------------------------------------------------------------")
[void]$Relatorio.AppendLine("Hostname          : $Hostname")
[void]$Relatorio.AppendLine("Modelo Hardware   : $ModeloHardware")
[void]$Relatorio.AppendLine("Sistema Operac.   : $BuildSO")
[void]$Relatorio.AppendLine("Usuario Logado    : $($SessaoUser.FullName) ($($SessaoUser.Fonte))")
[void]$Relatorio.AppendLine("Usuario Execucao  : $UsuarioExec")
[void]$Relatorio.AppendLine("Nivel Privilegio  : $ModoExecucao")
[void]$Relatorio.AppendLine("--------------------------------------------------------------------------------")
[void]$Relatorio.AppendLine("2. RESUMO EXECUTIVO DA LIMPEZA")
[void]$Relatorio.AppendLine("--------------------------------------------------------------------------------")
[void]$Relatorio.AppendLine("Espaco Liberado   : ${TotalMB} MB (${TotalGB} GB)")
[void]$Relatorio.AppendLine("Itens Concluidos  : $QtdConcluidos")
[void]$Relatorio.AppendLine("Itens Ignorados   : $QtdIgnorados")
[void]$Relatorio.AppendLine("Itens Ausentes    : $QtdAusentes")
[void]$Relatorio.AppendLine("Status Lixeira    : $StatusLixeira")
[void]$Relatorio.AppendLine("--------------------------------------------------------------------------------")
[void]$Relatorio.AppendLine("3. DETALHAMENTO POR DIRETORIO / COMPONENTE")
[void]$Relatorio.AppendLine("--------------------------------------------------------------------------------")

foreach ($R in $Resultados) {
    [void]$Relatorio.AppendLine(("[{0}] {1} ({2})" -f $R.Status, $R.Item, $R.Categoria))
    [void]$Relatorio.AppendLine(("    Caminho  : {0}" -f $R.Caminho))
    [void]$Relatorio.AppendLine(("    Antes/Pos: {0} MB -> {1} MB | Liberado: {2} MB" -f $R.AntesMB, $R.DepoisMB, $R.LiberadoMB))
}

[void]$Relatorio.AppendLine("--------------------------------------------------------------------------------")
[void]$Relatorio.AppendLine("4. ARQUIVOS DE EVIDENCIA GERADOS")
[void]$Relatorio.AppendLine("--------------------------------------------------------------------------------")
[void]$Relatorio.AppendLine("Relatorio Datado  : $CaminhoRelatorio")
[void]$Relatorio.AppendLine("Ultimo Relatorio  : $CaminhoUltimoRelatorio")
[void]$Relatorio.AppendLine("================================================================================")
[void]$Relatorio.AppendLine("                    ASSINATURA TECNICA - TI FORESEA FIELD SERVICE N2          ")
[void]$Relatorio.AppendLine("================================================================================")

Write-Host "`nEspaco total liberado: ${TotalMB} MB (${TotalGB} GB) em ${DuracaoSeg}s" -ForegroundColor Cyan

if (Ensure-ForeseaTempFolder -FolderPath $PastaRelatorio -TargetAccount $SessaoUser.FullName) {
    try {
        $TextoFinal = $Relatorio.ToString()
        [System.IO.File]::WriteAllText($CaminhoRelatorio, $TextoFinal, [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText($CaminhoUltimoRelatorio, $TextoFinal, [System.Text.Encoding]::UTF8)

        Write-Host "[RELATORIO GERADO] $CaminhoRelatorio" -ForegroundColor Green
        Write-Host "[ULTIMO RELATORIO] $CaminhoUltimoRelatorio" -ForegroundColor Green
    }
    catch {
        Write-Host "[ERRO RELATORIO] Falha ao escrever em $PastaRelatorio : $($_.Exception.Message)" -ForegroundColor Red
    }
}
else {
    Write-Host "[ERRO RELATORIO] Nao foi possivel criar ou gravar em $PastaRelatorio para $($SessaoUser.FullName)." -ForegroundColor Red
}

Write-Host "`nLimpeza concluida! -->> TI FORESEA N2 <<--" -ForegroundColor Green
Read-Host "`nPressione ENTER para voltar ao menu"
