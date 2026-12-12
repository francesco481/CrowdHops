import {gaps, group, percentile, prepare, stream, summarize} from './metrics.mjs';

const $ = id => document.getElementById(id);
const fmt = new Intl.NumberFormat('ro-RO',{maximumFractionDigits:2});
const n = x => x == null ? '—' : fmt.format(x);
const ms = x => x == null ? '—' : n(x/1000) + ' ms';
const unique = values => [...new Set(values.filter(x => x != null))].sort();
const joined = values => unique(values).join(', ') || '—';
const sources = {synthetic:'Sintetic', simulation:'Simulare', physical:'Probă fizică'};
let data = {events:[],sessions:{},imports:{}};
let sessionEvents = [];
let inspected = [];
let replay = [];
let playing = false;
let lastFrame = 0;
let liveTimer;

function options(select, choices, fallback='') {
  const prior = select.value;
  select.replaceChildren(...choices.map(([value,label]) => new Option(label,value)));
  select.value = choices.some(([value]) => value === prior) ? prior : fallback;
}

function table(id, rows) {
  $(id).replaceChildren(...rows.map(values => {
    const row = document.createElement('tr');
    for (const value of values) row.insertCell().textContent = value ?? '—';
    return row;
  }));
}

function cards(items) {
  $('overview').replaceChildren(...items.map(([label,value]) => {
    const card = document.createElement('div');
    card.className = 'card';
    const title = document.createElement('span');
    const number = document.createElement('strong');
    title.textContent = label;
    number.textContent = value;
    card.append(title, number);
    return card;
  }));
}

function canvas(id) {
  const context = $(id).getContext('2d');
  context.fillStyle = '#fff';
  context.fillRect(0,0,640,250);
  context.font = '17px system-ui';
  context.textAlign = 'left';
  return context;
}

function bars(id, values, maximum = null) {
  const cx = canvas(id);
  if (!values.length) {
    cx.fillStyle = '#52666b';
    cx.fillText('Date indisponibile', 32, 52);
    return;
  }
  const ceiling = Math.max(1, maximum ?? Math.max(...values.map(x=>x[1])));
  const step = 580 / values.length;
  values.forEach(([label,value], index) => {
    const x = 30 + index*step;
    const h = value/ceiling*145;
    cx.fillStyle = '#00776a';
    cx.fillRect(x+4, 195-h, step-8, h);
    cx.fillStyle = '#172b30';
    cx.textAlign = 'center';
    cx.fillText(n(value), x+step/2, 185-h, step);
    cx.fillText(label, x+step/2, 222, step);
  });
}

function overview() {
  const m = summarize(inspected, sessionEvents);
  const values = m.pairs.map(sample => sample.us);
  const uncertainty = m.pairs.reduce((max,sample) => Math.max(max, sample.error), 0);
  const overheadBase = m.bytes.data + m.bytes.control;
  cards([
    ['Mesaje create în sesiune',n(m.created)],
    ['Afișate cel puțin o dată în selecție', `${n(m.confirmed)} / ${n(m.created)}`],
    ['Fără afișare observată în selecție', `${n(m.missing)} / ${n(m.created)}`],
    ['Observații de duplicat / afișări repetate', `${n(m.duplicates)} / ${n(m.repeated)}`],
    ['Latență p50 / p90 / p95 / p99', [.5,.9,.95,.99].map(p=>ms(percentile(values,p))).join(' / ')],
    ['Perechi cu latență / fără estimare', `${n(values.length)} / ${n(m.unknown)}`],
    ['Incertitudine maximă per probă',values.length ? ms(uncertainty) : '—'],
    ['TX / RX măsurat',`${n(m.totalTX)} / ${n(m.rx)} B`],
    ['TX date / control / telemetrie / neclasificat',`${n(m.bytes.data)} / ${n(m.bytes.control)} / ${n(m.bytes.telemetry)} / ${n(m.bytes.unknown)} B`],
    ['Overhead control / TX mesh clasificat',overheadBase ? n(100*m.bytes.control/overheadBase)+'%' : '—'],
    ['Debit mediu TX pe intervalul observat',m.duration ? n(m.totalTX*1e6/m.duration)+' B/s' : '—'],
  ]);
  $('quality').textContent = `Importuri — ${n(data.imports.duplicate)} dubluri, ${n(data.imports.conflict)} conflicte, ${n(data.imports.invalid)} linii invalide. TX fără măsurătoare — ${n(m.unmetered)}. Afișările lipsă descriu acoperirea capturii. Latența folosește rangul cel mai apropiat.`;
  const limits = [10,100,500,1000,Infinity];
  const labels = ['<10','10–99','100–499','500–999','≥1000'];
  const buckets = labels.map(label=>[label,0]);
  for (const value of values) buckets[limits.findIndex(limit=>value/1000<limit)][1]++;
  bars('latency',values.length ? buckets : []);
  bars('traffic',[...group(inspected,e=>e.node)].map(([key,rows])=>[key,summarize(rows).totalTX]));
  const battery = [...group(inspected.filter(e=>'battery_pct' in e),stream)]
    .flatMap(([key,rows])=>rows.length === 1 ? [[key,rows[0].battery_pct]]
      : [[key+' ↑',rows[0].battery_pct],[key+' ↓',rows.at(-1).battery_pct]]);
  bars('battery',battery.slice(0,12),100);
}

