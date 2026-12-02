#Requires -Version 5.1
<#
.SYNOPSIS
    Limpeza do Perfil do Usuario Logado (com Elevacao Admin Opcional) - scripts/limpeza.ps1
.DESCRIPTION
    Resolve o usuario interativo logado na sessao do Windows (mesmo quando o
    PowerShell e elevado com conta adm), limpa os arquivos temporarios e caches
    do perfil desse usuario (C:\Users\<UsuarioSessao>\...), limpa pastas do
    sistema quando a sessao estiver elevada e salva o relatorio em C:\Temp com
    o nome "Relatório de Limpeza - <host> - <usuario>.txt".
#>

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

$InicioExecucao = Get-Date
$Hostname       = $env:COMPUTERNAME
$UsuarioExec    = if ([string]::IsNullOrWhiteSpace($env:USERDOMAIN)) { $env:USERNAME } else { "$env:USERDOMAIN\$env:USERNAME" }
$IsAdmin        = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

function Get-LoggedInWindowsUser {
    try {
        $ExplorerProc = Get-CimInstance -ClassName Win32_Process -Filter "Name = 'explorer.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $ExplorerProc) {
            $Owner = Invoke-CimMethod -InputObject $ExplorerProc -MethodName GetOwner -ErrorAction SilentlyContinue
            if ($null -ne $Owner -and -not [string]::IsNullOrWhiteSpace($Owner.User)) {
                $UserName = $Owner.User
                $Domain   = $Owner.Domain
                $FullName = if ([string]::IsNullOrWhiteSpace($Domain)) { $UserName } else { "$Domain\$UserName" }

                $ProfileObj = Get-CimInstance -ClassName Win32_UserProfile -Filter "Special = false" -ErrorAction SilentlyContinue |
                    Where-Object { $_.LocalPath -like "*\$UserName" } | Select-Object -First 1

                $UserProfilePath = if ($null -ne $ProfileObj -and -not [string]::IsNullOrWhiteSpace($ProfileObj.LocalPath)) {
                    $ProfileObj.LocalPath
                }
                else {
                    "C:\Users\$UserName"
                }

                return [PSCustomObject]@{
                    Username     = $UserName
                    Domain       = $Domain
                    FullName     = $FullName
                    ProfilePath  = $UserProfilePath
                    LocalAppData = "$UserProfilePath\AppData\Local"
                    TempPath     = "$UserProfilePath\AppData\Local\Temp"
                    Fonte        = "Sessao do Usuario (explorer.exe)"
                }
            }
        }
    }
    catch { }

    return [PSCustomObject]@{
        Username     = $env:USERNAME
        Domain       = $env:USERDOMAIN
        FullName     = $UsuarioExec
        ProfilePath  = $env:USERPROFILE
        LocalAppData = $env:LOCALAPPDATA
        TempPath     = $env:TEMP
        Fonte        = "Sessao Atual"
    }
}

function Sanitize-FileNameSegment {
    param([string]$Valor)
    if ([string]::IsNullOrWhiteSpace($Valor)) { return "Desconhecido" }
    return ($Valor -replace '[\\/:*?"<>|]', '_').Trim()
}

$UsuarioSessao  = Get-LoggedInWindowsUser
$UsuarioAlvo    = $UsuarioSessao.Username
$HostLimpo      = Sanitize-FileNameSegment -Valor $Hostname
$UsuarioLimpo   = Sanitize-FileNameSegment -Valor $UsuarioAlvo

$PastaRelatorio   = "C:\Temp"
$NomeRelatorio    = "Relatório de Limpeza - $HostLimpo - $UsuarioLimpo.txt"
$CaminhoRelatorio = "$PastaRelatorio\$NomeRelatorio"

