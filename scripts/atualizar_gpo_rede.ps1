#Requires -Version 5.1
<#
.SYNOPSIS
    Verificacao de Windows Enterprise, GPO e Rede (Padrao Foresea) - scripts/atualizar_gpo_rede.ps1
.DESCRIPTION
    PADRAO OBRIGATORIO DE MODULOS FORESEA:

    O QUE ESTE CODIGO FAZ:
    1. Antes de cada comando/etapa, exibe na tela a descricao exata do que o
       codigo ira executar e pede ao tecnico para escolher:
       [S] Sim - Executar este comando agora
       [N] Nao - Nao executar este comando (pular)
    2. Inspeciona versao, build e edicao atual do Windows (alvo: Enterprise).
    3. Executa 'gpupdate /force' para forcar a reaplicacao das diretivas de
       grupo (GPO) internas na estacao.
    4. Limpa o cache DNS, atualiza o registro DNS e aciona a verificacao de
       atualizacoes do Windows Update (wuauserv / UsoClient).
    5. Ao final, pergunta se o tecnico deseja concluir todas as execucoes ou
       nao concluir e retornar ao menu principal.

    O QUE ESTE CODIGO NAO FAZ:
    1. Nao faz upgrade automatico de edicao (ex.: Pro para Enterprise) nem
       baixa/instala sozinho uma versao/build completa do Windows sem fonte
       de atualizacao configurada, permissao/licenciamento adequado ou
       janela de atualizacao/reinicializacao.
    2. Nao cria, altera ou publica politicas dentro da GPO no Active Directory.
    3. Nao substitui reinicializacao do sistema quando exigida por GPO ou
       atualizacao do Windows.
#>

$ErrorActionPreference = 'Continue'

function Invoke-ForeseaEtapaConfirmada {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Progresso,
        [Parameter(Mandatory = $true)]
        [string]$ComandoExibido,
        [Parameter(Mandatory = $true)]
        [string]$DescricaoExecucao,
        [Parameter(Mandatory = $true)]
        [scriptblock]$Acao
    )

    Write-Host ""
    Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkCyan
    Write-Host "[$Progresso] COMANDO: $ComandoExibido" -ForegroundColor Cyan
    Write-Host "O que este código executa: $DescricaoExecucao" -ForegroundColor Gray
    Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkCyan

    do {
        Write-Host "Deseja executar este comando agora?" -ForegroundColor White
        Write-Host "  [S] Sim - Executar este comando" -ForegroundColor Green
        Write-Host "  [N] Não - Não executar este comando" -ForegroundColor Yellow
        $Entrada = Read-Host "Digite S ou N"
        $Escolha = if ($null -ne $Entrada) { $Entrada.Trim().ToUpper() } else { "" }

        if ($Escolha -eq 'S' -or $Escolha -eq 'SIM') {
            Write-Host "  -> Técnico: executando comando..." -ForegroundColor Cyan
            try {
                & $Acao
            }
            catch {
                Write-Warning "Falha durante a execução da etapa: $($_.Exception.Message)"
            }
            return $true
        }
        elseif ($Escolha -eq 'N' -or $Escolha -eq 'NAO' -or $Escolha -eq 'NÃO') {
            Write-Host "  -> Técnico: comando NÃO executado por escolha do operador." -ForegroundColor Yellow
            return $false
        }
        else {
            Write-Host "[AVISO] Opção inválida. Digite 'S' para executar ou 'N' para não executar." -ForegroundColor Red
        }
    } while ($true)
}

Write-Host "================================================================================" -ForegroundColor Cyan
Write-Host " TI FORESEA N2 - VERIFICACAO WINDOWS (ENTERPRISE), GPO E REDE" -ForegroundColor White
Write-Host "================================================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "O QUE ESTE CODIGO FAZ: exibe a descrição de cada comando para você escolher (S/N) antes de executar, verifica a edição/versão do Windows, força 'gpupdate /force', atualiza DNS e dispara busca no Windows Update." -ForegroundColor Gray
Write-Host "O QUE ESTE CODIGO NAO FAZ: não altera GPO no AD, não converte edição/versão do Windows sozinho sem fonte/licença e não reinicia a máquina sem necessidade explícita." -ForegroundColor DarkGray

# ==============================================================================
# 1. VERIFICAR VERSAO E EDICAO ATUAL DO WINDOWS (ALVO: ENTERPRISE)
# ==============================================================================
$Executou1 = Invoke-ForeseaEtapaConfirmada `
    -Progresso "1/5 - 20%" `
    -ComandoExibido "Get-CimInstance -ClassName Win32_OperatingSystem" `
    -DescricaoExecucao "Consulta o nome comercial (Caption), versão e build do Windows para verificar se a estação está na edição Enterprise." `
    -Acao {
        $osInfo = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue
        if ($null -ne $osInfo) {
            Write-Host "  -> Sistema detectado: $($osInfo.Caption) | Versão: $($osInfo.Version) | Build: $($osInfo.BuildNumber)" -ForegroundColor White
            if ($osInfo.Caption -notmatch "Enterprise") {
                Write-Warning "A estação atual não está na edição Enterprise ($($osInfo.Caption)). Uma GPO sozinha não converte a edição do Windows."
            }
            else {
                Write-Host "  -> Estação já está na edição Enterprise." -ForegroundColor Green
            }
        }
        else {
            Write-Warning "Não foi possível consultar os detalhes do sistema operacional."
        }
    }