function topology(rows) {
  const active = new Map();
  for (const e of rows) {
    if (!e.peer || !['link_up','link_down'].includes(e.event)) continue;
    const key = [e.node,e.peer].sort().join('–')+' '+(e.transport ?? '');
    if (e.event === 'link_up') active.set(key,e);
    else active.delete(key);
  }
  const cx = canvas('topology');
  const nodes = unique([...replay.map(e=>e.node), ...active.values()].flatMap(e =>
    typeof e === 'string' ? [e] : [e.node,e.peer]));
  const points = new Map(nodes.map((node,i)=>{
    const angle = 2*Math.PI*i/nodes.length-Math.PI/2;
    return [node,[320+200*Math.cos(angle),125+94*Math.sin(angle)]];
  }));
  for (const e of active.values()) {
    cx.strokeStyle = '#009687';
    cx.lineWidth = 3;
    cx.beginPath();
    cx.moveTo(...points.get(e.node));
    cx.lineTo(...points.get(e.peer));
    cx.stroke();
  }
  for (const [node,[x,y]] of points) {
    cx.beginPath();
    cx.fillStyle = '#12363a';
    cx.arc(x,y,18,0,2*Math.PI);
    cx.fill();
    cx.fillStyle = 'white';
    cx.textAlign = 'center';
    cx.fillText(node,x,y+6);
  }
  $('edges').textContent = active.size ? [...active.keys()].join(', ') : 'Legături active necunoscute la cursor.';
}

function cursor() {
  const current = Number($('seek').value);
  $('time').textContent = ms(current);
  const seen = replay.filter(e=>e.tick<=current);
  const id = $('message').value;
  const shown = id ? seen.filter(e=>e.msg === id) : seen;
  table('history',shown.slice(-250).map(e=>[n(e.tick/1000),e.node,e.event,e.peer,e.transport,e.msg]));
  topology(seen);
  if (id) {
    const observations = shown.filter(e=>e.peer && ['tx','rx','forward'].includes(e.event))
      .map(e=>`${e.node} ${e.event} ${e.peer}`);
    $('trace').textContent = (observations.length ? 'Observații — '+ observations.join(', ')+'. ' : '') +
      'Salturile fără observații rămân necunoscute.';
  } else {
    $('trace').textContent = shown.length > 250 ? 'Tabelul afișează ultimele 250 de observații de la cursor.' : '';
  }
}

function pause() {
  playing = false;
  $('play').textContent = 'Redă';
}

function configureReplay(reset) {
  if (reset) pause();
  const clock = $('clock').value;
  const shared = clock === '@';
  const visible = inspected.filter(e=>shared ? e.common !== null : stream(e) === clock);
  const read = e=>shared ? e.common : e.mono_us;
  visible.sort((a,b)=>read(a)-read(b) || a.seq-b.seq);
  const origin = visible.length ? read(visible[0]) : 0;
  replay = visible.map(e=>({...e,tick:read(e)-origin}));
  const seek = $('seek');
  const position = Number(seek.value);
  seek.max = replay.at(-1)?.tick ?? 0;
  seek.value = reset ? 0 : Math.min(position, Number(seek.max));
  $('play').disabled = seek.max === '0';
  cursor();
}

function frame(now) {
  if (!playing) return;
  const seek = $('seek');
  seek.value = Math.min(Number(seek.max), Number(seek.value) + (now-lastFrame)*1000*Number($('speed').value));
  lastFrame = now;
  cursor();
  if (seek.value === seek.max) pause();
  else requestAnimationFrame(frame);
}

function inspector() {
  table('inspect',[...group(inspected, stream)].map(([key,rows])=>{
    const seqGaps = gaps(rows);
    const traffic = summarize(rows);
    const battery = rows.filter(e=>'battery_pct' in e);
    const lost = rows.filter(e=>'lost' in e).map(e=>e.lost);
    const queue = rows.filter(e=>'queue' in e).map(e=>e.queue);
    return [key,n(rows.length),seqGaps.map(([a,b])=>a===b ? a : `${a}–${b}`).join(', ') || '0',
      lost.length ? n(lost.reduce((a,b)=>Math.max(a,b))) : '—',
      battery.length ? `${n(battery[0].battery_pct)} → ${n(battery.at(-1).battery_pct)}%` : '—',
      traffic.duration ? n(traffic.totalTX*1e6/traffic.duration)+' B/s' : '—',
      ms(percentile(rows.flatMap(e=>'rtt_us' in e ? [e.rtt_us] : []),.5)),
      n(percentile(rows.flatMap(e=>'rssi_dbm' in e ? [e.rssi_dbm] : []),.5)),
      queue.length ? n(queue.reduce((a,b)=>Math.max(a,b))) : '—',
      joined(rows.filter(e=>e.role || 'cluster' in e).map(e=>`${e.role ?? '—'} / ${e.cluster ?? '—'}`))];
  }));
}

