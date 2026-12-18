# LoL Friend Cleaner - remove da lista de amigos quem não joga LoL há muito tempo
# Usa a API local do cliente (LCU). Nada é removido sem você revisar e confirmar.
# -AutoScan: começa a escanear assim que abrir
param([switch]$AutoScan)

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

# O cliente usa certificado autoassinado em 127.0.0.1: ignorar validação só para isso
Add-Type @"
using System.Net;
using System.Security.Cryptography.X509Certificates;
public class LcuTrustAll : ICertificatePolicy {
    public bool CheckValidationResult(ServicePoint sp, X509Certificate cert, WebRequest req, int problem) { return true; }
}
"@
[Net.ServicePointManager]::CertificatePolicy = New-Object LcuTrustAll
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Net.ServicePointManager]::DefaultConnectionLimit = 32

$LogPath = Join-Path $PSScriptRoot 'removidos.txt'

# Atenção: PowerShell não diferencia maiúsculas; nunca usar uma variável $s em funções (colide com $S)
$S = @{ auth = $null; jobs = @(); pool = $null; total = 0; done = 0; scanning = $false; userMarked = $false }

# ------------------------------------------------------------ LCU
function Read-SharedFile($path) {
    $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
    try { (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Close() }
}

function Get-LcuAuth {
    $proc = Get-CimInstance Win32_Process -Filter "Name='LeagueClientUx.exe'" -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $proc) { return $null }
    $port = $null; $token = $null
    $cmd = [string]$proc.CommandLine
    if ($cmd -match '--app-port=(\d+)') { $port = $Matches[1] }
    if ($cmd -match '--remoting-auth-token=([\w-]+)') { $token = $Matches[1] }
    if (-not ($port -and $token)) {
        $dirs = @()
        if ($cmd -match '--install-directory=([^"]+?)(?:"|\s--|$)') { $dirs += $Matches[1].Trim() }
        if ($proc.ExecutablePath) { $dirs += (Split-Path $proc.ExecutablePath) }
        $dirs += 'C:\Riot Games\League of Legends'
        foreach ($d in $dirs) {
            $lf = Join-Path $d 'lockfile'
            if (Test-Path $lf) { $parts = (Read-SharedFile $lf).Split(':'); $port = $parts[2]; $token = $parts[3]; break }
        }
    }
    if (-not ($port -and $token)) { return $null }
    $b64 = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("riot:$token"))
    return @{ Base = "https://127.0.0.1:$port"; Auth = "Basic $b64" }
}

# Lê JSON como UTF-8 (o PowerShell 5.1 erra os acentos quando o cliente não informa o charset)
function Get-LcuJson($path) {
    $r = Invoke-WebRequest -UseBasicParsing -Uri ($S.auth.Base + $path) -Headers @{ Authorization = $S.auth.Auth } -TimeoutSec 15
    [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json
}

function Invoke-Lcu($method, $path) {
    Invoke-RestMethod -Uri ($S.auth.Base + $path) -Method $method -Headers @{ Authorization = $S.auth.Auth } -TimeoutSec 15
}

# Roda em paralelo: data (ms) da última partida de LoL do amigo, -1 = sem histórico, -2 = erro
$LastGameScript = {
    param($base, $auth, $puuid, $summonerId)
    # Sem conta de LoL neste servidor (só Valorant, outra região...)
    if (-not $summonerId -or $summonerId -eq '0') { return [int64]-1 }
    # O cliente às vezes demora/recusa quando recebe muitas consultas: tenta até 3 vezes
    for ($try = 1; $try -le 3; $try++) {
        try {
            $r = Invoke-RestMethod -Uri "$base/lol-match-history/v1/products/lol/$puuid/matches?begIndex=0&endIndex=0" -Headers @{ Authorization = $auth } -TimeoutSec 30
            $max = [int64]-1
            foreach ($g in @($r.games.games)) { if ($g -and [int64]$g.gameCreation -gt $max) { $max = [int64]$g.gameCreation } }
            return $max
        }
        catch {
            if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 400) { return [int64]-1 }
            Start-Sleep -Milliseconds (1500 * $try)
        }
    }
    return [int64]-2
}

# ------------------------------------------------------------ UI
function New-Ctl($type, $props, $parent) {
    $c = New-Object "Windows.Forms.$type"
    foreach ($k in $props.Keys) { $c.$k = $props[$k] }
    $parent.Controls.Add($c)
    return $c
}
function Pt($x, $y) { New-Object Drawing.Point($x, $y) }
function Sz($w, $h) { New-Object Drawing.Size($w, $h) }

