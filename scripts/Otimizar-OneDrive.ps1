#requires -Version 5.1
<#
.SYNOPSIS
    Otimizar-OneDrive.ps1
    Relatorio executivo de Infraestrutura e Otimizacao do OneDrive em C:\Temp,
    com barra de progresso linear ate 100% ("Concluido" ao lado do cursor),
    descricoes tecnicas seguidas dos resultados reais, comparativo Local x Online,
    validacoes interativas e menu persistente.
.NOTES
    Recomendado iniciar no menu com:
    powershell.exe -NoExit -ExecutionPolicy Bypass -File ".\Otimizar-OneDrive.ps1"
#>

[CmdletBinding()]
param (
    [switch]$AplicarOtimizacao,
    [switch]$ValidarSistema
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

function Format-Size {
    param ([long]$Bytes)
    $val = [double]$Bytes
    if ($val -ge 1GB) { return ("{0:N2} GB" -f ($val / 1GB)) }
    if ($val -ge 1MB) { return ("{0:N2} MB" -f ($val / 1MB)) }
    if ($val -ge 1KB) { return ("{0:N2} KB" -f ($val / 1KB)) }
    return ("{0} B" -f $Bytes)
}

function Format-SizeDetail {
    param ([long]$Bytes)
    return ("{0} ({1:N0} bytes)" -f (Format-Size -Bytes $Bytes), $Bytes)
}

function Sanitize-FileNamePart {
    param ([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return 'DESCONHECIDO' }
    return ($Value -replace '[\\/:*?"<>|]', '_').Trim()
}

function Write-LinearProgressBar {
    param (
        [Parameter(Mandatory = $true)][int]$Percent,
        [int]$Width = 30,
        [switch]$Finished
    )
    $pct = [math]::Max(0, [math]::Min(100, $Percent))
    $filled = [int][math]::Floor(([double]$pct / 100.0) * $Width)
    if ($pct -ge 100) { $filled = $Width }
    $empty = [math]::Max(0, $Width - $filled)

    $barFilled = ('=' * $filled)
    $cursor    = if ($pct -lt 100 -and -not $Finished) { '>' } else { '' }
    if ($cursor.Length -gt 0 -and $empty -gt 0) {
        $empty = $empty - 1
    }
    $barEmpty = ('-' * $empty)
    $tailTag  = if ($pct -ge 100 -or $Finished) { 'Concluído' } else { 'Em andamento' }

    $line = "`rProgresso: [{0}{1}{2}] {3,3}% {4}" -f $barFilled, $cursor, $barEmpty, $pct, $tailTag
    Write-Host -NoNewline $line
    if ($pct -ge 100 -or $Finished) {
        Write-Host ""
    }
}

function Clean-SfcLine {
    param ([string]$RawLine)
    if ($null -eq $RawLine) { return '' }
    $cleaned = ($RawLine -replace "`0", '') -replace "[\x00-\x08\x0B\x0C\x0E-\x1F]", ''
    $cleaned = ($cleaned -replace '\s+', ' ').Trim()
    if ([string]::IsNullOrWhiteSpace($cleaned)) { return '' }
    if ($cleaned -match '^Verifica[cçp][aãò]o \d+% conclu[iíÝ]da\.?$') {
        return ''
    }
    return $cleaned
}

function Test-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $p  = New-Object Security.Principal.WindowsPrincipal($id)
        return [bool]$p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Read-YesNo {
    param (
        [Parameter(Mandatory = $true)][string]$Prompt,
        [string]$Default = 'N'
    )
    while ($true) {
        $suffix = if ($Default.ToUpperInvariant() -eq 'S') { '[S/n]' } else { '[s/N]' }
        $ans = Read-Host ("{0} {1}" -f $Prompt, $suffix)
        if ([string]::IsNullOrWhiteSpace($ans)) { $ans = $Default }
        switch ($ans.Trim().ToUpperInvariant()) {
            'S'   { return $true }
            'SIM' { return $true }
            'Y'   { return $true }
            'N'   { return $false }
            'NAO' { return $false }
            'NÃO' { return $false }
            default { Write-Host "Digite S para Sim ou N para Nao." -ForegroundColor Yellow }
        }
    }
}

function Test-FileLocked {
    param ([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path -LiteralPath $FilePath)) {
        return $false
    }
    $fs = $null
    try {
        $fs = [System.IO.File]::Open(
            $FilePath,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None
        )
        return $false
    } catch {
        return $true
    } finally {
        if ($null -ne $fs) { $fs.Dispose() }
    }
}

function Get-OneDriveRoot {
    param ([string]$UserName)
    $candidates = @(
        $env:OneDriveCommercial,
        "C:\Users\$UserName\OneDrive - FORESEA",
        $env:OneDrive
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique

    foreach ($path in $candidates) {
        if (Test-Path -LiteralPath $path) {
            return [string]$path
        }
    }
    return $null
}

function Invoke-InfraOneDriveAudit {
    param (
        [bool]$OptFlag,
        [bool]$SysFlag
    )

    $hostName = if (-not [string]::IsNullOrWhiteSpace($env:COMPUTERNAME)) {
        [string]$env:COMPUTERNAME
    } else {
        try { [System.Net.Dns]::GetHostName() } catch { 'HOST-LOCAL' }
    }

    $userName = if (-not [string]::IsNullOrWhiteSpace($env:USERNAME)) {
        [string]$env:USERNAME
    } elseif ($null -ne $env:UserName -and -not [string]::IsNullOrWhiteSpace([string]$env:UserName)) {
        [string]$env:UserName
    } else {
        'USUARIO'
    }

    $isAdmin = Test-IsAdmin
    $odPath  = Get-OneDriveRoot -UserName $userName

    # Inicializacao antecipada das metricas do disco C:
    $totC = 0L
    $freC = 0L
    $useC = 0L
    $pctFreeC = 0.0
    try {
        $ldC = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='C:'" -ErrorAction Stop
        if ($null -ne $ldC) {
            $totC = [long]$ldC.Size
            $freC = [long]$ldC.FreeSpace
            $useC = [math]::Max(0L, ($totC - $freC))
            if ($totC -gt 0) {
                $pctFreeC = [math]::Round((([double]$freC / [double]$totC) * 100.0), 1)
            }
        }
    } catch {}

    Write-Host ""
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host ("  AUDITORIA INFRAESTRUTURA & ONEDRIVE | HOST: {0} | USUARIO: {1}" -f $hostName, $userName) -ForegroundColor Cyan
    Write-Host "================================================================================" -ForegroundColor Cyan

    $odProcsInitial = @(Get-Process -Name 'OneDrive' -ErrorAction SilentlyContinue)
    $odRunning      = ($odProcsInitial.Count -gt 0)

    $allFolders   = @()
    $allFiles     = @()
    $folderTotals = @{}

    Write-LinearProgressBar -Percent 0

    if ($null -ne $odPath) {
        $allFolders = @(Get-ChildItem -LiteralPath $odPath -Directory -Recurse -Force -ErrorAction SilentlyContinue)
        Write-LinearProgressBar -Percent 15
        $allFiles   = @(Get-ChildItem -LiteralPath $odPath -File -Recurse -Force -ErrorAction SilentlyContinue)
        Write-LinearProgressBar -Percent 30

        $folderTotals[$odPath] = 0L
        foreach ($d in $allFolders) {
            $folderTotals[$d.FullName] = 0L
        }
    } else {
        Write-Host ""
        Write-Host ("AVISO: Pasta do OneDrive nao localizada para o usuario '{0}'." -f $userName) -ForegroundColor Red
        Write-LinearProgressBar -Percent 30
    }

    $localItems     = New-Object System.Collections.Generic.List[object]
    $onlineItems    = New-Object System.Collections.Generic.List[object]
    $safeCleanItems = New-Object System.Collections.Generic.List[object]
    $pendingItems   = New-Object System.Collections.Generic.List[object]
    $pinnedItems    = New-Object System.Collections.Generic.List[object]
    $longPathItems  = New-Object System.Collections.Generic.List[object]
    $conflictItems  = New-Object System.Collections.Generic.List[object]

    $totalAllBytes       = 0L
    $totalLocalBytes     = 0L
    $totalOnlineBytes    = 0L
    $totalSafeCleanBytes = 0L
    $totalPendingBytes   = 0L
    $totalPinnedBytes    = 0L

    if ($null -ne $odPath -and $allFiles.Count -gt 0) {
        $now = Get-Date
        $totalCount = $allFiles.Count
        $idx = 0
        $lastPct = 30

        foreach ($f in $allFiles) {
            $idx++
            $len = [long]$f.Length
            $totalAllBytes += $len

            $cur = $f.DirectoryName
            while (-not [string]::IsNullOrWhiteSpace($cur) -and $cur.Length -ge $odPath.Length) {
                if ($folderTotals.ContainsKey($cur)) {
                    $folderTotals[$cur] = [long]$folderTotals[$cur] + $len
                }
                if ($cur -eq $odPath) { break }
                $cur = Split-Path -Path $cur -Parent
            }

            $attrs     = [int]$f.Attributes
            $isOffline = (($attrs -band [int][System.IO.FileAttributes]::Offline) -ne 0)
            $isReparse = (($attrs -band [int][System.IO.FileAttributes]::ReparsePoint) -ne 0)
            $isPinned  = (($attrs -band 0x80000) -ne 0)
            $extLower  = if ($null -ne $f.Extension) { $f.Extension.ToLowerInvariant() } else { '' }
            $isTempExt = ($extLower -in @('.tmp', '.temp', '.partial', '.crdownload', '.odl', '.lock'))
            $isRecent  = (($now - $f.LastWriteTime).TotalMinutes -lt 15)

            if ($isPinned) {
                $pinnedItems.Add([PSCustomObject]@{ Path = $f.FullName; Bytes = $len }) | Out-Null
                $totalPinnedBytes += $len
            }

            if ($f.FullName.Length -gt 260) {
                $longPathItems.Add([PSCustomObject]@{ Path = $f.FullName; Len = $f.FullName.Length; Bytes = $len }) | Out-Null
            }

            if ($f.BaseName -match ("-{0}$" -f [regex]::Escape($hostName))) {
                $conflictItems.Add([PSCustomObject]@{ Path = $f.FullName; Bytes = $len }) | Out-Null
            }

            if ($isOffline -and $isReparse) {
                $onlineItems.Add([PSCustomObject]@{
                    Path   = $f.FullName
                    Bytes  = $len
                    Status = 'ONLINE_ONLY'
                }) | Out-Null
                $totalOnlineBytes += $len
            } else {
                $localItems.Add([PSCustomObject]@{
                    Path   = $f.FullName
                    Bytes  = $len
                    Status = if ($isReparse) { 'LOCAL_HIDRATADO' } else { 'LOCAL_DIRETO' }
                }) | Out-Null
                $totalLocalBytes += $len

                $isLocked = Test-FileLocked -FilePath $f.FullName

                if ($isLocked -or $isRecent -or $isTempExt -or (-not $odRunning)) {
                    $reason = @()
                    if (-not $odRunning) { $reason += 'OneDrive inativo' }
                    if ($isLocked)      { $reason += 'arquivo em uso' }
                    if ($isRecent)      { $reason += 'alterado <15min' }
                    if ($isTempExt)     { $reason += 'extensao temporaria/parcial' }

                    $pendingItems.Add([PSCustomObject]@{
                        Path   = $f.FullName
                        Bytes  = $len
                        Reason = ($reason -join ', ')
                    }) | Out-Null
                    $totalPendingBytes += $len
                } elseif (-not $isPinned) {
                    $safeCleanItems.Add([PSCustomObject]@{
                        Path   = $f.FullName
                        Bytes  = $len
                        Action = 'Liberar espaco local (attrib +U -P -> apenas nuvem)'
                    }) | Out-Null
                    $totalSafeCleanBytes += $len
                }
            }

            if ($totalCount -gt 0) {
                $pct = 30 + [int][math]::Floor(([double]$idx / [double]$totalCount) * 69.0)
                if ($pct -gt $lastPct) {
                    $lastPct = $pct
                    Write-LinearProgressBar -Percent $lastPct
                }
            }
        }
    }

    Write-LinearProgressBar -Percent 100 -Finished

    Write-Host ""
    Write-Host "--- COMPARATIVO: LOCAL VS. ONLINE E PENDENCIAS DE SINCRONIZACAO ---" -ForegroundColor Magenta
    $compTable = @(
        [PSCustomObject]@{
            Categoria     = 'Arquivos LOCAIS (presentes no disco)'
            Quantidade    = $localItems.Count
            Tamanho_Total = Format-SizeDetail -Bytes $totalLocalBytes
            Observacao    = 'Ocupam espaco no disco C: agora'
        },
        [PSCustomObject]@{
            Categoria     = 'Arquivos ONLINE (apenas nuvem)'
            Quantidade    = $onlineItems.Count
            Tamanho_Total = Format-SizeDetail -Bytes $totalOnlineBytes
            Observacao    = 'Placeholders na nuvem sem dados locais'
        },
        [PSCustomObject]@{
            Categoria     = 'Pendentes / Em uso / Recentes'
            Quantidade    = $pendingItems.Count
            Tamanho_Total = Format-SizeDetail -Bytes $totalPendingBytes
            Observacao    = 'Aguardam estabilizacao ou fechamento'
        },
        [PSCustomObject]@{
            Categoria     = 'Elegiveis p/ liberar espaco (sem perda)'
            Quantidade    = $safeCleanItems.Count
            Tamanho_Total = Format-SizeDetail -Bytes $totalSafeCleanBytes
            Observacao    = 'Podem virar apenas-nuvem (+U -P)'
        }
    )
    $compTable | Format-Table -AutoSize

    Write-Host "--- 1. O QUE ESTA LOCALMENTE (ARQUIVOS E TAMANHOS) ---" -ForegroundColor Green
    if ($localItems.Count -eq 0) {
        Write-Host "  Nenhum arquivo local encontrado." -ForegroundColor Gray
    } else {
        foreach ($it in ($localItems | Sort-Object Bytes -Descending)) {
            Write-Host ("  [LOCAL]  {0} | {1} | {2}" -f (Format-Size -Bytes $it.Bytes), $it.Status, $it.Path)
        }
    }
    Write-Host ("  TOTAL LOCAL: {0} arquivo(s) | {1}" -f $localItems.Count, (Format-SizeDetail -Bytes $totalLocalBytes)) -ForegroundColor Green

    Write-Host ""
    Write-Host "--- 2. O QUE ESTA ONLINE (ARQUIVOS E TAMANHOS) ---" -ForegroundColor Cyan
    if ($onlineItems.Count -eq 0) {
        Write-Host "  Nenhum arquivo marcado como apenas-nuvem (Offline+ReparsePoint) no momento." -ForegroundColor Gray
    } else {
        foreach ($it in ($onlineItems | Sort-Object Bytes -Descending)) {
            Write-Host ("  [ONLINE] {0} | {1}" -f (Format-Size -Bytes $it.Bytes), $it.Path)
        }
    }
    Write-Host ("  TOTAL ONLINE: {0} arquivo(s) | {1}" -f $onlineItems.Count, (Format-SizeDetail -Bytes $totalOnlineBytes)) -ForegroundColor Cyan

    Write-Host ""
    Write-Host "--- 3. O QUE PODE SER LIMPO SEM RISCO DE PERDA (LIBERAR ESPACO LOCAL) ---" -ForegroundColor Yellow
    if ($safeCleanItems.Count -eq 0) {
        Write-Host "  Nenhum arquivo local elegivel sem bloqueio/pendencia no momento." -ForegroundColor Gray
    } else {
        foreach ($it in ($safeCleanItems | Sort-Object Bytes -Descending)) {
            Write-Host ("  [LIMPAR/NUVEM] {0} | {1}" -f (Format-Size -Bytes $it.Bytes), $it.Path)
        }
    }
    Write-Host ("  TOTAL ELEGIVEL PARA LIBERAR ESPACO LOCAL: {0} arquivo(s) | {1}" -f $safeCleanItems.Count, (Format-SizeDetail -Bytes $totalSafeCleanBytes)) -ForegroundColor Yellow

    if ($pendingItems.Count -gt 0) {
        Write-Host ""
        Write-Host "--- ARQUIVOS COM PENDENCIA / EM USO / ALTERACAO RECENTE ---" -ForegroundColor Red
        foreach ($pItem in $pendingItems) {
            Write-Host ("  [PENDENTE/USO] {0} | Motivo: {1} | {2}" -f (Format-Size -Bytes $pItem.Bytes), $pItem.Reason, $pItem.Path) -ForegroundColor Red
        }
    }

    $checks = New-Object System.Collections.Generic.List[object]

    # V01
    $v1Desc = "Analisa o atributo FILE_ATTRIBUTE_PINNED (0x80000) nos itens do OneDrive para diferenciar arquivos fixados para uso offline daqueles apenas hidratados por acesso, evitando que arquivos fixados sejam convertidos indevidamente para apenas-nuvem."
    $v1Res  = ("Arquivos fixados (Pinned): {0} | Volume fixado: {1} | Itens nao fixados elegiveis para liberar espaco: {2} ({3})." -f $pinnedItems.Count, (Format-SizeDetail -Bytes $totalPinnedBytes), $safeCleanItems.Count, (Format-SizeDetail -Bytes $totalSafeCleanBytes))
    $checks.Add([PSCustomObject]@{ Id = 'V01'; Titulo = 'Arquivos Fixados (Pinned vs. Unpinned)'; Descricao = $v1Desc; Resultado = $v1Res }) | Out-Null

    # V02
    $v2Desc = "Verifica caminhos completos com comprimento superior a 260 caracteres (MAX_PATH) dentro da arvore do OneDrive, que frequentemente causam falhas de sincronizacao, bloqueio em APIs legadas ou erros ao abrir/salvar documentos no Office e Acrobat."
    $sampleLong = if ($longPathItems.Count -gt 0) {
        " Exemplos: " + (($longPathItems | Select-Object -First 3 | ForEach-Object { "{0} ({1} chars)" -f $_.Path, $_.Len }) -join '; ')
    } else {
        ""
    }
    $v2Res = ("Arquivos com caminho > 260 caracteres: {0}.{1}" -f $longPathItems.Count, $sampleLong)
    $checks.Add([PSCustomObject]@{ Id = 'V02'; Titulo = 'Caminhos Longos (>260 Caracteres)'; Descricao = $v2Desc; Resultado = $v2Res }) | Out-Null

    # V03
    $v3Desc = "Identifica arquivos cujo nome base termina com '-<HOSTNAME>', padrao caracteristico de conflito de sincronizacao ou edicao concorrente no OneDrive, prevenindo sobrescrita ou perda de versao durante limpeza de cache."
    $conflictBytes = 0L
    foreach ($ci in $conflictItems) {
        $conflictBytes += [long]$ci.Bytes
    }
    $v3Res = ("Arquivos com sufixo de conflito '-{0}': {1} ({2})." -f $hostName, $conflictItems.Count, (Format-SizeDetail -Bytes $conflictBytes))
    $checks.Add([PSCustomObject]@{ Id = 'V03'; Titulo = 'Conflitos de Sincronizacao (-Hostname)'; Descricao = $v3Desc; Resultado = $v3Res }) | Out-Null

    # V04
    $v4Desc = "Consulta as pastas conhecidas do perfil do usuario (Desktop, Documents, Pictures) no registro para verificar se estao redirecionadas para dentro da raiz do OneDrive, explicando inclusao automatica de arquivos pesados na sincronizacao."
    $kfList = @()
    if ($null -ne $odPath) {
        $shellReg = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction SilentlyContinue
        foreach ($prop in @('Desktop', 'Personal', 'My Pictures')) {
            if ($null -ne $shellReg -and $null -ne $shellReg.PSObject.Properties[$prop] -and $null -ne $shellReg.$prop) {
                $expVal = [Environment]::ExpandEnvironmentVariables([string]$shellReg.$prop)
                $inOd   = $expVal.StartsWith($odPath, [StringComparison]::OrdinalIgnoreCase)
                $kfList += ("{0}='{1}' [NoOneDrive={2}]" -f $prop, $expVal, $inOd)
            }
        }
    }
    $v4Res = if ($kfList.Count -gt 0) { ($kfList -join ' | ') } else { "Nao foi possivel ler User Shell Folders ou pasta OneDrive ausente." }
    $checks.Add([PSCustomObject]@{ Id = 'V04'; Titulo = 'Known Folders Redirecionadas (Desktop/Documents/Pictures)'; Descricao = $v4Desc; Resultado = $v4Res }) | Out-Null

    # V05
    $v5Desc = "Verifica a presenca e consumo de memoria do processo OneDrive.exe, versao do cliente e volume de arquivos de diagnostico em %LocalAppData%\Microsoft\OneDrive\logs para distinguir sobrecarga de dados de travamento do agente."
    $odProcs = @(Get-Process -Name 'OneDrive' -ErrorAction SilentlyContinue)
    $odVer = 'N/D'
    if ($odProcs.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($odProcs[0].Path)) {
        $verObj = Get-Item -LiteralPath $odProcs[0].Path -ErrorAction SilentlyContinue
        if ($null -ne $verObj) { $odVer = $verObj.VersionInfo.FileVersion }
    }
    $odRamSum = 0L
    foreach ($op in $odProcs) {
        $odRamSum += [long]$op.WorkingSet64
    }
    $odRam  = [math]::Round(([double]$odRamSum / 1MB), 1)
    $logDir = Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Microsoft\OneDrive\logs'
    $logBytes = 0L
    if (Test-Path -LiteralPath $logDir) {
        $logFiles = @(Get-ChildItem -LiteralPath $logDir -File -Recurse -ErrorAction SilentlyContinue)
        foreach ($lf in $logFiles) {
            $logBytes += [long]$lf.Length
        }
    }
    $v5Res = ("Status={0} | Instancias={1} | Versao={2} | RAM={3} MB | LogsLocais={4}." -f $(if ($odProcs.Count -gt 0) { 'ATIVO' } else { 'INATIVO' }), $odProcs.Count, $odVer, $odRam, (Format-SizeDetail -Bytes $logBytes))
    $checks.Add([PSCustomObject]@{ Id = 'V05'; Titulo = 'Estado do Agente OneDrive e Logs Locais'; Descricao = $v5Desc; Resultado = $v5Res }) | Out-Null

    # V06
    $v6Desc = "Avalia a integridade operacional e tipo de midia do disco fisico (Get-PhysicalDisk) e o estado de saude/sistema de arquivos do volume C: (Get-Volume), isolando gargalos de I/O causados por degradacao de armazenamento."
    $physInfo = @()
    try {
        foreach ($pd in @(Get-PhysicalDisk -ErrorAction SilentlyContinue)) {
            $physInfo += ("{0} ({1}, {2}, Health={3}, OpStatus={4})" -f $pd.FriendlyName, $pd.MediaType, (Format-Size -Bytes ([long]$pd.Size)), $pd.HealthStatus, $pd.OperationalStatus)
        }
    } catch {}
    $volObj = Get-Volume -DriveLetter 'C' -ErrorAction SilentlyContinue
    $volInfo = if ($null -ne $volObj) {
        ("Volume C: Health={0}, FileSystem={1}, AllocUnit={2}B" -f $volObj.HealthStatus, $volObj.FileSystem, $volObj.AllocationUnitSize)
    } else {
        "Volume C: N/D"
    }
    $v6Res = ("{0} | DiscosFisicos: {1}" -f $volInfo, $(if ($physInfo.Count -gt 0) { $physInfo -join '; ' } else { 'N/D' }))
    $checks.Add([PSCustomObject]@{ Id = 'V06'; Titulo = 'Saude Fisica e Logica do Disco C: (SMART/Volume)'; Descricao = $v6Desc; Resultado = $v6Res }) | Out-Null

    # V07
    $v7Desc = "Mede o percentual e gigabytes livres no disco C: frente ao limiar seguro de operacao do Windows e verifica a presenca/tamanho do arquivo de paginacao (pagefile.sys), critico quando o disco aproxima-se da saturacao."
    $pfItem = Get-Item -LiteralPath 'C:\pagefile.sys' -Force -ErrorAction SilentlyContinue
    $pfSize = if ($null -ne $pfItem) { Format-SizeDetail -Bytes ([long]$pfItem.Length) } else { 'Nao localizado/gerenciado' }
    $v7Res = ("Disco C: Livre={0} ({1}%) de {2} | Usado={3} | pagefile.sys={4}." -f (Format-Size -Bytes $freC), $pctFreeC, (Format-Size -Bytes $totC), (Format-Size -Bytes $useC), $pfSize)
    $checks.Add([PSCustomObject]@{ Id = 'V07'; Titulo = 'Espaco Livre em C: e Arquivo de Paginacao'; Descricao = $v7Desc; Resultado = $v7Res }) | Out-Null

    # V08
    $v8Desc = "Agrupa os diretorios de primeiro nivel dentro da pasta do OneDrive por tamanho total e quantidade de arquivos, identificando rapidamente quais areas concentram maior volume de dados ou alta densidade de pequenos arquivos."
    $topDirsText = "N/D"
    if ($null -ne $odPath) {
        $l1Dirs = @(Get-ChildItem -LiteralPath $odPath -Directory -Force -ErrorAction SilentlyContinue)
        $l1Stats = foreach ($d in $l1Dirs) {
            $subFiles = @(Get-ChildItem -LiteralPath $d.FullName -File -Recurse -Force -ErrorAction SilentlyContinue)
            $sumB = 0L
            foreach ($sf in $subFiles) { $sumB += [long]$sf.Length }
            [PSCustomObject]@{ Name = $d.Name; Bytes = $sumB; Count = $subFiles.Count }
        }
        $top5 = @($l1Stats | Sort-Object Bytes -Descending | Select-Object -First 5)
        if ($top5.Count -gt 0) {
            $topDirsText = ($top5 | ForEach-Object { "{0}: {1} ({2} arq)" -f $_.Name, (Format-Size -Bytes $_.Bytes), $_.Count }) -join ' | '
        }
    }
    $v8Res = ("Top pastas raiz OneDrive -> {0}" -f $topDirsText)
    $checks.Add([PSCustomObject]@{ Id = 'V08'; Titulo = 'Top Pastas por Tamanho e Quantidade de Arquivos'; Descricao = $v8Desc; Resultado = $v8Res }) | Out-Null

    # V09
    $v9Desc = "Coleta consumo de CPU e memoria (WorkingSet) de processos criticos da sessao (OneDrive, explorer, WINWORD, EXCEL, OUTLOOK, Acrobat, AcroRd32) para correlacionar lentidao e bloqueio de arquivos."
    $ecoNames = @('OneDrive', 'explorer', 'WINWORD', 'EXCEL', 'OUTLOOK', 'Acrobat', 'AcroRd32')
    $ecoProcs = @(Get-Process -Name $ecoNames -ErrorAction SilentlyContinue)
    $ecoSummary = if ($ecoProcs.Count -gt 0) {
        ($ecoProcs | ForEach-Object {
            $cpuStr = if ($null -ne $_.CPU) { "{0:N1}s" -f [double]$_.CPU } else { "N/D" }
            $ramMB  = [math]::Round(([double]$_.WorkingSet64 / 1MB), 1)
            "{0}(PID {1}, RAM {2} MB, CPU {3})" -f $_.ProcessName, $_.Id, $ramMB, $cpuStr
        }) -join ' | '
    } else {
        "Nenhum processo alvo ativo no momento."
    }
    $v9Res = ("Processos ecossistema: {0}" -f $ecoSummary)
    $checks.Add([PSCustomObject]@{ Id = 'V09'; Titulo = 'Processos Criticos (OneDrive, Office, Adobe, Explorer)'; Descricao = $v9Desc; Resultado = $v9Res }) | Out-Null

    # V10
    $v10Desc = "Inspeciona a versao/build e UBR do Windows (CurrentVersion / DisplayVersion / UBR) e verifica chaves de reinicializacao pendente (Component Based Servicing, Windows Update, Session Manager), pois atualizacoes aguardando reboot degradam servicos e I/O."
    $cv = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $buildStr = 'N/D'
    if ($null -ne $cv) {
        $disp = if ($null -ne $cv.PSObject.Properties['DisplayVersion'] -and -not [string]::IsNullOrWhiteSpace([string]$cv.DisplayVersion)) { [string]$cv.DisplayVersion } else { 'Windows' }
        $cbld = if ($null -ne $cv.PSObject.Properties['CurrentBuild']) { [string]$cv.CurrentBuild } else { '0' }
        $ubr  = if ($null -ne $cv.PSObject.Properties['UBR']) { [string]$cv.UBR } else { '0' }
        $buildStr = ("{0} Build {1}.{2}" -f $disp, $cbld, $ubr)
    }
    $pendReboot = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $pendReboot += 'CBS_RebootPending' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $pendReboot += 'WU_RebootRequired' }
    $sm = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction SilentlyContinue
    if ($null -ne $sm -and $null -ne $sm.PSObject.Properties['PendingFileRenameOperations'] -and $null -ne $sm.PendingFileRenameOperations) {
        $pendReboot += 'PendingFileRenameOperations'
    }
    $rebootText = if ($pendReboot.Count -gt 0) { ("SIM ({0})" -f ($pendReboot -join ', ')) } else { 'NAO detectada' }
    $v10Res = ("Sistema: {0} | Reinicializacao pendente: {1}." -f $buildStr, $rebootText)
    $checks.Add([PSCustomObject]@{ Id = 'V10'; Titulo = 'Build/UBR do Windows e Reinicializacao Pendente'; Descricao = $v10Desc; Resultado = $v10Res }) | Out-Null

    Write-Host ""
    Write-Host "--- 10 VERIFICACOES DE INFRAESTRUTURA (DESCRICAO + RESULTADO REAL) ---" -ForegroundColor Cyan
    foreach ($chk in $checks) {
        Write-Host ("[{0}] {1}" -f $chk.Id, $chk.Titulo) -ForegroundColor White
        Write-Host ("  Descricao : {0}" -f $chk.Descricao) -ForegroundColor Gray
        Write-Host ("  Resultado : {0}" -f $chk.Resultado) -ForegroundColor Green
    }

    $actionLog = New-Object System.Collections.Generic.List[string]

    $execOpt = $OptFlag
    if (-not $execOpt -and $safeCleanItems.Count -gt 0) {
        Write-Host ""
        $execOpt = Read-YesNo -Prompt ("Modo diagnostico: deseja marcar {0} arquivo(s) elegiveis ({1}) como apenas nuvem (-AplicarOtimizacao)?" -f $safeCleanItems.Count, (Format-Size -Bytes $totalSafeCleanBytes)) -Default 'N'
    }

    if ($execOpt) {
        $okC = 0
        $okB = 0L
        $failC = 0
        foreach ($t in $safeCleanItems) {
            if (Test-Path -LiteralPath $t.Path) {
                try {
                    $attribTarget = $t.Path -replace '\[', '`[' -replace '\]', '`]'
                    & attrib.exe '+U' '-P' $attribTarget 2>&1 | Out-Null
                    if ($LASTEXITCODE -eq 0) {
                        $okC++
                        $okB += [long]$t.Bytes
                    } else {
                        $failC++
                    }
                } catch {
                    $failC++
                }
            }
        }
        $msg = ("Otimizacao aplicada em {0} arquivo(s) (~{1} sinalizados para liberacao local). Falhas/ignorados: {2}." -f $okC, (Format-Size -Bytes $okB), $failC)
        $actionLog.Add($msg) | Out-Null
        Write-Host $msg -ForegroundColor Green
    } else {
        $msg = "Otimizacao de atributos (-AplicarOtimizacao) nao executada."
        $actionLog.Add($msg) | Out-Null
        Write-Host $msg -ForegroundColor Gray
    }

    Write-Host ""
    $openTM = Read-YesNo -Prompt "Deseja abrir o Gerenciador de Tarefas ('taskmgr.exe' -> Desempenho -> Disco 0 (C:)) para verificar utilizacao/tempo de resposta?" -Default 'N'
    if ($openTM) {
        try {
            Start-Process -FilePath 'taskmgr.exe' -ErrorAction Stop
            $msg = "Gerenciador de Tarefas (taskmgr.exe) aberto para analise em Desempenho > Disco 0 (C:)."
        } catch {
            $msg = ("Falha ao abrir Gerenciador de Tarefas: {0}" -f $_.Exception.Message)
        }
        $actionLog.Add($msg) | Out-Null
        Write-Host $msg -ForegroundColor Green
    } else {
        $msg = "Abertura do Gerenciador de Tarefas ignorada; seguindo o codigo."
        $actionLog.Add($msg) | Out-Null
        Write-Host $msg -ForegroundColor Gray
    }

    Write-Host ""
    $execSys = $SysFlag
    if (-not $execSys) {
        $execSys = Read-YesNo -Prompt "Deseja executar a validacao profunda de imagem/SFC (DISM /CheckHealth e sfc /scannow em sessao elevada) para posterior conferencia do Windows Update?" -Default 'N'
    }

    if ($execSys) {
        if (-not $isAdmin) {
            $msg = "AVISO: -ValidarSistema exige sessao elevada (Administrador). DISM e SFC nao executados."
            $actionLog.Add($msg) | Out-Null
            Write-Host $msg -ForegroundColor Yellow
        } else {
            Write-Host "Executando DISM /CheckHealth..." -ForegroundColor Cyan
            $dismRaw = @(& DISM.exe /Online /Cleanup-Image /CheckHealth 2>&1)
            $dismClean = (@($dismRaw | ForEach-Object { Clean-SfcLine -RawLine ([string]$_) } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) -join ' | '

            Write-Host "Executando sfc /scannow..." -ForegroundColor Cyan
            $sfcRaw = @(& sfc.exe /scannow 2>&1)
            $sfcClean = (@($sfcRaw | ForEach-Object { Clean-SfcLine -RawLine ([string]$_) } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) -join ' | '

            $msg = ("DISM: {0} || SFC: {1} || Conferir 'Configuracoes > Windows Update' na interface." -f $dismClean, $sfcClean)
            $actionLog.Add($msg) | Out-Null
            Write-Host $msg -ForegroundColor Green
        }
    } else {
        $msg = "Validacao profunda de imagem/SFC ignorada; seguindo o codigo."
        $actionLog.Add($msg) | Out-Null
        Write-Host $msg -ForegroundColor Gray
    }

    return [PSCustomObject]@{
        HostName            = [string]$hostName
        UserName            = [string]$userName
        IsAdmin             = [bool]$isAdmin
        OdPath              = if ($null -ne $odPath) { [string]$odPath } else { 'Nao encontrada' }
        TotalC              = [long]$totC
        FreeC               = [long]$freC
        UsedC               = [long]$useC
        PctFreeC            = [double]$pctFreeC
        TotalAllBytes       = [long]$totalAllBytes
        TotalLocalBytes     = [long]$totalLocalBytes
        TotalOnlineBytes    = [long]$totalOnlineBytes
        TotalSafeCleanBytes = [long]$totalSafeCleanBytes
        TotalPendingBytes   = [long]$totalPendingBytes
        LocalItems          = @($localItems.ToArray())
        OnlineItems         = @($onlineItems.ToArray())
        SafeCleanItems      = @($safeCleanItems.ToArray())
        PendingItems        = @($pendingItems.ToArray())
        AllFolders          = @($allFolders)
        AllFiles            = @($allFiles)
        FolderTotals        = $folderTotals
        Checks              = @($checks.ToArray())
        ActionLog           = @($actionLog.ToArray())
    }
}

function Save-InfraReport {
    param ([Parameter(Mandatory = $true)]$Data)

    $tempDir = 'C:\Temp'
    if (-not (Test-Path -LiteralPath $tempDir)) {
        New-Item -Path $tempDir -ItemType Directory -Force | Out-Null
    }

    $rHost = if ($null -ne $Data.PSObject.Properties['HostName'] -and -not [string]::IsNullOrWhiteSpace([string]$Data.HostName)) {
        Sanitize-FileNamePart -Value ([string]$Data.HostName)
    } else {
        Sanitize-FileNamePart -Value ([string]$env:COMPUTERNAME)
    }

    $rUser = if ($null -ne $Data.PSObject.Properties['UserName'] -and -not [string]::IsNullOrWhiteSpace([string]$Data.UserName)) {
        Sanitize-FileNamePart -Value ([string]$Data.UserName)
    } else {
        Sanitize-FileNamePart -Value ([string]$env:USERNAME)
    }

    $fileName   = ("Otimizacao do OneDrive - {0} - {1}.txt" -f $rHost, $rUser)
    $reportPath = Join-Path -Path $tempDir -ChildPath $fileName

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("================================================================================")
    [void]$sb.AppendLine("   FORESEA INFRAESTRUTURA SENIOR - RELATORIO DE OTIMIZACAO DO ONEDRIVE        ")
    [void]$sb.AppendLine("================================================================================")
    [void]$sb.AppendLine(("Data/Hora Geracao : {0}" -f (Get-Date -Format 'dd/MM/yyyy HH:mm:ss')))
    [void]$sb.AppendLine(("Hostname          : {0}" -f $rHost))
    [void]$sb.AppendLine(("Usuario Logado    : {0}" -f $rUser))
    [void]$sb.AppendLine(("Pasta OneDrive    : {0}" -f $Data.OdPath))
    [void]$sb.AppendLine(("Disco C:          : Livre {0} ({1}%) de {2} | Usado {3}" -f (Format-Size -Bytes $Data.FreeC), $Data.PctFreeC, (Format-Size -Bytes $Data.TotalC), (Format-Size -Bytes $Data.UsedC)))
    [void]$sb.AppendLine(("Total Utilizado   : {0}" -f (Format-SizeDetail -Bytes $Data.TotalAllBytes)))
    [void]$sb.AppendLine(("Total Local       : {0} ({1} arquivo(s))" -f (Format-SizeDetail -Bytes $Data.TotalLocalBytes), $Data.LocalItems.Count))
    [void]$sb.AppendLine(("Total Online      : {0} ({1} arquivo(s))" -f (Format-SizeDetail -Bytes $Data.TotalOnlineBytes), $Data.OnlineItems.Count))
    [void]$sb.AppendLine(("Pendente/Em Uso   : {0} ({1} arquivo(s))" -f (Format-SizeDetail -Bytes $Data.TotalPendingBytes), $Data.PendingItems.Count))
    [void]$sb.AppendLine(("Limpeza Segura    : {0} ({1} arquivo(s))" -f (Format-SizeDetail -Bytes $Data.TotalSafeCleanBytes), $Data.SafeCleanItems.Count))

    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    [void]$sb.AppendLine("1. ACOES INTERATIVAS E VALIDACOES EXECUTADAS")
    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    foreach ($act in $Data.ActionLog) {
        [void]$sb.AppendLine(("  - {0}" -f $act))
    }

    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    [void]$sb.AppendLine("2. VERIFICACOES TECNICAS (DESCRICAO DA VERIFICACAO + RESULTADO REAL)")
    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    foreach ($chk in $Data.Checks) {
        [void]$sb.AppendLine(("  [{0}] {1}" -f $chk.Id, $chk.Titulo))
        [void]$sb.AppendLine(("      Descricao do Codigo : {0}" -f $chk.Descricao))
        [void]$sb.AppendLine(("      Resultado Real      : {0}" -f $chk.Resultado))
    }

    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    [void]$sb.AppendLine("3. O QUE ESTA LOCALMENTE E TAMANHO")
    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    foreach ($it in ($Data.LocalItems | Sort-Object Bytes -Descending)) {
        [void]$sb.AppendLine(("  [LOCAL] {0} | {1} | {2}" -f (Format-Size -Bytes $it.Bytes), $it.Status, $it.Path))
    }
    [void]$sb.AppendLine(("  TOTAL LOCAL: {0} arquivo(s) | {1}" -f $Data.LocalItems.Count, (Format-SizeDetail -Bytes $Data.TotalLocalBytes)))

    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    [void]$sb.AppendLine("4. O QUE ESTA ONLINE E TAMANHO")
    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    foreach ($it in ($Data.OnlineItems | Sort-Object Bytes -Descending)) {
        [void]$sb.AppendLine(("  [ONLINE] {0} | {1}" -f (Format-Size -Bytes $it.Bytes), $it.Path))
    }
    [void]$sb.AppendLine(("  TOTAL ONLINE: {0} arquivo(s) | {1}" -f $Data.OnlineItems.Count, (Format-SizeDetail -Bytes $Data.TotalOnlineBytes)))

    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    [void]$sb.AppendLine("5. O QUE PODE SER LIMPO SEM RISCO DE PERDA E TAMANHO")
    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    foreach ($it in ($Data.SafeCleanItems | Sort-Object Bytes -Descending)) {
        [void]$sb.AppendLine(("  [LIMPAR_NUVEM] {0} | {1}" -f (Format-Size -Bytes $it.Bytes), $it.Path))
    }
    [void]$sb.AppendLine(("  TOTAL LIMPEZA SEGURA: {0} arquivo(s) | {1}" -f $Data.SafeCleanItems.Count, (Format-SizeDetail -Bytes $Data.TotalSafeCleanBytes)))

    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    [void]$sb.AppendLine("6. TODAS AS PASTAS E TAMANHOS")
    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    foreach ($k in ($Data.FolderTotals.Keys | Sort-Object)) {
        [void]$sb.AppendLine(("  [PASTA] {0} | {1}" -f (Format-Size -Bytes ([long]$Data.FolderTotals[$k])), $k))
    }

    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    [void]$sb.AppendLine("7. TODOS OS ARQUIVOS E TAMANHOS")
    [void]$sb.AppendLine("--------------------------------------------------------------------------------")
    foreach ($f in ($Data.AllFiles | Sort-Object FullName)) {
        [void]$sb.AppendLine(("  [ARQUIVO] {0} | {1}" -f (Format-Size -Bytes ([long]$f.Length)), $f.FullName))
    }
    [void]$sb.AppendLine("================================================================================")

    Set-Content -LiteralPath $reportPath -Value $sb.ToString() -Encoding UTF8
    Write-Host ("Relatorio salvo com sucesso em: {0}" -f $reportPath) -ForegroundColor Green
}

$lastData = Invoke-InfraOneDriveAudit -OptFlag ([bool]$AplicarOtimizacao) -SysFlag ([bool]$ValidarSistema)

Write-Host ""
$createFile = Read-YesNo -Prompt ("Deseja criar o arquivo de relatorio em C:\Temp\Otimizacao do OneDrive - {0} - {1}.txt?" -f $lastData.HostName, $lastData.UserName) -Default 'S'
if ($createFile) {
    Save-InfraReport -Data $lastData
} else {
    Write-Host "Arquivo de relatorio nao criado conforme opcao 'Nao'. Mantendo todo o status na tela." -ForegroundColor Yellow
}

while ($true) {
    Write-Host ""
    Write-Host "================ MENU INFRAESTRUTURA ONEDRIVE (TELA ATIVA) ================" -ForegroundColor Cyan
    Write-Host "[1] Executar nova varredura e validacao"
    Write-Host "[2] Gerar / atualizar relatorio em C:\Temp"
    Write-Host "[3] Abrir Gerenciador de Tarefas (taskmgr.exe)"
    Write-Host "[0] Encerrar script e retornar ao prompt do PowerShell (sem fechar janela)"
    $menuChoice = Read-Host "Selecione uma opcao"

    switch ($menuChoice.Trim()) {
        '1' {
            $lastData = Invoke-InfraOneDriveAudit -OptFlag $false -SysFlag $false
            $saveNow = Read-YesNo -Prompt "Deseja salvar o relatorio deste ciclo em C:\Temp?" -Default 'S'
            if ($saveNow) { Save-InfraReport -Data $lastData }
        }
        '2' {
            Save-InfraReport -Data $lastData
        }
        '3' {
            try {
                Start-Process -FilePath 'taskmgr.exe' -ErrorAction Stop
            } catch {
                Write-Host ("Falha ao abrir Gerenciador de Tarefas: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
            }
        }
        '0' {
            Write-Host "Script finalizado. Status mantido na tela e prompt PowerShell ativo." -ForegroundColor Green
            break
        }
        default {
            Write-Host "Opcao invalida. Escolha 1, 2, 3 ou 0." -ForegroundColor Yellow
        }
    }
    if ($menuChoice.Trim() -eq '0') { break }
}