function comparison() {
  table('compare',[...group(data.events,e=>e.session)].map(([id,rows])=>{
    const m = summarize(prepare(rows));
    return [id,sources[data.sessions[id]],joined(rows.filter(e=>e.app_version || e.protocol_version)
      .map(e=>`${e.app_version ?? '—'} / ${e.protocol_version ?? '—'}`)),
      joined(rows.flatMap(e=>[e.mode,e.transport])),joined(rows.map(e=>e.config?.routing)),
      joined(rows.flatMap(e=>[e.state,e.config?.lifecycle])),
      joined(rows.flatMap(e=>'position_interval_s' in (e.config ?? {}) ? [e.config.position_interval_s ? e.config.position_interval_s+' s' : 'oprite'] : [])),
      `${m.confirmed} / ${m.created}`,ms(percentile(m.pairs.map(e=>e.us),.95))];
  }));
}

function selectNode(reset=true) {
  inspected = sessionEvents.filter(e=>!$('node').value || e.node === $('node').value);
  const clocks = unique(inspected.map(stream)).map(key=>[key,key+' · local']);
  if (inspected.some(e=>e.common !== null)) clocks.unshift(['@','Referință comună · observații calibrate']);
  options($('clock'),clocks,clocks[0]?.[0]);
  options($('message'),[['','Toate'],...unique(inspected.map(e=>e.msg)).map(id=>[id,id])]);
  overview();
  inspector();
  configureReplay(reset);
}

function selectSession(reset=true) {
  sessionEvents = prepare(data.events.filter(e=>e.session === $('session').value));
  options($('node'),[['','Toate'],...unique(sessionEvents.map(e=>e.node)).map(id=>[id,id])]);
  selectNode(reset);
}

async function refresh(reset=true) {
  try {
    const response = await fetch('/api/data');
    if (!response.ok) throw new Error('HTTP');
    data = await response.json();
    const sessions = Object.keys(data.sessions).sort();
    options($('session'),sessions.map(id=>[id,`${id} · ${sources[data.sessions[id]]}`]),sessions[0]);
    $('status').textContent = `${sessions.length} sesiuni · ${data.events.length} observații` +
      (data.live ? ' · monitorizare live activă' : '');
    selectSession(reset);
    comparison();
    if (data.live && !liveTimer) liveTimer = setInterval(()=>refresh(false),3000);
  } catch {
    $('status').textContent = 'Datele locale nu sunt accesibile.';
  }
}

function download(url, name) {
  const link = document.createElement('a');
  link.href = url;
  link.download = name;
  link.click();
}

function report() {
  const doc = document.implementation.createHTMLDocument('Raport telemetrie mesh');
  const style = doc.createElement('style');
  style.textContent = 'body{font:16px system-ui;max-width:1100px;margin:2rem auto;padding:1rem}td,th{padding:.35rem;text-align:left;border-bottom:1px solid #ccc}img{max-width:100%}.controls,button,.timeline{display:none}.card{padding:.3rem}.card strong{margin-left:1rem}';
  doc.head.append(style);
  const title = doc.createElement('h1');
  title.textContent = 'Raport telemetrie mesh · '+$('session').selectedOptions[0]?.textContent;
  doc.body.append(title);
  const context = doc.createElement('p');
  context.textContent = `Telefon — ${$('node').value || 'toate'}. Replay — ${$('clock').selectedOptions[0]?.textContent ?? '—'}, ${$('time').textContent}.`;
  doc.body.append(context);
  const content = document.querySelector('main').cloneNode(true);
  for (const element of content.querySelectorAll('button,.controls,.timeline')) element.remove();
  for (const plot of content.querySelectorAll('canvas')) {
    const picture = doc.createElement('img');
    picture.src = $(plot.id).toDataURL('image/png');
    picture.alt = plot.getAttribute('aria-label');
    plot.replaceWith(picture);
  }
  doc.body.append(content);
  const url = URL.createObjectURL(new Blob(['<!doctype html>',doc.documentElement.outerHTML],{type:'text/html;charset=utf-8'}));
  download(url,'telemetrie.html');
  setTimeout(()=>URL.revokeObjectURL(url),1000);
}

$('refresh').onclick = ()=>refresh();
$('session').onchange = ()=>selectSession();
$('node').onchange = ()=>selectNode();
$('clock').onchange = ()=>configureReplay(true);
$('message').onchange = cursor;
$('seek').oninput = cursor;
$('play').onclick = ()=>{
  if (playing) { pause(); return; }
  if ($('seek').value === $('seek').max) $('seek').value = 0;
  playing = true;
  $('play').textContent = 'Pauză';
  lastFrame = performance.now();
  requestAnimationFrame(frame);
};
$('report').onclick = report;
for (const button of document.querySelectorAll('[data-plot]')) {
  button.onclick = ()=>download($(button.dataset.plot).toDataURL('image/png'),button.dataset.plot+'.png');
}
refresh();