$form = New-Object Windows.Forms.Form
$form.Text = 'LoL Friend Cleaner'
$form.ClientSize = Sz 620 612
$form.MinimumSize = Sz 560 480
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Segoe UI', 9)

$lblStatus = New-Ctl Label @{ Location = (Pt 10 10); Size = (Sz 600 22); Anchor = 'Top,Left,Right'; Text = 'Abra o cliente do LoL e clique em Escanear.'; Font = (New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)) } $form

New-Ctl Label @{ Location = (Pt 10 43); Size = (Sz 175 20); Text = 'Sem jogar LoL há mais de' } $form | Out-Null
$numDays = New-Ctl NumericUpDown ([ordered]@{ Location = (Pt 185 40); Size = (Sz 65 22); Minimum = 7; Maximum = 3650; Value = 180 }) $form
New-Ctl Label @{ Location = (Pt 254 43); Size = (Sz 40 20); Text = 'dias' } $form | Out-Null
$chkNoHist = New-Ctl CheckBox @{ Location = (Pt 300 41); Size = (Sz 200 22); Text = 'Incluir quem nunca jogou LoL' } $form
$btnScan = New-Ctl Button @{ Location = (Pt 510 38); Size = (Sz 100 27); Anchor = 'Top,Right'; Text = 'Escanear' } $form

$progress = New-Ctl ProgressBar @{ Location = (Pt 10 72); Size = (Sz 600 14); Anchor = 'Top,Left,Right' } $form

$lv = New-Ctl ListView @{ Location = (Pt 10 94); Size = (Sz 600 420); Anchor = 'Top,Bottom,Left,Right'; View = 'Details'; CheckBoxes = $true; FullRowSelect = $true; GridLines = $true } $form
[void]$lv.Columns.Add('Amigo', 230)
[void]$lv.Columns.Add('Última partida de LoL', 140)
[void]$lv.Columns.Add('Dias', 60)
[void]$lv.Columns.Add('Status agora', 140)

$btnMark = New-Ctl Button @{ Location = (Pt 10 522); Size = (Sz 130 28); Anchor = 'Bottom,Left'; Text = 'Marcar inativos' } $form
$btnAll = New-Ctl Button @{ Location = (Pt 146 522); Size = (Sz 110 28); Anchor = 'Bottom,Left'; Text = 'Marcar todos' } $form
$btnNone = New-Ctl Button @{ Location = (Pt 262 522); Size = (Sz 120 28); Anchor = 'Bottom,Left'; Text = 'Desmarcar todos' } $form
$btnRemove = New-Ctl Button @{ Location = (Pt 430 522); Size = (Sz 180 28); Anchor = 'Bottom,Right'; Text = 'Remover selecionados (0)'; Enabled = $false; ForeColor = [Drawing.Color]::DarkRed } $form
$lblInfo = New-Ctl Label @{ Location = (Pt 10 556); Size = (Sz 600 52); Anchor = 'Bottom,Left,Right'; ForeColor = [Drawing.Color]::DimGray;
    Text = 'Quem está online nunca é marcado como inativo. Para apagar todo mundo, use Marcar todos (não precisa esperar a verificação). Nada é removido sem confirmação. Os removidos ficam anotados em removidos.txt para você poder readicionar.' } $form

$StatusNames = @{ offline = 'Offline'; mobile = 'Celular'; away = 'Ausente'; chat = 'Online'; dnd = 'Em jogo/ocupado' }

function Update-RemoveButton {
    $n = $lv.CheckedItems.Count
    $btnRemove.Text = "Remover selecionados ($n)"
    $btnRemove.Enabled = ($n -gt 0)
}

function Set-Marks {
    $lim = [int]$numDays.Value
    foreach ($it in $lv.Items) {
        $d = $it.Tag
        $inactive = $false
        if ($d.online) { $inactive = $false }
        elseif ($d.last -ge 0) { $inactive = $d.days -ge $lim }
        elseif ($d.last -eq -1) { $inactive = $chkNoHist.Checked }
        $it.Checked = $inactive
    }
    $S.userMarked = $false
    Update-RemoveButton
}

# Preenche as colunas de um amigo depois que a consulta termina
function Set-ItemResult($it) {
    $d = $it.Tag
    if ($d.last -ge 0) {
        $dt = [DateTimeOffset]::FromUnixTimeMilliseconds($d.last).LocalDateTime
        $d.days = [int][Math]::Floor(((Get-Date) - $dt).TotalDays)
        $d.dateText = $dt.ToString('dd/MM/yyyy')
    }
    elseif ($d.last -eq -1) { $d.days = 99999; $d.dateText = 'Nunca jogou LoL (ou outro servidor)' }
    else { $d.days = -1; $d.dateText = 'Erro ao consultar'; $it.ForeColor = [Drawing.Color]::Gray }
    $it.SubItems[1].Text = $d.dateText
    $it.SubItems[2].Text = $(if ($d.days -ge 0 -and $d.days -lt 99999) { [string]$d.days } else { '-' })
}

