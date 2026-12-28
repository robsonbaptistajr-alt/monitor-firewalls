@echo off
title Instalar Monitor de Firewalls
set "ORIGEM=%~f0"
set "TMPMF=%TEMP%\MonitorFirewall-instalar"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; $d=$env:TMPMF; New-Item -ItemType Directory -Force -Path $d | Out-Null; $p=[regex]::Split([IO.File]::ReadAllText($env:ORIGEM,[Text.Encoding]::UTF8),'(?m)^::ARQUIVO=(.+?)\r?\n'); for($i=1;$i -lt $p.Count;$i+=2){ $enc=New-Object Text.UTF8Encoding($p[$i].EndsWith('.ps1')); [IO.File]::WriteAllText((Join-Path $d $p[$i]),$p[$i+1],$enc) }"
if errorlevel 1 goto erro
powershell -NoProfile -ExecutionPolicy Bypass -File "%TMPMF%\instalar.ps1"
if errorlevel 1 goto erro
echo.
pause
exit /b 0
:erro
echo.
echo A instalacao falhou. Tire um print desta tela.
pause
exit /b 1
::ARQUIVO=instalar.ps1
# Instala o Monitor de Firewalls nesta maquina (nao precisa de administrador)
$ErrorActionPreference = 'Stop'
$Destino = 'C:\MonitorFirewall'
$Script  = Join-Path $Destino 'monitor-firewalls.ps1'
$PsArgs  ="-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Script`""

Write-Host "Copiando arquivos para $Destino ..." -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path $Destino | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'monitor-firewalls.ps1') $Destino -Force
Copy-Item (Join-Path $PSScriptRoot 'Parar Monitor.bat')     $Destino -Force
Get-ChildItem $Destino | Unblock-File

$ws = New-Object -ComObject WScript.Shell

# Inicia sozinho quando o usuario entra no Windows
$ini = $ws.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Startup')) 'Monitor Firewalls.lnk'))
$ini.TargetPath = 'powershell.exe'; $ini.Arguments = $PsArgs; $ini.WindowStyle = 7; $ini.Save()
Write-Host 'Inicializacao automatica configurada.' -ForegroundColor Green

# Atalho do dashboard na area de trabalho
$dash = $ws.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Dashboard Firewalls.lnk'))
$dash.TargetPath = Join-Path $Destino 'dashboard.html'; $dash.Save()
Write-Host 'Atalho "Dashboard Firewalls" criado na area de trabalho.' -ForegroundColor Green

# Inicia agora e abre o dashboard quando a primeira coleta terminar
Start-Process powershell.exe -ArgumentList $PsArgs -WindowStyle Hidden
Write-Host 'Monitor iniciado. Aguardando a primeira coleta...' -ForegroundColor Cyan
$html = Join-Path $Destino 'dashboard.html'
for ($i = 0; $i -lt 30 -and -not (Test-Path $html); $i++) { Start-Sleep -Seconds 1 }
if (Test-Path $html) { Start-Process $html; Write-Host 'Pronto!' -ForegroundColor Green }
else { Write-Host 'O dashboard ainda nao foi gerado. Abra o atalho na area de trabalho em instantes.' -ForegroundColor Yellow }
::ARQUIVO=monitor-firewalls.ps1
#Requires -Version 5.1
<#
  MONITOR DE FIREWALLS - EIGIER
  - Ping em paralelo em todas as unidades a cada $Intervalo segundos
  - Se o ping falhar, testa a porta da interface web (441/443) antes de dar DOWN
  - So marca DOWN apos $FalhasParaDown ciclos seguidos sem resposta (evita falso alarme)
  - Grava historico em CSV (dados\AAAA-MM-DD.csv) e eventos em eventos.csv
  - Gera dashboard.html (abre direto no navegador, atualiza sozinho)
  - Alerta opcional no Telegram quando cai / volta

  Uso manual:  powershell -ExecutionPolicy Bypass -File C:\MonitorFirewall\monitor-firewalls.ps1
#>
param(
    [int]$Intervalo = 10,
    [string]$Pasta  = 'C:\MonitorFirewall'
)

