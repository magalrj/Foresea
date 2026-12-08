#requires -Version 5.1
<#
.SYNOPSIS
    Gera relatorio de Otimizacao do OneDrive em C:\Temp, inventaria pastas/arquivos,
    valida pendencias de sincronizacao e aplica otimizacao segura de espaco local.
.PARAMETER AplicarOtimizacao
    Marca arquivos locais/hidratados elegiveis como apenas nuvem (attrib +U -P)
    sem excluir dados nem alterar configuracoes de seguranca.
.PARAMETER ValidarSistema
    Quando executado como Administrador, valida servicos de atualizacao e roda
    verificacao de integridade do sistema (DISM /CheckHealth e sfc /scannow).
#>

[CmdletBinding()]
param (
    [switch]$AplicarOtimizacao,
    [switch]$ValidarSistema
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

function Format-Bytes {
    param ([long]$Bytes)
    if ($Bytes -ge 1GB) { return ("{0:N2} GB ({1:N0} bytes)" -f ($Bytes / 1GB), $Bytes) }
    if ($Bytes -ge 1MB) { return ("{0:N2} MB ({1:N0} bytes)" -f ($Bytes / 1MB), $Bytes) }
    if ($Bytes -ge 1KB) { return ("{0:N2} KB ({1:N0} bytes)" -f ($Bytes / 1KB), $Bytes) }
    return ("{0} bytes" -f $Bytes)
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-FileLocked {
    param ([string]$FilePath)
    try {
        $fs = [System.IO.File]::Open($FilePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $fs.Close()
        return $false
    } catch {
        return $true
    }
}

$logLines = New-Object System.Collections.Generic.List[string]
function Add-Log {
    param ([string]$Message, [string]$Color = 'Gray')
    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $entry = "[{0}] {1}" -f $timestamp, $Message
    $logLines.Add($entry) | Out-Null
    Write-Host $entry -ForegroundColor $Color
}

# 0. Preparacao de diretorio e caminho do relatorio
$tempDir = 'C:\Temp'
if (-not (Test-Path -LiteralPath $tempDir)) {
    New-Item -Path $tempDir -ItemType Directory -Force | Out-Null
}

$hostName = $env:COMPUTERNAME
$userName = $env:USERNAME
$isAdmin  = Test-IsAdmin
$reportPath = Join-Path -Path $tempDir -ChildPath ("Otimizacao do OneDrive - {0} - {1}.txt" -f $hostName, $userName)

Add-Log "Iniciando auditoria e otimizacao do OneDrive..." 'Cyan'
Add-Log ("Hostname: {0} | Usuario: {1} | Elevado (Admin): {2}" -f $hostName, $userName, $isAdmin) 'Cyan'

# 1. Espaco em disco C: e contadores de disco
$volC = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='C:'"
$totalBytesC = [long]$volC.Size
$freeBytesC  = [long]$volC.FreeSpace
$usedBytesC  = $totalBytesC - $freeBytesC
$usedPctC    = if ($totalBytesC -gt 0) { [math]::Round(($usedBytesC / $totalBytesC) * 100, 1) } else { 0 }

$diskPerf = Get-CimInstance -ClassName Win32_PerfFormattedData_PerfDisk_LogicalDisk -Filter "Name='C:'" -ErrorAction SilentlyContinue
$diskQueue = if ($diskPerf) { $diskPerf.CurrentDiskQueueLength } else { 'N/D' }
$diskIdle  = if ($diskPerf) { ("{0}%" -f $diskPerf.PercentIdleTime) } else { 'N/D' }

Add-Log ("Disco C: {0}% usado | Livre: {1} de {2} | Fila: {3} | Ociosidade: {4}" -f $usedPctC, (Format-Bytes $freeBytesC), (Format-Bytes $totalBytesC), $diskQueue, $diskIdle) 'Yellow'

# 2. Verificar pendencias / estado do OneDrive
$odProcs = @(Get-Process -Name 'OneDrive' -ErrorAction SilentlyContinue)
$odRunning = ($odProcs.Count -gt 0)
$odRamMB = if ($odRunning) { [math]::Round((($odProcs | Measure-Object WorkingSet64 -Sum).Sum / 1MB), 1) } else { 0 }

Add-Log ("Processo OneDrive.exe: {0} (Instancias: {1}, RAM: {2} MB)" -f $(if ($odRunning) { 'ATIVO' } else { 'INATIVO' }), $odProcs.Count, $odRamMB) $(if ($odRunning) { 'Green' } else { 'Red' })

$candidatePaths = @(
    $env:OneDriveCommercial,
    "C:\Users\$userName\OneDrive - FORESEA",
    $env:OneDrive
) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique

$odPath = $candidatePaths | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

if (-not $odPath) {
    Add-Log "ERRO: Pasta do OneDrive nao localizada para o usuario '$userName'." 'Red'
} else {
    Add-Log ("Pasta OneDrive identificada: {0}" -f $odPath) 'Cyan'
}

# 3. Inventario completo de pastas e arquivos + total utilizado
$foldersReport = New-Object System.Collections.Generic.List[string]
$filesReport   = New-Object System.Collections.Generic.List[string]
$totalOneDriveBytes = 0L
$localHydratedBytes = 0L
$cloudOnlyCount     = 0
$hydratedCount      = 0
$pendingOrLockedCount = 0
$eligibleForFreeSpace = New-Object System.Collections.Generic.List[object]

if ($odPath) {
    $allFolders = @(Get-ChildItem -LiteralPath $odPath -Directory -Recurse -Force -ErrorAction SilentlyContinue)
    $allFiles   = @(Get-ChildItem -LiteralPath $odPath -File -Recurse -Force -ErrorAction SilentlyContinue)

    # Calcula tamanho acumulado por pasta (incluindo subpastas)
    $folderSizes = @{}
    $folderSizes[$odPath] = 0L
    foreach ($dir in $allFolders) {
        $folderSizes[$dir.FullName] = 0L
    }

    foreach ($f in $allFiles) {
        $len = [long]$f.Length
        $totalOneDriveBytes += $len

        # Soma tamanho do arquivo na pasta pai e em todas as pastas ancestrais ate $odPath
        $parent = $f.DirectoryName
        while (-not [string]::IsNullOrWhiteSpace($parent) -and $parent.Length -ge $odPath.Length) {
            if ($folderSizes.ContainsKey($parent)) {
                $folderSizes[$parent] = [long]$folderSizes[$parent] + $len
            }
            if ($parent -eq $odPath) { break }
            $parent = Split-Path -Path $parent -Parent
        }

        $attrs     = $f.Attributes
        $isOffline = (($attrs -band [System.IO.FileAttributes]::Offline) -ne 0)
        $isReparse = (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
        $locked    = Test-FileLocked -FilePath $f.FullName
        $recentWrite = ((Get-Date) - $f.LastWriteTime).TotalMinutes -lt 15

        $statusTag = if ($isOffline -and $isReparse) {
            $cloudOnlyCount++
            'SOMENTE_NUVEM'
        } else {
            $hydratedCount++
            $localHydratedBytes += $len
            if ($locked -or $recentWrite) {
                $pendingOrLockedCount++
                'LOCAL_EM_USO_OU_RECENTE'
            } else {
                $eligibleForFreeSpace.Add($f) | Out-Null
                'LOCAL_HIDRATADO'
            }
        }

        $filesReport.Add(("  [ARQUIVO] {0} | Tamanho: {1} | Estado: {2}" -f $f.FullName, (Format-Bytes $len), $statusTag)) | Out-Null
    }

    foreach ($key in ($folderSizes.Keys | Sort-Object)) {
        $foldersReport.Add(("  [PASTA]   {0} | Tamanho Total: {1}" -f $key, (Format-Bytes ([long]$folderSizes[$key])))) | Out-Null
    }

    Add-Log ("Inventário concluído: {0} pastas, {1} arquivos | Total no OneDrive: {2} | Pegada Local/Hidratada: {3}" -f $allFolders.Count, $allFiles.Count, (Format-Bytes $totalOneDriveBytes), (Format-Bytes $localHydratedBytes)) 'Cyan'
    Add-Log ("Arquivos somente nuvem: {0} | Locais/hidratados: {1} | Bloqueados/alterados <15min: {2}" -f $cloudOnlyCount, $hydratedCount, $pendingOrLockedCount) 'Yellow'
}

# 4. Liberar espaco da pasta OneDrive (se -AplicarOtimizacao for informado)
$freedCandidatesCount = 0
$freedCandidatesBytes = 0L
if ($AplicarOtimizacao -and $odPath) {
    Add-Log "Aplicando liberacao de espaco (attrib +U -P) em arquivos locais elegiveis..." 'Cyan'
    foreach ($targetFile in $eligibleForFreeSpace) {
        try {
            $output = & attrib.exe '+U' '-P' $targetFile.FullName 2>&1
            if ($LASTEXITCODE -eq 0) {
                $freedCandidatesCount++
                $freedCandidatesBytes += [long]$targetFile.Length
            } else {
                Add-Log ("Aviso ao alterar atributo em '{0}': {1}" -f $targetFile.FullName, ($output -join ' ')) 'Yellow'
            }
        } catch {
            Add-Log ("Falha em '{0}': {1}" -f $targetFile.FullName, $_.Exception.Message) 'Red'
        }
    }
    Add-Log ("Liberacao concluida para {0} arquivo(s) elegiveis (~{1} antes da limpeza do cache pelo OneDrive)." -f $freedCandidatesCount, (Format-Bytes $freedCandidatesBytes)) 'Green'
} elseif ($odPath) {
    Add-Log "Modo diagnostico: para marcar arquivos locais elegiveis como apenas nuvem, execute com -AplicarOtimizacao." 'Gray'
}

# 5. Checar uso de disco no Gerenciador de Tarefas (referencia de processos/disco + orientacao)
$topDiskProcs = Get-CimInstance -ClassName Win32_PerfFormattedData_PerfProc_Process -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -notin @('_Total', 'Idle') -and $_.IODataBytesPerSec -gt 0 } |
    Sort-Object IODataBytesPerSec -Descending |
    Select-Object -First 8

Add-Log "Top processos com atividade de I/O de disco no momento da coleta:" 'Cyan'
foreach ($p in $topDiskProcs) {
    $ioMBs = [math]::Round(([double]$p.IODataBytesPerSec / 1MB), 2)
    Add-Log ("  - {0} (PID {1}): ~{2} MB/s de I/O" -f $p.Name, $p.IDProcess, $ioMBs) 'Gray'
}
Add-Log "Nota Gerenciador de Tarefas: abra 'taskmgr.exe' -> Desempenho -> Disco 0 (C:) para confirmar queda na utilizacao/tempo de resposta." 'Gray'

# 6. Validar saude do sistema e atualizacoes
foreach ($svcName in @('wuauserv', 'BITS', 'UsoSvc')) {
    $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
    if ($svc) {
        Add-Log ("Servico {0}: Status={1}, StartType={2}" -f $svcName, $svc.Status, $svc.StartType) 'Gray'
    }
}

if ($ValidarSistema) {
    if (-not $isAdmin) {
        Add-Log "AVISO: -ValidarSistema exige PowerShell executado como Administrador. DISM/SFC nao executados." 'Yellow'
    } else {
        Add-Log "Executando DISM /Online /Cleanup-Image /CheckHealth..." 'Cyan'
        $dismOut = & DISM.exe /Online /Cleanup-Image /CheckHealth 2>&1
        foreach ($line in $dismOut) { if ($line) { Add-Log ("  [DISM] {0}" -f $line) 'Gray' } }

        Add-Log "Executando sfc /scannow..." 'Cyan'
        $sfcOut = & sfc.exe /scannow 2>&1
        foreach ($line in $sfcOut) { if ($line) { Add-Log ("  [SFC]  {0}" -f $line) 'Gray' } }
    }
} else {
    Add-Log "Validacao profunda de imagem/SFC: execute com -ValidarSistema (em sessao elevada) e confira o Windows Update na interface." 'Gray'
}

# 7. Montagem e gravacao do relatorio em C:\Temp
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine("================================================================================")
[void]$sb.AppendLine("        FORESEA TECNOLOGIA / FIELD SERVICE N2 - RELATORIO DE OTIMIZACAO        ")
[void]$sb.AppendLine("================================================================================")
[void]$sb.AppendLine(("Data/Hora Geracao : {0}" -f (Get-Date -Format 'dd/MM/yyyy HH:mm:ss')))
[void]$sb.AppendLine(("Hostname          : {0}" -f $hostName))
[void]$sb.AppendLine(("Usuario Logado    : {0}" -f $userName))
[void]$sb.AppendLine(("Modo Elevado      : {0}" -f $(if ($isAdmin) { 'SIM (Administrador)' } else { 'NAO (Usuario Padrao)' })))
[void]$sb.AppendLine(("Disco C:          : {0}% usado | Livre: {1} | Total: {2}" -f $usedPctC, (Format-Bytes $freeBytesC), (Format-Bytes $totalBytesC)))
[void]$sb.AppendLine(("Total Utilizado   : {0} (Pasta OneDrive: {1})" -f (Format-Bytes $totalOneDriveBytes), $(if ($odPath) { $odPath } else { 'Nao encontrada' })))
[void]$sb.AppendLine("--------------------------------------------------------------------------------")
[void]$sb.AppendLine("1. LOG DE EXECUCAO E VALIDACOES")
[void]$sb.AppendLine("--------------------------------------------------------------------------------")
foreach ($l in $logLines) { [void]$sb.AppendLine($l) }
[void]$sb.AppendLine("--------------------------------------------------------------------------------")
[void]$sb.AppendLine("2. PASTAS E TAMANHOS")
[void]$sb.AppendLine("--------------------------------------------------------------------------------")
foreach ($fld in $foldersReport) { [void]$sb.AppendLine($fld) }
[void]$sb.AppendLine("--------------------------------------------------------------------------------")
[void]$sb.AppendLine("3. ARQUIVOS E TAMANHOS")
[void]$sb.AppendLine("--------------------------------------------------------------------------------")
foreach ($fl in $filesReport) { [void]$sb.AppendLine($fl) }
[void]$sb.AppendLine("================================================================================")

Set-Content -LiteralPath $reportPath -Value $sb.ToString() -Encoding UTF8
Write-Host ("Relatorio salvo em: {0}" -f $reportPath) -ForegroundColor Green