function Ensure-ReportDirectory {
    param(
        [string]$FolderPath,
        [string]$AccountName
    )

    try {
        if (-not (Test-Path -LiteralPath $FolderPath)) {
            New-Item -Path $FolderPath -ItemType Directory -Force -ErrorAction Stop | Out-Null
        }

        if (-not [string]::IsNullOrWhiteSpace($AccountName)) {
            $Acl = Get-Acl -LiteralPath $FolderPath -ErrorAction SilentlyContinue
            if ($null -ne $Acl) {
                $Rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
                    $AccountName,
                    "Modify",
                    "ContainerInherit,ObjectInherit",
                    "None",
                    "Allow"
                )
                $Acl.AddAccessRule($Rule)
                Set-Acl -LiteralPath $FolderPath -AclObject $Acl -ErrorAction SilentlyContinue
            }
        }

        $Probe = "$FolderPath\.foresea_probe_$([guid]::NewGuid().ToString('N')).tmp"
        [System.IO.File]::WriteAllText($Probe, "ok", [System.Text.Encoding]::UTF8)
        Remove-Item -LiteralPath $Probe -Force -ErrorAction SilentlyContinue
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
        Write-Host "  [IGNORADO] $Item (requer sessao elevada)" -ForegroundColor Cyan
        return [PSCustomObject]@{
            Categoria  = $Categoria
            Item       = $Item
            Caminho    = $Caminho
            Status     = "IGNORADO (SEM ELEVACAO)"
            AntesMB    = 0
            DepoisMB   = 0
            LiberadoMB = 0
            LiberadoB  = 0L
        }
    }

    if ([string]::IsNullOrWhiteSpace($Caminho) -or -not (Test-Path -LiteralPath $Caminho)) {
        Write-Host "  [AUSENTE]  $Item" -ForegroundColor DarkGray
        return [PSCustomObject]@{
            Categoria  = $Categoria
            Item       = $Item
            Caminho    = $Caminho
            Status     = "CAMINHO INEXISTENTE"
            AntesMB    = 0
            DepoisMB   = 0
            LiberadoMB = 0
            LiberadoB  = 0L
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
        Categoria  = $Categoria
        Item       = $Item
        Caminho    = $Caminho
        Status     = "CONCLUIDO"
        AntesMB    = $AntesMB
        DepoisMB   = $DepoisMB
        LiberadoMB = $LiberadoMB
        LiberadoB  = $LiberadoBytes
    }
}

$ModoElevacao = if ($IsAdmin) { "ELEVADO (Admin)" } else { "NAO ELEVADO (Usuario Padrao)" }
$Resultados   = New-Object System.Collections.Generic.List[object]

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "       TI FORESEA N2 - LIMPEZA DA SESSAO DO USUARIO (C:\Temp)        " -ForegroundColor White
Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "Estacao            : $Hostname" -ForegroundColor Gray
Write-Host "Usuario Logado     : $($UsuarioSessao.FullName) ($($UsuarioSessao.ProfilePath))" -ForegroundColor Gray
Write-Host "Conta PowerShell   : $UsuarioExec [$ModoElevacao]" -ForegroundColor Gray
Write-Host "Destino Relatorio  : $CaminhoRelatorio" -ForegroundColor Gray

Write-Host "`n[1/3] Limpando temporarios do perfil de $($UsuarioSessao.Username)..." -ForegroundColor Yellow
$Resultados.Add((Invoke-LimpezaItem -Categoria "Sessao Usuario" -Item "Temp do Usuario (AppData\Local\Temp)" -Caminho $UsuarioSessao.TempPath)) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Sessao Usuario" -Item "Cache INetCache" -Caminho "$($UsuarioSessao.LocalAppData)\Microsoft\Windows\INetCache")) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Sessao Usuario" -Item "CrashDumps" -Caminho "$($UsuarioSessao.LocalAppData)\CrashDumps")) | Out-Null

# [2/3] Apenas caches temporarios de navegadores e Teams (sem tocar em historico, senhas, preenchimento automatico ou arquivos do usuario)
Write-Host "`n[2/3] Limpando apenas caches temporarios de navegadores e Teams de $($UsuarioSessao.Username)..." -ForegroundColor Yellow
$Resultados.Add((Invoke-LimpezaItem -Categoria "Cache Navegadores" -Item "Microsoft Edge - Cache" -Caminho "$($UsuarioSessao.LocalAppData)\Microsoft\Edge\User Data\Default\Cache\Cache_Data")) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Cache Navegadores" -Item "Microsoft Edge - Code Cache" -Caminho "$($UsuarioSessao.LocalAppData)\Microsoft\Edge\User Data\Default\Code Cache")) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Cache Navegadores" -Item "Google Chrome - Cache" -Caminho "$($UsuarioSessao.LocalAppData)\Google\Chrome\User Data\Default\Cache\Cache_Data")) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Cache Navegadores" -Item "Google Chrome - Code Cache" -Caminho "$($UsuarioSessao.LocalAppData)\Google\Chrome\User Data\Default\Code Cache")) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Cache Navegadores" -Item "Brave - Cache" -Caminho "$($UsuarioSessao.LocalAppData)\BraveSoftware\Brave-Browser\User Data\Default\Cache\Cache_Data")) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Cache Navegadores" -Item "Brave - Code Cache" -Caminho "$($UsuarioSessao.LocalAppData)\BraveSoftware\Brave-Browser\User Data\Default\Code Cache")) | Out-Null

$FirefoxCache2 = Get-ChildItem -Path "$($UsuarioSessao.LocalAppData)\Mozilla\Firefox\Profiles\*\cache2\entries" -Directory -ErrorAction SilentlyContinue | Select-Object -First 1
if ($null -ne $FirefoxCache2) {
    $Resultados.Add((Invoke-LimpezaItem -Categoria "Cache Navegadores" -Item "Mozilla Firefox - cache2" -Caminho $FirefoxCache2.FullName)) | Out-Null
}

