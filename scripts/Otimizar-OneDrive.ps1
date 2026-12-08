#requires -Version 5.1
<#
.SYNOPSIS
    Otimizar-OneDrive.ps1
    Relatorio executivo de Infraestrutura e Otimizacao do OneDrive em C:\Temp,
    com descricoes tecnicas de cada verificacao seguidas dos resultados reais,
    comparativo Local x Online, validacoes interativas e menu persistente.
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
    if ($Bytes -ge 1GB) { return ("{0:N2} GB" -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ("{0:N2} MB" -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ("{0:N2} KB" -f ($Bytes / 1KB)) }
    return ("{0} B" -f $Bytes)
}

function Format-SizeDetail {
    param ([long]$Bytes)
    return ("{0} ({1:N0} bytes)" -f (Format-Size $Bytes), $Bytes)
}

function Test-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $p  = New-Object Security.Principal.WindowsPrincipal($id)
        return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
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
        $suffix = if ($Default.ToUpper() -eq 'S') { '[S/n]' } else { '[s/N]' }
        $ans = Read-Host ("{0} {1}" -f $Prompt, $suffix)
        if ([string]::IsNullOrWhiteSpace($ans)) { $ans = $Default }
        switch ($ans.Trim().ToUpper()) {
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
    $fs = $null
    try {
        $fs = [System.IO.File]::Open($FilePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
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
            return $path
        }
    }
    return $null
}

function Invoke-InfraOneDriveAudit {
    param (
        [bool]$OptFlag,
        [bool]$SysFlag
    )

    $hostName = $env:COMPUTERNAME
    $userName = $env:USERNAME
    $isAdmin  = Test-IsAdmin
    $odPath   = Get-OneDriveRoot -UserName $userName

    Write-Host ""
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host ("  AUDITORIA INFRAESTRUTURA & ONEDRIVE | HOST: {0} | USUARIO: {1}" -f $hostName, $userName) -ForegroundColor Cyan
    Write-Host "================================================================================" -ForegroundColor Cyan

    # Estado inicial do processo OneDrive (coletado uma unica vez antes da varredura)
    $odProcsInitial = @(Get-Process -Name 'OneDrive' -ErrorAction SilentlyContinue)
    $odRunning      = ($odProcsInitial.Count -gt 0)

    # Coleta base de arquivos e pastas do OneDrive
    $allFolders   = @()
    $allFiles     = @()
    $folderTotals = @{}

    if ($null -ne $odPath) {
        Write-Host ("Varrendo estrutura em: {0} (aguarde...)" -f $odPath) -ForegroundColor Cyan
        $allFolders = @(Get-ChildItem -LiteralPath $odPath -Directory -Recurse -Force -ErrorAction SilentlyContinue)
        $allFiles   = @(Get-ChildItem -LiteralPath $odPath -File -Recurse -Force -ErrorAction SilentlyContinue)
        $folderTotals[$odPath] = 0L
        foreach ($d in $allFolders) {
            $folderTotals[$d.FullName] = 0L
        }
    } else {
        Write-Host ("AVISO: Pasta do OneDrive nao localizada para o usuario '{0}'." -f $userName) -ForegroundColor Red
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
        foreach ($f in $allFiles) {
            $len = [long]$f.Length
            $totalAllBytes += $len

            # Acumula tamanho na pasta pai e ancestrais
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
            $isPinned  = (($attrs -band 0x80000) -ne 0) # FILE_ATTRIBUTE_PINNED
            $isTempExt = ($f.Extension.ToLowerInvariant() -in @('.tmp', '.temp', '.partial', '.crdownload', '.odl', '.lock'))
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
        }
    }

    # --- EXIBICAO COMPARATIVA LOCAL X ONLINE NA TELA ---
    Write-Host ""
    Write-Host "--- COMPARATIVO: LOCAL VS. ONLINE E PENDENCIAS DE SINCRONIZACAO ---" -ForegroundColor Magenta
    $compTable = @(
        [PSCustomObject]@{
            Categoria     = 'Arquivos LOCAIS (presentes no disco)'
            Quantidade    = $localItems.Count
            Tamanho_Total = Format-SizeDetail $totalLocalBytes
            Observacao    = 'Ocupam espaco no disco C: agora'
        },
        [PSCustomObject]@{
            Categoria     = 'Arquivos ONLINE (apenas nuvem)'
            Quantidade    = $onlineItems.Count
            Tamanho_Total = Format-SizeDetail $totalOnlineBytes
            Observacao    = 'Placeholders na nuvem sem dados locais'
        },
        [PSCustomObject]@{
            Categoria     = 'Pendentes / Em uso / Recentes'
            Quantidade    = $pendingItems.Count
            Tamanho_Total = Format-SizeDetail $totalPendingBytes
            Observacao    = 'Aguardam estabilizacao ou fechamento'
        },
        [PSCustomObject]@{
            Categoria     = 'Elegiveis p/ liberar espaco (sem perda)'
            Quantidade    = $safeCleanItems.Count
            Tamanho_Total = Format-SizeDetail $totalSafeCleanBytes
            Observacao    = 'Podem virar apenas-nuvem (+U -P)'
        }
    )
    $compTable | Format-Table -AutoSize

    # --- EXIBICAO DAS 3 CLASSIFICACOES EXPLICITAS NA TELA ---
    Write-Host "--- 1. O QUE ESTA LOCALMENTE (ARQUIVOS E TAMANHOS) ---" -ForegroundColor Green
    if ($localItems.Count -eq 0) {
        Write-Host "  Nenhum arquivo local encontrado." -ForegroundColor Gray
    } else {
        foreach ($it in ($localItems | Sort-Object Bytes -Descending)) {
            Write-Host ("  [LOCAL]  {0} | {1} | {2}" -f (Format-Size $it.Bytes), $it.Status, $it.Path)
        }
    }
    Write-Host ("  TOTAL LOCAL: {0} arquivo(s) | {1}" -f $localItems.Count, (Format-SizeDetail $totalLocalBytes)) -ForegroundColor Green

    Write-Host ""
    Write-Host "--- 2. O QUE ESTA ONLINE (ARQUIVOS E TAMANHOS) ---" -ForegroundColor Cyan
    if ($onlineItems.Count -eq 0) {
        Write-Host "  Nenhum arquivo marcado como apenas-nuvem (Offline+ReparsePoint) no momento." -ForegroundColor Gray
    } else {
        foreach ($it in ($onlineItems | Sort-Object Bytes -Descending)) {
            Write-Host ("  [ONLINE] {0} | {1}" -f (Format-Size $it.Bytes), $it.Path)
        }
    }
    Write-Host ("  TOTAL ONLINE: {0} arquivo(s) | {1}" -f $onlineItems.Count, (Format-SizeDetail $totalOnlineBytes)) -ForegroundColor Cyan

    Write-Host ""
    Write-Host "--- 3. O QUE PODE SER LIMPO SEM RISCO DE PERDA (LIBERAR ESPACO LOCAL) ---" -ForegroundColor Yellow
    if ($safeCleanItems.Count -eq 0) {
        Write-Host "  Nenhum arquivo local elegivel sem bloqueio/pendencia no momento." -ForegroundColor Gray
    } else {
        foreach ($it in ($safeCleanItems | Sort-Object Bytes -Descending)) {
            Write-Host ("  [LIMPAR/NUVEM] {0} | {1}" -f (Format-Size $it.Bytes), $it.Path)
        }
    }
    Write-Host ("  TOTAL ELEGIVEL PARA LIBERAR ESPACO LOCAL: {0} arquivo(s) | {1}" -f $safeCleanItems.Count, (Format-SizeDetail $totalSafeCleanBytes)) -ForegroundColor Yellow

    if ($pendingItems.Count -gt 0) {
        Write-Host ""
        Write-Host "--- ARQUIVOS COM PENDENCIA / EM USO / ALTERACAO RECENTE ---" -ForegroundColor Red
        foreach ($pItem in $pendingItems) {
            Write-Host ("  [PENDENTE/USO] {0} | Motivo: {1} | {2}" -f (Format-Size $pItem.Bytes), $pItem.Reason, $pItem.Path) -ForegroundColor Red
        }
    }

    # --- CONSTRUCAO DAS 10 VERIFICACOES COM DESCRICAO + RESULTADO REAL ---
    $checks = New-Object System.Collections.Generic.List[object]

    # V01: Pinned vs Unpinned
    $v1Desc = "Analisa o atributo FILE_ATTRIBUTE_PINNED (0x80000) nos itens do OneDrive para diferenciar arquivos fixados para uso offline daqueles apenas hidratados por acesso, evitando que arquivos fixados sejam convertidos indevidamente para apenas-nuvem."
    $v1Res  = ("Arquivos fixados (Pinned): {0} | Volume fixado: {1} | Itens nao fixados elegiveis para liberar espaco: {2} ({3})." -f $pinnedItems.Count, (Format-SizeDetail $totalPinnedBytes), $safeCleanItems.Count, (Format-SizeDetail $totalSafeCleanBytes))
    $checks.Add([PSCustomObject]@{ Id = 'V01'; Titulo = 'Arquivos Fixados (Pinned vs. Unpinned)'; Descricao = $v1Desc; Resultado = $v1Res }) | Out-Null

    # V02: Caminhos longos (>260 chars)
    $v2Desc = "Verifica caminhos completos com comprimento superior a 260 caracteres (MAX_PATH) dentro da arvore do OneDrive, que frequentemente causam falhas de sincronizacao, bloqueio em APIs legadas ou erros ao abrir/salvar documentos no Office e Acrobat."
    $sampleLong = if ($longPathItems.Count -gt 0) { " Exemplos: " + (($longPathItems | Select-Object -First 3 | ForEach-Object { "{0} ({1} chars)" -f $_.Path, $_.Len }) -join '; ') } else { "" }
    $v2Res  = ("Arquivos com caminho > 260 caracteres: {0}.{1}" -f $longPathItems.Count, $sampleLong)
    $checks.Add([PSCustomObject]@{ Id = 'V02'; Titulo = 'Caminhos Longos (>260 Caracteres)'; Descricao = $v2Desc; Resultado =$v2Res }) | Out-Null

    # V03: Conflitos de sincronizacao (-Hostname)
    $v3Desc = "Identifica arquivos cujo nome base termina com '-<HOSTNAME>', padrao caracteristico de conflito de sincronizacao ou edicao concorrente no OneDrive, prevenindo sobrescrita ou perda de versao durante limpeza de cache."
    $conflictBytes = 0L
    foreach ($ci in $conflictItems) {$conflictBytes += [long]$ci.Bytes }$v3Res = ("Arquivos com sufixo de conflito '-{0}': {1} ({2})." -f $hostName,$conflictItems.Count, (Format-SizeDetail $conflictBytes))$checks.Add([PSCustomObject]@{ Id = 'V03'; Titulo = 'Conflitos de Sincronizacao (-Hostname)'; Descricao = $v3Desc; Resultado =$v3Res }) | Out-Null

    # V04: Known Folders redirecionadas para OneDrive
    $v4Desc = "Consulta as pastas conhecidas do perfil do usuario (Desktop, Documents, Pictures) no registro para verificar se estao redirecionadas para dentro da raiz do OneDrive, explicando inclusao automatica de arquivos pesados na sincronizacao."
    $kfList = @()
    if ($null -ne $odPath) {$shellReg = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction SilentlyContinue
        foreach ($prop in @('Desktop', 'Personal', 'My Pictures')) {
            if ($null -ne $shellReg -and$null -ne $shellReg.$prop) {
                $expVal = [Environment]::ExpandEnvironmentVariables([string]$shellReg.$prop)$inOd = $expVal.StartsWith($odPath, [StringComparison]::OrdinalIgnoreCase)
                $kfList += ("{0}='{1}' [NoOneDrive={2}]" -f $prop, $expVal,$inOd)
            }
        }
    }
    $v4Res = if ($kfList.Count -gt 0) { ($kfList -join ' | ') } else { "Nao foi possivel ler User Shell Folders ou pasta OneDrive ausente." }
    $checks.Add([PSCustomObject]@{ Id = 'V04'; Titulo = 'Known Folders Redirecionadas (Desktop/Documents/Pictures)'; Descricao = $v4Desc; Resultado =$v4Res }) | Out-Null

    # V05: Estado do cliente OneDrive e logs locais
    $v5Desc = "Verifica a presenca e consumo de memoria do processo OneDrive.exe, versao do cliente e volume de arquivos de diagnostico em %LocalAppData%\Microsoft\OneDrive\logs para distinguir sobrecarga de dados de travamento do agente."
    $odProcs = @(Get-Process -Name 'OneDrive' -ErrorAction SilentlyContinue)$odVer = 'N/D'
    if ($odProcs.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($odProcs[0].Path)) {
        $verObj = Get-Item -LiteralPath$odProcs[0].Path -ErrorAction SilentlyContinue
        if ($null -ne$verObj) { $odVer =$verObj.VersionInfo.FileVersion }
    }
    $odRamSum = 0L
    foreach ($op in $odProcs) {$odRamSum += [long]$op.WorkingSet64 }$odRam = [math]::Round(($odRamSum / 1MB), 1)$logDir = Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Microsoft\OneDrive\logs'$logBytes = 0L
    if (Test-Path -LiteralPath $logDir) {
        $logFiles = @(Get-ChildItem -LiteralPath$logDir -File -Recurse -ErrorAction SilentlyContinue)
        foreach ($lf in$logFiles) { $logBytes += [long]$lf.Length }
    }
    $v5Res = ("Status={0} | Instancias={1} | Versao={2} | RAM={3} MB | LogsLocais={4}." -f $(if ($odProcs.Count -gt 0) { 'ATIVO' } else { 'INATIVO' }),$odProcs.Count, $odVer,$odRam, (Format-SizeDetail $logBytes))$checks.Add([PSCustomObject]@{ Id = 'V05'; Titulo = 'Estado do Agente OneDrive e Logs Locais'; Descricao = $v5Desc; Resultado =$v5Res }) | Out-Null

    # V06: Saude fisica e logica do disco C: (SMART/PhysicalDisk + Volume)
    $v6Desc = "Avalia a integridade operacional e tipo de midia do disco fisico (Get-PhysicalDisk) e o estado de saude/sistema de arquivos do volume C: (Get-Volume), isolando gargalos de I/O causados por degradacao de armazenamento."
    $physInfo = @()
    try {
        foreach ($pd in @(Get-PhysicalDisk -ErrorAction SilentlyContinue)) {
            $physInfo += ("{0} ({1}, {2}, Health={3}, OpStatus={4})" -f $pd.FriendlyName, $pd.MediaType, (Format-Size ([long]$pd.Size)), $pd.HealthStatus, $pd.OperationalStatus)
        }
    } catch {}
    $volObj = Get-Volume -DriveLetter 'C' -ErrorAction SilentlyContinue$volInfo = if ($null -ne$volObj) { ("Volume C: Health={0}, FileSystem={1}, AllocUnit={2}B" -f $volObj.HealthStatus, $volObj.FileSystem, $volObj.AllocationUnitSize) } else { "Volume C: N/D" }
    $v6Res = ("{0} | DiscosFisicos: {1}" -f $volInfo, $(if ($physInfo.Count -gt 0) { $physInfo -join '; ' } else { 'N/D' }))$checks.Add([PSCustomObject]@{ Id = 'V06'; Titulo = 'Saude Fisica e Logica do Disco C: (SMART/Volume)'; Descricao = $v6Desc; Resultado =$v6Res }) | Out-Null

    # V07: Espaco livre em C: e arquivo de paginacao (pagefile.sys)
    $v7Desc = "Mede o percentual e gigabytes livres no disco C: frente ao limiar seguro de operacao do Windows e verifica a presenca/tamanho do arquivo de paginacao (pagefile.sys), critico quando o disco aproxima-se da saturacao."
    $ldC = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='C:'"
    $totC = if ($null -ne$ldC) { [long]$ldC.Size } else { 0L }$freC = if ($null -ne$ldC) { [long]$ldC.FreeSpace } else { 0L }$useC = $totC -$freC
    $pctFreeC = if ($totC -gt 0) { [math]::Round(($freC / $totC) * 100, 1) } else { 0 }
    $pfItem = Get-Item -LiteralPath 'C:\pagefile.sys' -Force -ErrorAction SilentlyContinue$pfSize = if ($null -ne$pfItem) { Format-SizeDetail ([long]$pfItem.Length) } else { 'Nao localizado/gerenciado' }$v7Res = ("Disco C: Livre={0} ({1}%) de {2} | Usado={3} | pagefile.sys={4}." -f (Format-Size $freC),$pctFreeC, (Format-Size $totC), (Format-Size$useC), $pfSize)$checks.Add([PSCustomObject]@{ Id = 'V07'; Titulo = 'Espaco Livre em C: e Arquivo de Paginacao'; Descricao = $v7Desc; Resultado =$v7Res }) | Out-Null

    # V08: Top subpastas por volume e contagem de arquivos
    $v8Desc = "Agrupa os diretorios de primeiro nivel dentro da pasta do OneDrive por tamanho total e quantidade de arquivos, identificando rapidamente quais areas concentram maior volume de dados ou alta densidade de pequenos arquivos."
    $topDirsText = "N/D"
    if ($null -ne$odPath) {
        $l1Dirs = @(Get-ChildItem -LiteralPath$odPath -Directory -Force -ErrorAction SilentlyContinue)
        $l1Stats = foreach ($d in $l1Dirs) {$subFiles = @(Get-ChildItem -LiteralPath $d.FullName -File -Recurse -Force -ErrorAction SilentlyContinue)$sumB = 0L
            foreach ($sf in$subFiles) { $sumB += [long]$sf.Length }
            [PSCustomObject]@{ Name = $d.Name; Bytes = $sumB; Count =$subFiles.Count }
        }
        $top5 = @($l1Stats | Sort-Object Bytes -Descending | Select-Object -First 5)
        if ($top5.Count -gt 0) {$topDirsText = ($top5 | ForEach-Object { "{0}: {1} ({2} arq)" -f $_.Name, (Format-Size $_.Bytes),$_.Count }) -join ' | '
        }
    }
    $v8Res = ("Top pastas raiz OneDrive -> {0}" -f $topDirsText)$checks.Add([PSCustomObject]@{ Id = 'V08'; Titulo = 'Top Pastas por Tamanho e Quantidade de Arquivos'; Descricao = $v8Desc; Resultado =$v8Res }) | Out-Null

    # V09: Processos criticos do ecossistema (OneDrive, Explorer, Office, Adobe)
    $v9Desc = "Coleta consumo de CPU e memoria (WorkingSet) de processos criticos da sessao (OneDrive, explorer, WINWORD, EXCEL, OUTLOOK, Acrobat, AcroRd32) para correlacionar lentidao e
