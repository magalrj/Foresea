#Requires -Version 5.1
<#
.SYNOPSIS
    Otimizacao e Sincronizacao do OneDrive - scripts/Otimizar-OneDrive.ps1
.DESCRIPTION
    Localiza pastas do OneDrive, lista arquivos nao sincronizados com a nuvem,
    identifica arquivos sincronizados que ocupam espaco local na maquina, exibe
    progresso linear de 0% a 100% na mesma linha e solicita confirmacao antes
    de liberar espaco local dos itens sincronizados selecionados.
#>

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

$InicioExecucao = Get-Date
$Hostname       = $env:COMPUTERNAME
$UsuarioExec    = if ([string]::IsNullOrWhiteSpace($env:USERDOMAIN)) { $env:USERNAME } else { "$($env:USERDOMAIN)\$($env:USERNAME)" }

function Get-LoggedInWindowsUser {
    try {
        $ExplorerProc = Get-CimInstance -ClassName Win32_Process -Filter "Name = 'explorer.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $ExplorerProc) {
            $Owner = Invoke-CimMethod -InputObject $ExplorerProc -MethodName GetOwner -ErrorAction SilentlyContinue
            if ($null -ne $Owner -and -not [string]::IsNullOrWhiteSpace($Owner.User)) {
                $UserName = $Owner.User
                $Domain   = $Owner.Domain
                $FullName = if ([string]::IsNullOrWhiteSpace($Domain)) { $UserName } else { "$Domain\$UserName" }
                return [PSCustomObject]@{
                    Username = $UserName
                    FullName = $FullName
                }
            }
        }
    }
    catch { }

    return [PSCustomObject]@{
        Username = $env:USERNAME
        FullName = $UsuarioExec
    }
}

function Get-OneDriveFolders {
    $Pastas = New-Object System.Collections.Generic.List[string]
    $Candidatos = @(
        $env:OneDriveCommercial,
        $env:OneDriveConsumer,
        $env:OneDrive
    )

    foreach ($c in $Candidatos) {
        if (-not [string]::IsNullOrWhiteSpace($c) -and (Test-Path -LiteralPath $c)) {
            $Full = [System.IO.Path]::GetFullPath($c)
            if (-not $Pastas.Contains($Full)) {
                $Pastas.Add($Full)
            }
        }
    }

    $UserProfile = $env:USERPROFILE
    if (-not [string]::IsNullOrWhiteSpace($UserProfile) -and (Test-Path -LiteralPath $UserProfile)) {
        Get-ChildItem -LiteralPath $UserProfile -Directory -Filter "OneDrive*" -ErrorAction SilentlyContinue | ForEach-Object {
            if (-not $Pastas.Contains($_.FullName)) {
                $Pastas.Add($_.FullName)
            }
        }
    }

    return $Pastas.ToArray()
}

function Write-LinearProgress {
    param(
        [int]$Percentual,
        [string]$Rotulo = "Escaneando"
    )

    $Pct = [Math]::Max(0, [Math]::Min(100, $Percentual))
    $LarguraBarra = 30
    $Preenchidos  = [int][Math]::Round(($Pct / 100.0) * $LarguraBarra)
    $Vazios       = $LarguraBarra - $Preenchidos
    $Barra        = ("#" * $Preenchidos) + ("-" * $Vazios)
    $Linha        = "`r  {0}: [{1}] {2,3}%   " -f $Rotulo, $Barra, $Pct

    Write-Host -NoNewline $Linha -ForegroundColor Cyan
}

# Constantes de atributos OneDrive (Files On-Demand)
# 0x00080000 = FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS (somente nuvem / online-only)
# 0x00100000 = FILE_ATTRIBUTE_PINNED (fixado localmente)
$AttrRecallOnDataAccess = 0x00080000
$AttrPinned             = 0x00100000

$UsuarioSessao  = Get-LoggedInWindowsUser
$Usuario        = $UsuarioSessao.FullName
$PastasOneDrive = Get-OneDriveFolders

Write-Host "=== TI FORESEA N2 - OTIMIZACAO ONEDRIVE ===" -ForegroundColor Cyan
Write-Host ""
Write-Host "O que este modulo faz: verifica as pastas do OneDrive, lista os arquivos nao sincronizados com a nuvem e identifica os arquivos ja sincronizados que ocupam espaco local para voce escolher se deseja liberar espaco." -ForegroundColor Gray
Write-Host ""

if (-not $PastasOneDrive -or $PastasOneDrive.Count -eq 0) {
    Write-Host "Resultado: Nenhuma pasta do OneDrive foi encontrada para o usuario ($Usuario)." -ForegroundColor Yellow
    Read-Host "`nPressione ENTER para voltar ao menu"
    return
}