$Resultados.Add((Invoke-LimpezaItem -Categoria "Apps do Usuario" -Item "Microsoft Teams - Cache" -Caminho "$($UsuarioSessao.LocalAppData)\Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams\Cache")) | Out-Null

Write-Host "`n[3/3] Processando Lixeira e diretorios do sistema..." -ForegroundColor Yellow
$StatusLixeira = "NAO EXECUTADO"
try {
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue | Out-Null
    $StatusLixeira = "CONCLUIDO"
    Write-Host "  [CONCLUIDO] Lixeira" -ForegroundColor Green
}
catch {
    $StatusLixeira = "SEM ITENS / INDISPONIVEL"
    Write-Host "  [INFO] Lixeira vazia ou indisponivel." -ForegroundColor DarkGray
}

$Resultados.Add((Invoke-LimpezaItem -Categoria "Sistema Operacional" -Item "Windows Temp" -Caminho "$env:SystemRoot\Temp" -ExigeAdmin $true)) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Sistema Operacional" -Item "Windows Prefetch" -Caminho "$env:SystemRoot\Prefetch" -ExigeAdmin $true)) | Out-Null
$Resultados.Add((Invoke-LimpezaItem -Categoria "Sistema Operacional" -Item "Windows Update Download" -Caminho "$env:SystemRoot\SoftwareDistribution\Download" -ExigeAdmin $true)) | Out-Null

$FimExecucao    = Get-Date
$DuracaoSeg     = [Math]::Round(($FimExecucao - $InicioExecucao).TotalSeconds, 2)
$TotalBytes     = ($Resultados | Measure-Object -Property LiberadoB -Sum).Sum
if ($null -eq $TotalBytes) { $TotalBytes = 0L }
$TotalMB        = [Math]::Round(([double]$TotalBytes / 1MB), 2)
$TotalGB        = [Math]::Round(([double]$TotalBytes / 1GB), 3)
$QtdConcluidos  = ($Resultados | Where-Object { $_.Status -eq "CONCLUIDO" }).Count
$QtdIgnorados   = ($Resultados | Where-Object { $_.Status -like "IGNORADO*" }).Count
$QtdAusentes    = ($Resultados | Where-Object { $_.Status -eq "CAMINHO INEXISTENTE" }).Count

$OSInfo         = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
$CSInfo         = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
$ModeloHardware = if ($null -ne $CSInfo) { "$($CSInfo.Manufacturer) $($CSInfo.Model)".Trim() } else { "N/A" }
$BuildSO        = if ($null -ne $OSInfo) { "$($OSInfo.Caption) (Build $($OSInfo.BuildNumber))" } else { $PSVersionTable.OS }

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
[void]$Relatorio.AppendLine("Usuario Logado    : $($UsuarioSessao.FullName)")
[void]$Relatorio.AppendLine("Perfil Alvo       : $($UsuarioSessao.ProfilePath)")
[void]$Relatorio.AppendLine("Conta PowerShell  : $UsuarioExec ($ModoElevacao)")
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
[void]$Relatorio.AppendLine("4. RELATORIO SALVO EM C:\Temp")
[void]$Relatorio.AppendLine("--------------------------------------------------------------------------------")
[void]$Relatorio.AppendLine("Arquivo           : $CaminhoRelatorio")
[void]$Relatorio.AppendLine("================================================================================")
[void]$Relatorio.AppendLine("                    ASSINATURA TECNICA - TI FORESEA FIELD SERVICE N2          ")
[void]$Relatorio.AppendLine("================================================================================")

Write-Host "`nEspaco total liberado: ${TotalMB} MB (${TotalGB} GB) em ${DuracaoSeg}s" -ForegroundColor Cyan

if (Ensure-ReportDirectory -FolderPath $PastaRelatorio -AccountName $UsuarioSessao.FullName) {
    try {
        [System.IO.File]::WriteAllText($CaminhoRelatorio, $Relatorio.ToString(), [System.Text.Encoding]::UTF8)
        Write-Host "[RELATORIO GERADO] $CaminhoRelatorio" -ForegroundColor Green
    }
    catch {
        Write-Host "[ERRO RELATORIO] Falha ao gravar em $PastaRelatorio : $($_.Exception.Message)" -ForegroundColor Red
    }
}
else {
    Write-Host "[ERRO RELATORIO] Nao foi possivel preparar $PastaRelatorio para $($UsuarioSessao.FullName)." -ForegroundColor Red
}

Write-Host "`nLimpeza concluida! -->> TI FORESEA N2 <<--" -ForegroundColor Green
Read-Host "`nPressione ENTER para voltar ao menu"