# ============================ CONFIGURAÇÃO ============================
$Unidades = @(
    [pscustomobject]@{ Nome='AE CARVALHO';               IP='172.16.49.1';     Porta=441; Url='https://172.16.49.1:441/' }
    [pscustomobject]@{ Nome='AMA - BURGO PAULISTA';      IP='172.16.47.1';     Porta=441; Url='https://172.16.47.1:441/' }
    [pscustomobject]@{ Nome='CANGAIBA';                  IP='172.16.65.1';     Porta=441; Url='https://172.16.65.1:441/' }
    [pscustomobject]@{ Nome='ENGENHEIRO GOULART';        IP='172.16.53.1';     Porta=441; Url='https://172.16.53.1:441/' }
    [pscustomobject]@{ Nome='JARDIM NORDESTE';           IP='172.16.55.1';     Porta=441; Url='https://172.16.55.1:441/' }
    [pscustomobject]@{ Nome='HUMBERTO CERRUTI';          IP='172.16.43.1';     Porta=441; Url='https://172.16.43.1:441/' }
    [pscustomobject]@{ Nome='PADRE MANOEL DA NÓBREGA';   IP='172.16.59.1';     Porta=441; Url='https://172.16.59.1:441/' }
    [pscustomobject]@{ Nome='MAURICE PATE';              IP='172.16.57.1';     Porta=441; Url='http://172.16.57.1:441/' }
    [pscustomobject]@{ Nome='TRÊS MARIAS';               IP='172.16.45.1';     Porta=441; Url='https://172.16.45.1:441/' }
    [pscustomobject]@{ Nome='VILA SILVA';                IP='172.16.61.1';     Porta=441; Url='https://172.16.61.1:441/' }
    [pscustomobject]@{ Nome='UPA ERMELINO MATARAZZO';    IP='172.16.67.1';     Porta=441; Url='https://172.16.67.1:441/' }
    [pscustomobject]@{ Nome='CCI';                       IP='172.16.41.1';     Porta=441; Url='https://172.16.41.1:441/' }
    [pscustomobject]@{ Nome='HD - PENHA (HOSPITAL DIA)'; IP='172.16.63.1';     Porta=441; Url='https://172.16.63.1:441/' }
    [pscustomobject]@{ Nome='CHÁCARA CRUZEIRO';          IP='172.16.51.1';     Porta=441; Url='https://172.16.51.1:441/' }
    [pscustomobject]@{ Nome='SANTO AMARO';               IP='172.16.39.1';     Porta=441; Url='https://172.16.39.1:441/' }
    [pscustomobject]@{ Nome='REBOUÇAS';                  IP='172.16.30.1';     Porta=443; Url='https://172.16.30.1/index.php' }
    [pscustomobject]@{ Nome='EUA DIRETORIA';             IP='192.168.100.254'; Porta=443; Url='https://192.168.100.254/' }
)

$PingTentativas = 4      # pings por unidade a cada ciclo
$PingTimeoutMs  = 1500   # tempo máximo de resposta de cada ping
$LatenciaAlta   = 150    # ms - acima disso fica INSTÁVEL (amarelo)
$FalhasParaDown = 3      # ciclos seguidos sem resposta para confirmar DOWN (3 x 10s = 30s)
$RetencaoDias   = 30     # dias de CSV mantidos em disco
$PontosLinha    = 90     # coletas exibidas na linha do tempo de cada card (90 x 10s = 15 min)

# Alerta no Telegram (opcional - deixe vazio para desativar)
$TelegramToken  = ''
$TelegramChatId = ''
# =====================================================================

$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Inv = [Globalization.CultureInfo]::InvariantCulture

# Impede duas cópias rodando ao mesmo tempo
try { $mutex = New-Object System.Threading.Mutex($false, 'Global\MonitorFirewallsEigier') }
catch { Write-Host 'O monitor já está em execução (em outra sessão ou como administrador).'; exit }
try { $livre = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $livre = $true }  # cópia anterior foi encerrada à força
if (-not $livre) { Write-Host 'O monitor já está em execução.'; exit }

$DirDados   = Join-Path $Pasta 'dados'
$ArqHtml    = Join-Path $Pasta 'dashboard.html'
$ArqEventos = Join-Path $Pasta 'eventos.csv'
New-Item -ItemType Directory -Force -Path $DirDados | Out-Null

# ---------------------------- Estado ----------------------------
$Estado = @{}
foreach ($u in $Unidades) {
    $Estado[$u.Nome] = [pscustomobject]@{
        Status = 'VERIFICANDO'; Desde = Get-Date; Falhas = 0
        Lat = $null; Perda = $null; Obs = ''; Tcp = $null
        Hist = New-Object System.Collections.Generic.List[object]
    }
}
$Eventos = New-Object System.Collections.Generic.List[object]