Write-Host "Resultado inicial: Encontrada(s) $($PastasOneDrive.Count) pasta(s) do OneDrive:" -ForegroundColor Green
foreach ($p in $PastasOneDrive) {
    Write-Host "  - $p" -ForegroundColor White
}
Write-Host ""

# Coleta de arquivos
$ArquivosEncontrados = New-Object System.Collections.Generic.List[System.IO.FileInfo]
foreach ($pasta in $PastasOneDrive) {
    Get-ChildItem -LiteralPath $pasta -File -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
        $ArquivosEncontrados.Add($_)
    }
}

$TotalArquivos      = $ArquivosEncontrados.Count
$NaoSincronizados   = New-Object System.Collections.Generic.List[PSCustomObject]
$SincronizadosLocais = New-Object System.Collections.Generic.List[PSCustomObject]

if ($TotalArquivos -eq 0) {
    Write-LinearProgress -Percentual 100 -Rotulo "Escaneando"
    Write-Host ""
    Write-Host ""
    Write-Host "Resultado: Nenhum arquivo encontrado nas pastas do OneDrive." -ForegroundColor Yellow
    Read-Host "`nPressione ENTER para voltar ao menu"
    return
}

Write-LinearProgress -Percentual 0 -Rotulo "Escaneando"

for ($i = 0; $i -lt $TotalArquivos; $i++) {
    $arq  = $ArquivosEncontrados[$i]
    $attr = [int]$arq.Attributes

    $EstaOnlineOnly = (($attr -band $AttrRecallOnDataAccess) -eq $AttrRecallOnDataAccess)
    $EstaPinned     = (($attr -band $AttrPinned) -eq $AttrPinned)

    if ($arq.Length -eq 0 -and -not $EstaOnlineOnly) {
        $NaoSincronizados.Add([PSCustomObject]@{
            Caminho   = $arq.FullName
            TamanhoMB = 0
            Motivo    = "Arquivo vazio ou sincronizacao pendente"
        })
    }
    elseif (-not $EstaOnlineOnly -and -not $EstaPinned -and $arq.Length -gt 0) {
        $SincronizadosLocais.Add([PSCustomObject]@{
            FileInfo  = $arq
            Caminho   = $arq.FullName
            TamanhoMB = [Math]::Round(($arq.Length / 1MB), 2)
        })
    }

    $Passo = [Math]::Max(1, [int]($TotalArquivos / 100))
    if ((($i + 1) % $Passo -eq 0) -or (($i + 1) -eq $TotalArquivos)) {
        $PctAtual = [int][Math]::Floor((($i + 1) / $TotalArquivos) * 100)
        Write-LinearProgress -Percentual $PctAtual -Rotulo "Escaneando"
    }
}

Write-LinearProgress -Percentual 100 -Rotulo "Escaneando"
Write-Host ""
Write-Host ""

# Exibe todos os arquivos nao sincronizados com a nuvem
Write-Host "=== ARQUIVOS NAO SINCRONIZADOS COM A NUVEM ($($NaoSincronizados.Count)) ===" -ForegroundColor Yellow
if ($NaoSincronizados.Count -eq 0) {
    Write-Host "  Nenhum arquivo nao sincronizado encontrado." -ForegroundColor Gray
}
else {
    foreach ($item in $NaoSincronizados) {
        Write-Host ("  [NAO SINCRONIZADO] {0} ({1} MB)" -f $item.Caminho, $item.TamanhoMB) -ForegroundColor Red
    }
}
Write-Host ""

# Exibe resumo dos arquivos sincronizados que ocupam espaco local na maquina
$SomaMB = ($SincronizadosLocais | Measure-Object -Property TamanhoMB -Sum).Sum
$EspacoOcupadoMB = if ($null -ne $SomaMB) { [Math]::Round([double]$SomaMB, 2) } else { 0 }

Write-Host "=== ARQUIVOS SINCRONIZADOS NA MAQUINA OCUPANDO ESPACO ($($SincronizadosLocais.Count) | $EspacoOcupadoMB MB) ===" -ForegroundColor Cyan

if ($SincronizadosLocais.Count -eq 0) {
    Write-Host "  Nenhum arquivo sincronizado ocupando espaco local no momento." -ForegroundColor Gray
    Read-Host "`nPressione ENTER para voltar ao menu"
    return
}

foreach ($item in $SincronizadosLocais) {
    Write-Host ("  [SINCRONIZADO LOCAL] {0} ({1} MB)" -f $item.Caminho, $item.TamanhoMB) -ForegroundColor White
}
Write-Host ""