# ------------------------------------------------------------ Escanear
function Start-Scan {
    $S.auth = Get-LcuAuth
    if (-not $S.auth) { $lblStatus.Text = 'Cliente do LoL não encontrado. Abra o cliente e tente de novo.'; return }

    try { $raw = Get-LcuJson '/lol-chat/v1/friends' }
    catch { $lblStatus.Text = "Erro ao ler amigos: $($_.Exception.Message)"; return }
    $friends = @(foreach ($f in $raw) { $f })

    $S.scanning = $true; $S.userMarked = $false; $btnScan.Enabled = $false
    $S.total = $friends.Count; $S.done = 0
    $progress.Maximum = [Math]::Max(1, $S.total); $progress.Value = 0
    $lblStatus.Text = "Verificando $($S.total) amigos..."

    # A lista aparece na hora; a data da última partida chega aos poucos
    $S.pool = [RunspaceFactory]::CreateRunspacePool(1, 4)
    $S.pool.Open()
    $S.jobs = @()
    $lv.BeginUpdate(); $lv.Items.Clear()
    foreach ($f in $friends) {
        $nome = if ($f.gameName) { "$($f.gameName)#$($f.gameTag)" } else { [string]$f.name }
        $online = $f.availability -and $f.availability -ne 'offline'
        $st = if ($StatusNames.ContainsKey([string]$f.availability)) { $StatusNames[[string]$f.availability] } else { [string]$f.availability }
        $it = New-Object Windows.Forms.ListViewItem($nome)
        [void]$it.SubItems.Add('verificando...')
        [void]$it.SubItems.Add('')
        [void]$it.SubItems.Add($st)
        $it.Tag = @{ id = [string]$f.id; name = $nome; online = $online; status = $st; last = [int64]-3; days = -1; dateText = 'verificando...' }
        [void]$lv.Items.Add($it)
        $ps = [PowerShell]::Create()
        $ps.RunspacePool = $S.pool
        [void]$ps.AddScript($LastGameScript).AddArgument($S.auth.Base).AddArgument($S.auth.Auth).AddArgument([string]$f.puuid).AddArgument([string]$f.summonerId)
        $S.jobs += @{ ps = $ps; h = $ps.BeginInvoke(); item = $it }
    }
    $lv.EndUpdate()
    Update-RemoveButton
    $scanTimer.Start()
}

function Complete-Scan {
    $scanTimer.Stop()
    $S.pool.Close(); $S.pool.Dispose(); $S.pool = $null
    $S.jobs = @()
    # Reordena: mais tempo sem jogar primeiro
    $items = @($lv.Items | ForEach-Object { $_ }) | Sort-Object { $_.Tag.days } -Descending
    $checked = @{}; foreach ($it in $lv.CheckedItems) { $checked[$it.Tag.id] = $true }
    $lv.BeginUpdate(); $lv.Items.Clear(); foreach ($it in $items) { [void]$lv.Items.Add($it) }; $lv.EndUpdate()
    $S.scanning = $false; $btnScan.Enabled = $true
    if ($S.userMarked) { foreach ($it in $lv.Items) { $it.Checked = [bool]$checked[$it.Tag.id] }; Update-RemoveButton }
    else { Set-Marks }
    $erros = @($items | Where-Object { $_.Tag.last -eq -2 }).Count
    $lblStatus.Text = "$($S.total) amigos verificados. $($lv.CheckedItems.Count) marcados." + $(if ($erros) { " ($erros com erro)" } else { '' })
}

$scanTimer = New-Object Windows.Forms.Timer
$scanTimer.Interval = 250
$scanTimer.Add_Tick({
    foreach ($j in $S.jobs) {
        if ($j.ps -and $j.h.IsCompleted) {
            try { $r = $j.ps.EndInvoke($j.h); $j.item.Tag.last = [int64]@($r)[0] } catch { $j.item.Tag.last = -2 }
            $j.ps.Dispose(); $j.ps = $null
            Set-ItemResult $j.item
            $S.done++
        }
    }
    $progress.Value = [Math]::Min($progress.Maximum, $S.done)
    $lblStatus.Text = "Verificando amigos... $($S.done)/$($S.total)"
    if ($S.done -ge $S.total) { Complete-Scan }
})
# ------------------------------------------------------------ Remover
function Wait-Ui($seconds, $msg) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) {
        $lblStatus.Text = "$msg ($([int]($end - (Get-Date)).TotalSeconds)s)"
        [Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 200
    }
}