# Recarrega as últimas 24h do disco (para não perder o histórico ao reiniciar)
$limite = (Get-Date).AddHours(-24)
foreach ($d in @((Get-Date).AddDays(-1), (Get-Date))) {
    $f = Join-Path $DirDados ($d.ToString('yyyy-MM-dd') + '.csv')
    if (-not (Test-Path $f)) { continue }
    foreach ($r in (Import-Csv $f -Delimiter ';' -Encoding UTF8)) {
        try { $t = [datetime]::ParseExact($r.DataHora, 'yyyy-MM-dd HH:mm:ss', $Inv) } catch { continue }
        if ($t -lt $limite -or -not $Estado.ContainsKey($r.Unidade)) { continue }
        $lat = $null; if ($r.LatenciaMs -ne '') { $lat = [double]$r.LatenciaMs }
        $Estado[$r.Unidade].Hist.Add([pscustomobject]@{ T = $t; S = $r.Status; L = $lat })
    }
}
foreach ($e in $Estado.Values) {
    if ($e.Hist.Count -gt 0) {
        $e.Status = $e.Hist[$e.Hist.Count - 1].S
        $i = $e.Hist.Count - 1
        while ($i -gt 0 -and $e.Hist[$i - 1].S -eq $e.Status) { $i-- }
        $e.Desde = $e.Hist[$i].T
    }
}
if (Test-Path $ArqEventos) {
    foreach ($ev in (Import-Csv $ArqEventos -Delimiter ';' -Encoding UTF8 | Select-Object -Last 100)) { $Eventos.Add($ev) }
}