# Pergunta se deseja liberar espaco dos arquivos sincronizados na maquina
$RespLiberar = Read-Host "Deseja liberar espaco local (manter apenas na nuvem) dos arquivos sincronizados listados acima? (S/N)"
if ($RespLiberar -notmatch '^[Ss]$') {
    Write-Host ""
    Write-Host "Resultado: Operacao cancelada. Nenhum arquivo sincronizado foi alterado." -ForegroundColor Yellow
    Read-Host "`nPressione ENTER para voltar ao menu"
    return
}

# Confirmacao final antes de realizar a liberacao de espaco
Write-Host ""
$ConfirmacaoFinal = Read-Host "CONFIRMACAO FINAL: Tem certeza de que deseja liberar $EspacoOcupadoMB MB dos arquivos sincronizados na maquina? Digite SIM para confirmar"
if ($ConfirmacaoFinal -ne 'SIM') {
    Write-Host ""
    Write-Host "Resultado: Confirmacao nao recebida ('SIM'). Nenhuma alteracao foi aplicada." -ForegroundColor Yellow
    Read-Host "`nPressione ENTER para voltar ao menu"
    return
}

# Execucao da liberacao de espaco local (apenas arquivos sincronizados presentes na maquina)
$Liberados = 0
$Falhas    = 0
$TotalSync = $SincronizadosLocais.Count

Write-Host ""
Write-LinearProgress -Percentual 0 -Rotulo "Liberando"

for ($j = 0; $j -lt $TotalSync; $j++) {
    $alvo = $SincronizadosLocais[$j]
    try {
        & attrib.exe +U -P "$($alvo.Caminho)" 2>$null
        if ($LASTEXITCODE -eq 0) {
            $Liberados++
        }
        else {
            $Falhas++
        }
    }
    catch {
        $Falhas++
    }

    $PassoSync = [Math]::Max(1, [int]($TotalSync / 100))
    if ((($j + 1) % $PassoSync -eq 0) -or (($j + 1) -eq $TotalSync)) {
        $PctSync = [int][Math]::Floor((($j + 1) / $TotalSync) * 100)
        Write-LinearProgress -Percentual $PctSync -Rotulo "Liberando"
    }
}

Write-LinearProgress -Percentual 100 -Rotulo "Liberando"
Write-Host ""
Write-Host ""

# Gravacao do relatorio em C:\temp
$PastaRelatorio = "C:\temp"
if (-not (Test-Path -LiteralPath $PastaRelatorio)) {
    New-Item -Path $PastaRelatorio -ItemType Directory -Force | Out-Null
}

$UsuarioLimpo = ($UsuarioSessao.Username -replace '[\\/:*?"<>|]', '_').Trim()
$HostLimpo    = ($Hostname -replace '[\\/:*?"<>|]', '_').Trim()
$NomeLog      = "Relatório_OneDrive_Foresea - $HostLimpo - $UsuarioLimpo.txt"
$CaminhoLog   = Join-Path -Path $PastaRelatorio -ChildPath $NomeLog

$ListaNaoSyncTexto = if ($NaoSincronizados.Count -gt 0) {
    ($NaoSincronizados | ForEach-Object { " - $($_.Caminho) ($($_.Motivo))" }) -join "`r`n"
}
else {
    " - Nenhum"
}

$LinhasLog = @(
    "================================================================================",
    "                   RELATORIO DE OTIMIZACAO DO ONEDRIVE                          ",
    "================================================================================",
    "Hostname         : $Hostname",
    "Usuario Sessao   : $Usuario",
    "Conta Execucao   : $UsuarioExec",
    "Data / Hora      : $((Get-Date).ToString('dd/MM/yyyy HH:mm:ss'))",
    "Nao Sincronizados: $($NaoSincronizados.Count)",
    "Sincronizados Lib: $Liberados",
    "Falhas           : $Falhas",
    "Espaco Alvo (MB) : $EspacoOcupadoMB MB",
    "--------------------------------------------------------------------------------",
    "ARQUIVOS NAO SINCRONIZADOS:",
    $ListaNaoSyncTexto,
    "================================================================================"
)

$LinhasLog | Out-File -FilePath $CaminhoLog -Encoding UTF8 -Force

$DuracaoSeg = [Math]::Round(((Get-Date) - $InicioExecucao).TotalSeconds, 2)
Write-Host "Resultado: Concluido em ${DuracaoSeg}s! Arquivos liberados: $Liberados | Falhas: $Falhas." -ForegroundColor Green
Write-Host "Relatorio salvo em: $CaminhoLog" -ForegroundColor White
Read-Host "`nPressione ENTER para voltar ao menu"