# ==============================================================================
# 2. FORCAR ATUALIZACAO DAS DIRETRIVAS DE GRUPO (GPO)
# ==============================================================================
$Executou2 = Invoke-ForeseaEtapaConfirmada `
    -Progresso "2/5 - 40%" `
    -ComandoExibido "gpupdate.exe /force" `
    -DescricaoExecucao "Força a reaplicação completa das diretivas de grupo (GPO) de computador e usuário na estação." `
    -Acao {
        $gpCmd = Get-Command -Name "gpupdate.exe" -ErrorAction SilentlyContinue
        if ($null -ne $gpCmd) {
            & $gpCmd.Source /force
        }
        else {
            Write-Warning "Executável gpupdate.exe não encontrado no sistema."
        }
    }

# ==============================================================================
# 3. LIMPAR CACHE DNS LOCAL
# ==============================================================================
$Executou3 = Invoke-ForeseaEtapaConfirmada `
    -Progresso "3/5 - 60%" `
    -ComandoExibido "Clear-DnsClientCache" `
    -DescricaoExecucao "Limpa o cache local de resolução DNS da estação para descartar registros antigos após alterações de GPO ou rede." `
    -Acao {
        if (Get-Command -Name "Clear-DnsClientCache" -ErrorAction SilentlyContinue) {
            Clear-DnsClientCache -ErrorAction SilentlyContinue
            Write-Host "  -> Cache DNS limpo." -ForegroundColor Green
        }
        else {
            Write-Warning "Comando Clear-DnsClientCache não disponível nesta versão do PowerShell."
        }
    }

# ==============================================================================
# 4. REGISTRAR HOST NO DNS
# ==============================================================================
$Executou4 = Invoke-ForeseaEtapaConfirmada `
    -Progresso "4/5 - 80%" `
    -ComandoExibido "ipconfig.exe /registerdns" `
    -DescricaoExecucao "Solicita o registro dinâmico do nome e endereço IP da estação no servidor DNS da rede." `
    -Acao {
        $ipCmd = Get-Command -Name "ipconfig.exe" -ErrorAction SilentlyContinue
        if ($null -ne $ipCmd) {
            & $ipCmd.Source /registerdns | Out-Null
            Write-Host "  -> Registro DNS disparado." -ForegroundColor Green
        }
        else {
            Write-Warning "Executável ipconfig.exe não encontrado no sistema."
        }
    }

# ==============================================================================
# 5. VERIFICAR SERVICO WINDOWS UPDATE E DISPARAR BUSCA DE ATUALIZACOES
# ==============================================================================
$Executou5 = Invoke-ForeseaEtapaConfirmada `
    -Progresso "5/5 - 100%" `
    -ComandoExibido "Start-Service wuauserv + UsoClient.exe ScanDownload" `
    -DescricaoExecucao "Inicia o serviço Windows Update (wuauserv) se necessário e dispara o escaneamento/download de atualizações disponíveis." `
    -Acao {
        $wuService = Get-Service -Name "wuauserv" -ErrorAction SilentlyContinue
        if ($null -ne $wuService) {
            if ($wuService.Status -ne 'Running') {
                Start-Service -Name "wuauserv" -ErrorAction SilentlyContinue
            }
            $usoCmd = Get-Command -Name "UsoClient.exe" -ErrorAction SilentlyContinue
            if ($null -ne $usoCmd) {
                & $usoCmd.Source ScanDownload | Out-Null
                Write-Host "  -> Verificação de atualizações disparada via UsoClient." -ForegroundColor Green
            }
            else {
                Write-Warning "UsoClient.exe não encontrado nesta estação."
            }
        }
        else {
            Write-Warning "Serviço Windows Update (wuauserv) não encontrado nesta estação."
        }
    }

# ==============================================================================
# CONFIRMACAO FINAL DO TECNICO (CONCLUIR OU RETORNAR AO MENU PRINCIPAL)
# ==============================================================================
Write-Host ""
Write-Host "================================================================================" -ForegroundColor Cyan
Write-Host " RESUMO DE EXECUÇÃO DO MÓDULO" -ForegroundColor White
Write-Host "================================================================================" -ForegroundColor Cyan
Write-Host "  Etapa 1 (Win32_OperatingSystem) : $Executou1" -ForegroundColor Gray
Write-Host "  Etapa 2 (gpupdate /force)         : $Executou2" -ForegroundColor Gray
Write-Host "  Etapa 3 (Clear-DnsClientCache)    : $Executou3" -ForegroundColor Gray
Write-Host "  Etapa 4 (ipconfig /registerdns)   : $Executou4" -ForegroundColor Gray
Write-Host "  Etapa 5 (Windows Update / UsoClient): $Executou5" -ForegroundColor Gray
Write-Host ""

do {
    Write-Host "Deseja concluir todas as execuções?" -ForegroundColor Cyan
    Write-Host "  [S] Sim - Concluir todas as execuções" -ForegroundColor Green
    Write-Host "  [N] Não - Não concluir as execuções e retornar ao menu principal" -ForegroundColor Yellow
    $EntradaFim = Read-Host "Digite S ou N"
    $Confirmacao = if ($null -ne $EntradaFim) { $EntradaFim.Trim().ToUpper() } else { "" }

    if ($Confirmacao -eq 'S' -or $Confirmacao -eq 'SIM') {
        Write-Host ""
        Write-Host "Concluído. Suporte N2 Foresea agradece a confiança e a paciência." -ForegroundColor Green
        Read-Host "`nPressione ENTER para voltar ao menu principal"
        break
    }
    elseif ($Confirmacao -eq 'N' -or $Confirmacao -eq 'NAO' -or $Confirmacao -eq 'NÃO') {
        Write-Host ""
        Write-Host "Execuções não concluídas. Retornando ao menu principal..." -ForegroundColor Yellow
        Start-Sleep -Seconds 1
        break
    }
    else {
        Write-Host "[AVISO] Opção inválida. Digite 'S' para concluir ou 'N' para não concluir e voltar ao menu principal." -ForegroundColor Red
    }
} while ($true)