function Get-FriendIds {
    $ids = @{}
    foreach ($f in (Get-LcuJson '/lol-chat/v1/friends')) { if ($f) { $ids[[string]$f.id] = $true } }
    return $ids
}

function Remove-Checked {
    $items = @($lv.CheckedItems | ForEach-Object { $_ })
    if (-not $items.Count) { return }
    $preview = ($items | Select-Object -First 15 | ForEach-Object { '  - ' + $_.Tag.name }) -join "`n"
    if ($items.Count -gt 15) { $preview += "`n  ... e mais $($items.Count - 15)" }
    $ok = [Windows.Forms.MessageBox]::Show(
        "Remover $($items.Count) amigo(s)?`n`n$preview`n`nIsso não pode ser desfeito (só mandando pedido de amizade de novo).",
        'Confirmar remoção', 'YesNo', 'Warning')
    if ($ok -ne 'Yes') { return }

    $S.auth = Get-LcuAuth
    if (-not $S.auth) { $lblStatus.Text = 'Cliente do LoL não encontrado.'; return }
    foreach ($c in @($btnRemove, $btnScan, $btnAll, $btnMark, $btnNone)) { $c.Enabled = $false }

    # O servidor da Riot aceita a remoção mas ignora quando são muitas seguidas.
    # Por isso remove em lotes e confere na lista de amigos quem saiu de verdade.
    $pending = [Collections.ArrayList]@($items)
    $total = $items.Count; $removed = 0; $round = 0; $stuck = 0
    while ($pending.Count -and $stuck -lt 5) {
        $round++
        $batch = @($pending | Select-Object -First 20)
        foreach ($it in $batch) {
            try { Invoke-Lcu 'DELETE' ('/lol-chat/v1/friends/' + [Uri]::EscapeDataString($it.Tag.id)) | Out-Null } catch { }
            $lblStatus.Text = "Removendo... $removed/$total confirmados"
            [Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 400
        }
        Wait-Ui 3 'Conferindo...'
        try { $still = Get-FriendIds } catch { Wait-Ui 10 'Erro ao conferir, tentando de novo'; continue }
        $gone = 0
        foreach ($it in $batch) {
            if (-not $still.ContainsKey($it.Tag.id)) {
                Add-Content -Path $LogPath -Encoding UTF8 -Value ("{0}`t{1}`t{2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'), $it.Tag.name, $it.Tag.dateText)
                $lv.Items.Remove($it)
                [void]$pending.Remove($it)
                $removed++; $gone++
            }
        }
        if ($gone -eq 0) {
            # Nenhum saiu: o servidor está limitando. Espera cada vez mais.
            $stuck++
            Wait-Ui (30 * $stuck) "Servidor limitou as remoções. $removed/$total removidos. Esperando"
        }
        else { $stuck = 0 }
    }
    foreach ($it in $pending) { $it.ForeColor = [Drawing.Color]::Red }
    foreach ($c in @($btnScan, $btnAll, $btnMark, $btnNone)) { $c.Enabled = $true }
    $lblStatus.Text = "$removed amigo(s) removido(s)." + $(if ($pending.Count) { " $($pending.Count) não saíram (em vermelho): clique em Remover de novo mais tarde." } else { '' })
    Update-RemoveButton
}
# ------------------------------------------------------------ Eventos
$btnScan.Add_Click({ Start-Scan })
$btnMark.Add_Click({ Set-Marks })
$btnAll.Add_Click({ foreach ($it in $lv.Items) { $it.Checked = $true }; $S.userMarked = $true; Update-RemoveButton })
$btnNone.Add_Click({ foreach ($it in $lv.Items) { $it.Checked = $false }; $S.userMarked = $true; Update-RemoveButton })
$btnRemove.Add_Click({ Remove-Checked })
$lv.Add_ItemChecked({ Update-RemoveButton })
$lv.Add_ItemCheck({ if ($S.scanning) { $S.userMarked = $true } })
$numDays.Add_ValueChanged({ if (-not $S.scanning -and $lv.Items.Count) { Set-Marks } })
$chkNoHist.Add_CheckedChanged({ if (-not $S.scanning -and $lv.Items.Count) { Set-Marks } })
$form.Add_Shown({ if ($AutoScan) { Start-Scan } })
$form.Add_FormClosing({ $scanTimer.Stop(); if ($S.pool) { $S.pool.Close() } })

[void]$form.ShowDialog()