# ---------------------------- Funções ----------------------------
function Enviar-Alerta([string]$msg) {
    Write-Host $msg -ForegroundColor Yellow
    if ($TelegramToken -and $TelegramChatId) {
        try {
            Invoke-RestMethod -Uri "https://api.telegram.org/bot$TelegramToken/sendMessage" -Method Post `
                -Body @{ chat_id = $TelegramChatId; text = $msg } -TimeoutSec 10 | Out-Null
        } catch { Write-Host "Falha ao enviar Telegram: $_" -ForegroundColor Red }
    }
}

function Testar-Todos {
    # Dispara todos os pings e testes de porta ao mesmo tempo
    $jobs = foreach ($u in $Unidades) {
        $pings = for ($i = 0; $i -lt $PingTentativas; $i++) {
            (New-Object System.Net.NetworkInformation.Ping).SendPingAsync($u.IP, $PingTimeoutMs)
        }
        $tcp = New-Object System.Net.Sockets.TcpClient
        [pscustomobject]@{ U = $u; Pings = @($pings); Tcp = $tcp; TcpTask = $tcp.ConnectAsync($u.IP, $u.Porta) }
    }
    $todas = New-Object System.Collections.Generic.List[System.Threading.Tasks.Task]
    foreach ($j in $jobs) { foreach ($p in $j.Pings) { $todas.Add($p) }; $todas.Add($j.TcpTask) }
    try { [void][System.Threading.Tasks.Task]::WaitAll($todas.ToArray(), $PingTimeoutMs + 2500) } catch { }

    foreach ($j in $jobs) {
        $tempos = @()
        foreach ($p in $j.Pings) {
            if ($p.IsCompleted -and -not $p.IsFaulted -and $p.Result.Status -eq 'Success') { $tempos += [double]$p.Result.RoundtripTime }
        }
        $tcpOk = $j.TcpTask.IsCompleted -and -not $j.TcpTask.IsFaulted -and $j.Tcp.Connected
        try { $j.Tcp.Close() } catch { }
        $lat = $null
        if ($tempos.Count -gt 0) { $lat = [math]::Round(($tempos | Measure-Object -Average).Average, 1) }
        [pscustomobject]@{
            Nome = $j.U.Nome; Porta = $j.U.Porta; Recebidos = $tempos.Count
            Perda = [math]::Round(($PingTentativas - $tempos.Count) * 100 / $PingTentativas)
            Lat = $lat; TcpOk = $tcpOk
        }
    }
}

function Formatar-Duracao([timespan]$ts) {
    if ($ts.TotalDays -ge 1) { return '{0}d {1}h' -f [int][math]::Floor($ts.TotalDays), $ts.Hours }
    if ($ts.TotalHours -ge 1) { return '{0}h {1}min' -f [int][math]::Floor($ts.TotalHours), $ts.Minutes }
    return '{0}min' -f [int][math]::Floor($ts.TotalMinutes)
}

$Rotulo = @{ UP = 'ONLINE'; INSTAVEL = 'INSTÁVEL'; DOWN = 'OFFLINE'; VERIFICANDO = 'VERIFICANDO' }

# ---------------------------- Template HTML ----------------------------
$Template = @'
<!DOCTYPE html>
<html lang="pt-BR"><head>
<meta charset="utf-8"><meta http-equiv="refresh" content="10">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Monitor de Firewalls - Eigier</title>
<style>
:root{--bg:#2b2b2b;--side:#1f1f1f;--w:#383838;--bd:#4f4f4f;--tx:#f2f2f2;--mu:#acacac;--lk:#4796c4;--ok:#59db8f;--bad:#e45959;
--s5:#e45959;--s4:#e97659;--s3:#ffa059;--s2:#ffc859;--s1:#7499ff;--s0:#97aab3}
*{box-sizing:border-box}html,body{margin:0;height:100%}
body{display:flex;font:12px Arial,Tahoma,Verdana,sans-serif;background:var(--bg);color:var(--tx)}
a{color:var(--lk);text-decoration:none}a:hover{text-decoration:underline}
nav{width:200px;flex:none;background:var(--side);display:flex;flex-direction:column;border-right:1px solid #111}
.logo{padding:16px 18px;font-size:16px;font-weight:bold;letter-spacing:1px;border-bottom:1px solid #333}
.logo small{display:block;font-size:10px;color:var(--mu);font-weight:normal;letter-spacing:1px;margin-top:3px}
nav .grp{padding:14px 18px 6px;color:var(--mu);font-size:11px;text-transform:uppercase}
nav a{display:block;padding:9px 18px;color:#d9d9d9;border-left:3px solid transparent}
nav a:hover{background:#2b2b2b;text-decoration:none}nav a.on{background:#2b2b2b;border-left-color:var(--lk);color:#fff}
nav .rod{margin-top:auto;padding:12px 18px;color:#777;font-size:11px;line-height:1.6}
.conteudo{flex:1;min-width:0;overflow:auto}
.topo{display:flex;align-items:center;gap:12px;padding:14px 20px 10px}
h1{font-size:20px;font-weight:normal;margin:0 auto 0 0}
.atual{color:var(--mu)}
.btn{background:#4f4f4f;border:1px solid #5f5f5f;color:var(--tx);padding:5px 10px;border-radius:2px;cursor:pointer;font:inherit}.btn:hover{background:#5f5f5f}
.msg{margin:0 20px 10px;padding:8px 12px;border:1px solid var(--bad);background:#4b2a2a;color:#ffbdbd;display:none}
.grid{display:grid;grid-template-columns:repeat(12,1fr);gap:8px;padding:0 20px 20px}
.w{background:var(--w);border:1px solid var(--bd);border-radius:2px;min-width:0}
.w h3{margin:0;padding:8px 10px;font-size:12px;border-bottom:1px solid var(--bd);display:flex;justify-content:space-between;gap:8px}
.w h3 span{font-weight:normal;color:var(--mu)}
.wb{padding:10px;overflow:auto}.wb.t{padding:0}
.c4{grid-column:span 4}.c5{grid-column:span 5}.c7{grid-column:span 7}.c8{grid-column:span 8}.c12{grid-column:span 12}
@media(max-width:1100px){.grid>.w{grid-column:span 12}}
.cont{display:flex;gap:6px}
.cont div{flex:1;text-align:center;padding:10px 4px;border-radius:2px;background:#4a4a4a;color:#bbb;white-space:nowrap}
.cont b{display:block;font-size:26px;font-weight:normal;margin-bottom:2px}
.cont div.at{color:#1f1f1f}
table{width:100%;border-collapse:collapse}
th{text-align:left;color:var(--mu);font-weight:normal;padding:6px 8px;border-bottom:2px solid var(--bd);white-space:nowrap}
td{padding:5px 8px;border-bottom:1px solid var(--bd);vertical-align:middle}
tr:hover td{background:#424242}
td.sev{color:#1f1f1f;white-space:nowrap}
.PROB{color:var(--bad);font-weight:bold}.RES{color:var(--ok);font-weight:bold}
.badge{display:inline-block;padding:1px 5px;border-radius:2px;font-size:10px;font-weight:bold;color:#fff;margin-right:3px}
.b-ok{background:#429e47}.b-bad{background:#d64e4e}.b-unk{background:#747474}
.cnt{display:inline-block;min-width:20px;text-align:center;padding:1px 6px;border-radius:2px;color:#1f1f1f;font-weight:bold}
.mu{color:var(--mu)}.nw{white-space:nowrap}
.barras{display:flex;gap:1px;height:14px;width:180px}.barras i{flex:1}
.spark{width:140px;height:24px;display:block}.spark path{fill:none;stroke:var(--lk);stroke-width:1.5}
.hex{display:flex;flex-wrap:wrap;gap:6px;justify-content:center}
.hex a{width:108px;height:94px;clip-path:polygon(25% 0,75% 0,100% 50%,75% 100%,25% 100%,0 50%);display:flex;flex-direction:column;align-items:center;justify-content:center;text-align:center;color:#1f1f1f;padding:0 20px;font-size:10px;line-height:1.2}
.hex a:hover{text-decoration:none;filter:brightness(1.12)}.hex a b{font-size:13px;margin-top:3px}
.vazio{color:var(--mu);text-align:center;padding:16px}
body.kiosk nav{display:none}
</style></head><body>
<nav>
 <div class="logo">MONITOR<small>FIREWALLS · EIGIER</small></div>
 <div class="grp">Monitoramento</div>
 <a href="#" class="on">Painel</a><a href="#problemas">Problemas</a><a href="#hosts">Hosts</a><a href="#eventos">Eventos</a>
 <div class="rod" id="rod"></div>
</nav>
<div class="conteudo">
 <div class="topo"><h1>Visão global</h1><span class="atual" id="atual"></span><button class="btn" id="kbtn" onclick="kiosk()">Tela cheia</button></div>
 <div class="msg" id="stale">O coletor parou de atualizar. Os dados abaixo podem estar desatualizados. Verifique se o monitor está rodando na máquina.</div>
 <div class="grid">
  <div class="w c4"><h3>Disponibilidade dos hosts</h3><div class="wb"><div class="cont" id="disp"></div></div></div>
  <div class="w c8"><h3>Problemas por severidade</h3><div class="wb"><div class="cont" id="sevs"></div></div></div>
  <div class="w c7" id="problemas"><h3>Problemas atuais <span id="nprob"></span></h3><div class="wb t"><table id="tprob"></table></div></div>
  <div class="w c5"><h3>Mapa de hosts <span>pior severidade</span></h3><div class="wb"><div class="hex" id="hex"></div></div></div>
  <div class="w c12" id="hosts"><h3>Hosts <span id="hinfo"></span></h3><div class="wb t"><table id="thost"></table></div></div>
  <div class="w c12" id="eventos"><h3>Histórico de eventos <span>últimos 30</span></h3><div class="wb t"><table id="tev"></table></div></div>
 </div>
</div>
<script>
const D = __DADOS__;
const SEV=[{n:'Não classificada',c:'var(--s0)'},{n:'Informação',c:'var(--s1)'},{n:'Atenção',c:'var(--s2)'},{n:'Média',c:'var(--s3)'},{n:'Alta',c:'var(--s4)'},{n:'Desastre',c:'var(--s5)'}];
const ST={UP:'Disponível',INSTAVEL:'Instável',DOWN:'Indisponível',VERIFICANDO:'Desconhecido'};
const COR={UP:'var(--ok)',INSTAVEL:'var(--s2)',DOWN:'var(--s5)',VERIFICANDO:'var(--s0)'};
const SEVST={DOWN:4,INSTAVEL:2,VERIFICANDO:0};
const esc=s=>String(s??'').replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
const $=id=>document.getElementById(id);
function dur(ms){let s=Math.max(0,Math.floor(ms/1000));const d=Math.floor(s/86400),h=Math.floor(s%86400/3600),m=Math.floor(s%3600/60);s%=60;
 return d?`${d}d ${h}h ${m}m`:h?`${h}h ${m}m`:m?`${m}m ${s}s`:`${s}s`;}
function hora(dt){return new Date().toDateString()===dt.toDateString()?dt.toLocaleTimeString('pt-BR'):dt.toLocaleString('pt-BR');}
function dataBR(s){const m=/(\d+)\/(\d+)\/(\d+) (\d+):(\d+):(\d+)/.exec(s||'');return m?new Date(+m[3],m[2]-1,+m[1],+m[4],+m[5],+m[6]):null;}
function host(u){return `<a href="${esc(u.url)}" target="_blank">${esc(u.nome)}</a>`;}
function sevTd(s){return `<td class="sev" style="background:${SEV[s].c}">${SEV[s].n}</td>`;}
function badge(t,ok){return `<span class="badge ${ok==null?'b-unk':ok?'b-ok':'b-bad'}">${t}</span>`;}
function spark(p){const v=p.map(x=>x.l).filter(x=>x!=null);if(!v.length)return '<span class="mu">sem dados</span>';
 const max=Math.max(...v,20),w=140,h=24,st=w/Math.max(p.length-1,1);let d='',pen=false;
 p.forEach((x,i)=>{if(x.l==null){pen=false;return;}d+=(pen?'L':'M')+(i*st).toFixed(1)+','+(h-2-(x.l/max)*(h-4)).toFixed(1);pen=true;});
 return `<svg class="spark" viewBox="0 0 ${w} ${h}" preserveAspectRatio="none"><title>máx ${Math.max(...v)} ms</title><path d="${d}"/></svg>`;}
function barras(p){return '<div class="barras">'+p.map(x=>`<i style="background:${COR[x.s]||'var(--s0)'}" title="${x.t} - ${ST[x.s]||x.s}${x.l!=null?' - '+x.l+' ms':''}"></i>`).join('')+'</div>';}

// ---- Problemas (derivados do estado atual) ----
const gerado=new Date(D.gerado), P=[];
D.unidades.forEach(u=>{
 const ini=new Date(u.desde), falhando=u.lat==null&&u.tcp===false&&u.status!=='DOWN'&&u.status!=='VERIFICANDO';
 if(u.status==='DOWN')P.push({s:4,u,ini,t:`Firewall indisponível: sem resposta ICMP e porta ${u.porta} fechada`});
 else if(u.status==='VERIFICANDO')P.push({s:0,u,ini,t:'Aguardando primeira coleta'});
 else if(falhando)P.push({s:3,u,ini:gerado,t:u.obs||'Falha de comunicação'});
 else if(u.status==='INSTAVEL')P.push({s:2,u,ini,t:u.perda>0?`Perda de pacotes ICMP alta (${u.perda}%)`:`Tempo de resposta ICMP alto (${u.lat} ms)`});
 if(u.lat==null&&u.tcp===true)P.push({s:1,u,ini:gerado,t:`ICMP sem resposta, porta ${u.porta} respondendo`});
});
P.sort((a,b)=>b.s-a.s||a.ini-b.ini);
const pior={};P.forEach(p=>{if(pior[p.u.nome]==null||p.s>pior[p.u.nome])pior[p.u.nome]=p.s;});
const qtd={};P.forEach(p=>qtd[p.u.nome]=(qtd[p.u.nome]||0)+1);

// ---- Cabeçalho ----
$('atual').textContent='Última coleta: '+gerado.toLocaleString('pt-BR');
$('rod').innerHTML=`${D.unidades.length} hosts monitorados<br>Coleta a cada ${D.intervalo} s`;
if(Date.now()-gerado>D.intervalo*3000)$('stale').style.display='block';
const nGrave=P.filter(p=>p.s>=3).length;document.title=(nGrave?`(${nGrave}) `:'')+'Monitor de Firewalls - Eigier';

// ---- Disponibilidade ----
const n=s=>D.unidades.filter(u=>s.includes(u.status)).length;
const tile=(v,l,c)=>`<div class="${v&&c?'at':''}" style="${v&&c?'background:'+c:''}"><b>${v}</b>${l}</div>`;
$('disp').innerHTML=tile(n(['UP','INSTAVEL']),'Disponível','var(--ok)')+tile(n(['DOWN']),'Indisponível','var(--s5)')+tile(n(['VERIFICANDO']),'Desconhecido','var(--s0)')+tile(D.unidades.length,'Total');
$('sevs').innerHTML=[5,4,3,2,1,0].map(s=>tile(P.filter(p=>p.s===s).length,SEV[s].n,SEV[s].c)).join('');

// ---- Problemas atuais ----
$('nprob').textContent=P.length+' problema(s)';
$('tprob').innerHTML='<tr><th>Hora</th><th>Severidade</th><th>Status</th><th>Host</th><th>Problema</th><th>Duração</th></tr>'+
 (P.length?P.map(p=>`<tr><td class="nw">${hora(p.ini)}</td>${sevTd(p.s)}<td class="PROB">PROBLEMA</td><td class="nw">${host(p.u)}</td><td>${esc(p.t)}</td><td class="nw">${dur(Date.now()-p.ini)}</td></tr>`).join('')
 :'<tr><td colspan="6" class="vazio">Nenhum problema. Todos os firewalls estão respondendo.</td></tr>');

// ---- Mapa (honeycomb) ----
$('hex').innerHTML=[...D.unidades].sort((a,b)=>(pior[b.nome]??-1)-(pior[a.nome]??-1)||a.nome.localeCompare(b.nome)).map(u=>{
 const s=pior[u.nome],c=s==null?'var(--ok)':SEV[s].c;
 return `<a href="${esc(u.url)}" target="_blank" style="background:${c}" title="${esc(u.nome)} - ${ST[u.status]}${u.obs?' - '+esc(u.obs):''}">${esc(u.nome)}<b>${u.lat!=null?u.lat+' ms':ST[u.status]}</b></a>`;}).join('');

// ---- Hosts ----
$('hinfo').textContent=`${D.unidades.length} hosts`;
$('thost').innerHTML='<tr><th>Nome</th><th>Interface</th><th>Disponibilidade</th><th>Status</th><th>Latência</th><th>Perda</th><th>Uptime 24h</th><th>Problemas</th><th>Linha do tempo</th><th>Latência (gráfico)</th></tr>'+
 [...D.unidades].sort((a,b)=>a.nome.localeCompare(b.nome)).map(u=>{
  const icmp=u.status==='VERIFICANDO'?null:u.lat!=null;
  const pb=qtd[u.nome]?`<span class="cnt" style="background:${SEV[pior[u.nome]].c}">${qtd[u.nome]}</span>`:'';
  return `<tr><td class="nw">${host(u)}</td><td class="nw mu">${esc(u.ip)}:${u.porta}</td><td class="nw">${badge('ICMP',icmp)}${badge('WEB',u.tcp)}</td>`+
   `<td class="nw" style="color:${COR[u.status]}">${ST[u.status]}</td><td class="nw">${u.lat!=null?u.lat+' ms':'-'}</td><td>${u.perda!=null?u.perda+'%':'-'}</td>`+
   `<td>${u.uptime!=null?u.uptime+'%':'-'}</td><td>${pb}</td><td>${barras(u.linha)}</td><td>${spark(u.linha)}</td></tr>`;}).join('');

// ---- Eventos ----
const nomeProb={DOWN:'Firewall indisponível',INSTAVEL:'Instabilidade (perda de pacotes / latência)'};
const byNome={};D.unidades.forEach(u=>byNome[u.nome]=u);
$('tev').innerHTML='<tr><th>Hora</th><th>Severidade</th><th>Status</th><th>Host</th><th>Problema</th><th>Detalhe</th></tr>'+
 (D.eventos.length?D.eventos.map(e=>{
  const res=e.Para==='UP',st=res?e.De:e.Para,s=SEVST[st]??0,dt=dataBR(e.DataHora),u=byNome[e.Unidade];
  return `<tr><td class="nw">${dt?hora(dt):esc(e.DataHora)}</td>${sevTd(s)}<td class="${res?'RES':'PROB'}">${res?'RESOLVIDO':'PROBLEMA'}</td>`+
   `<td class="nw">${u?host(u):esc(e.Unidade)}</td><td>${esc(nomeProb[st]||st)}</td><td class="mu">${esc(e.Detalhe)}</td></tr>`;}).join('')
 :'<tr><td colspan="6" class="vazio">Nenhum evento registrado ainda.</td></tr>');

// ---- Tela cheia (esconde o menu; lembra entre atualizações) ----
function kiosk(){const on=document.body.classList.toggle('kiosk');try{localStorage.fwKiosk=on?'1':'0'}catch(e){}$('kbtn').textContent=on?'Sair da tela cheia':'Tela cheia';}
try{if(localStorage.fwKiosk==='1'){document.body.classList.add('kiosk');$('kbtn').textContent='Sair da tela cheia';}}catch(e){}
</script></body></html>
'@

# ---------------------------- Loop principal ----------------------------
Write-Host "Monitor iniciado. Dashboard: $ArqHtml" -ForegroundColor Cyan
while ($true) {
    $inicio = Get-Date
    $agora  = $inicio
    $arqDia = Join-Path $DirDados ($agora.ToString('yyyy-MM-dd') + '.csv')
    $linhasCsv = New-Object System.Collections.Generic.List[string]

    foreach ($r in (Testar-Todos)) {
        $e = $Estado[$r.Nome]
        if ($r.Recebidos -gt 0) {
            $e.Falhas = 0; $e.Obs = ''
            if ($r.Perda -gt 0 -or $r.Lat -gt $LatenciaAlta) {
                $novo = 'INSTAVEL'
                $e.Obs = 'Perda de {0}% / latência {1} ms' -f $r.Perda, $r.Lat
            } else { $novo = 'UP' }
        } elseif ($r.TcpOk) {
            $e.Falhas = 0; $novo = 'UP'
            $e.Obs = 'Ping sem resposta, mas porta {0} respondendo' -f $r.Porta
        } else {
            $e.Falhas++
            $e.Obs = 'Sem ping e porta {0} fechada ({1} falha(s) seguida(s))' -f $r.Porta, $e.Falhas
            if ($e.Falhas -ge $FalhasParaDown) { $novo = 'DOWN' } else { $novo = $e.Status }
        }
        $e.Lat = $r.Lat; $e.Perda = $r.Perda; $e.Tcp = $r.TcpOk

        if ($novo -ne $e.Status) {
            $tempoAnterior = Formatar-Duracao ($agora - $e.Desde)
            if ($e.Status -ne 'VERIFICANDO') {
                $ev = [pscustomobject]@{
                    DataHora = $agora.ToString('dd/MM/yyyy HH:mm:ss'); Unidade = $r.Nome
                    De = $e.Status; Para = $novo; Detalhe = "Ficou $($Rotulo[$e.Status]) por $tempoAnterior. $($e.Obs)".Trim()
                }
                $Eventos.Add($ev)
                $ev | Export-Csv $ArqEventos -Delimiter ';' -Encoding UTF8 -NoTypeInformation -Append
            }
            if ($novo -eq 'DOWN') {
                Enviar-Alerta ("[OFFLINE] FIREWALL: {0} ({1}) - sem resposta desde {2}" -f $r.Nome, ($Unidades | Where-Object Nome -eq $r.Nome).IP, $agora.ToString('HH:mm'))
            } elseif ($e.Status -eq 'DOWN') {
                Enviar-Alerta ("[ONLINE] FIREWALL VOLTOU: {0} - ficou offline por {1}" -f $r.Nome, $tempoAnterior)
            }
            $e.Status = $novo; $e.Desde = $agora
        }

        $e.Hist.Add([pscustomobject]@{ T = $agora; S = $e.Status; L = $r.Lat })
        while ($e.Hist.Count -gt 0 -and $e.Hist[0].T -lt $agora.AddHours(-24)) { $e.Hist.RemoveAt(0) }

        $latTxt = ''; if ($r.Lat -ne $null) { $latTxt = $r.Lat.ToString($Inv) }
        $linhasCsv.Add(('{0};{1};{2};{3};{4};{5}' -f $agora.ToString('yyyy-MM-dd HH:mm:ss'), $r.Nome, $e.Status, $latTxt, $r.Perda, $r.TcpOk))
    }

    # Grava histórico do dia
    if (-not (Test-Path $arqDia)) { Add-Content $arqDia 'DataHora;Unidade;Status;LatenciaMs;PerdaPct;PortaOk' -Encoding UTF8 }
    Add-Content $arqDia $linhasCsv -Encoding UTF8

    # Limpa arquivos antigos
    Get-ChildItem $DirDados -Filter '*.csv' | Where-Object { $_.LastWriteTime -lt $agora.AddDays(-$RetencaoDias) } | Remove-Item -Force -ErrorAction SilentlyContinue
    while ($Eventos.Count -gt 100) { $Eventos.RemoveAt(0) }

    # Monta o dashboard
    $cards = foreach ($u in $Unidades) {
        $e = $Estado[$u.Nome]
        $tot = $e.Hist.Count
        $ok  = 0; foreach ($h in $e.Hist) { if ($h.S -ne 'DOWN') { $ok++ } }
        $upt = $null; if ($tot -gt 0) { $upt = [math]::Round($ok * 100 / $tot, 2) }
        [ordered]@{
            nome = $u.Nome; ip = $u.IP; porta = $u.Porta; url = $u.Url
            status = $e.Status; desde = $e.Desde.ToString('yyyy-MM-ddTHH:mm:ss')
            lat = $e.Lat; perda = $e.Perda; obs = $e.Obs; uptime = $upt; tcp = $e.Tcp
            linha = @($e.Hist.GetRange([math]::Max(0, $e.Hist.Count - $PontosLinha), [math]::Min($PontosLinha, $e.Hist.Count)) | ForEach-Object { [ordered]@{ t = $_.T.ToString('HH:mm:ss'); s = $_.S; l = $_.L } })
        }
    }
    $evRecentes = @($Eventos | Select-Object -Last 30)
    [array]::Reverse($evRecentes)
    $dados = [ordered]@{
        gerado = $agora.ToString('yyyy-MM-ddTHH:mm:ss'); intervalo = $Intervalo
        unidades = @($cards); eventos = $evRecentes
    }
    $json = ConvertTo-Json -InputObject $dados -Depth 6 -Compress
    $html = $Template.Replace('__DADOS__', $json.Replace('</', '<\/'))
    $tmp  = "$ArqHtml.tmp"
    [IO.File]::WriteAllText($tmp, $html, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item $tmp $ArqHtml -Force

    $cont = $Estado.Values | Group-Object Status | ForEach-Object { "$($_.Name)=$($_.Count)" }
    Write-Host ('[{0}] {1}' -f $agora.ToString('HH:mm:ss'), ($cont -join '  '))

    $resto = $Intervalo - ((Get-Date) - $inicio).TotalSeconds
    if ($resto -gt 0) { Start-Sleep -Seconds ([int]$resto) }
}
::ARQUIVO=Parar Monitor.bat
@echo off
title Parar Monitor de Firewalls
powershell -NoProfile -Command "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -like '*monitor-firewalls.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force; Write-Host 'Monitor parado.' }"
echo.
pause
