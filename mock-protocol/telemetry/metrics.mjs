export const stream = e => `${e.node}/${e.boot}`;
export const percentile = (values, p) => {
  const sorted = [...values].sort((a,b) => a-b);
  return sorted.length ? sorted[Math.ceil(sorted.length*p)-1] : null;
};
export function group(items, key) {
  const map = new Map();
  for (const item of items) {
    const k = key(item);
    if (!map.has(k)) map.set(k, []);
    map.get(k).push(item);
  }
  return map;
}

export function prepare(events) {
  const result = [];
  for (const rows of group(events, stream).values()) {
    const clocks = rows.filter(e => e.event === 'clock' && 'offset_us' in e)
      .sort((a,b) => a.mono_us-b.mono_us || a.seq-b.seq);
    const sorted = [...rows].sort((a,b) => a.mono_us-b.mono_us || a.seq-b.seq);
    let next = 0;
    for (const e of sorted) {
      while (next < clocks.length && clocks[next].mono_us <= e.mono_us) next++;
      const clock = clocks[next-1];
      const age = clock ? e.mono_us-clock.mono_us : null;
      // Without a drift bound, only the calibration instant has a bounded estimate.
      const error = clock && (age === 0 || 'drift_ppm' in clock)
        ? clock.uncertainty_us + Math.abs(clock.drift_ppm ?? 0)*age/1e6 : null;
      result.push({...e, common: error !== null && error <= 50000 ? e.mono_us+clock.offset_us : null, error});
    }
  }
  return result;
}

export function latency(source, target) {
  if (stream(source) === stream(target)) {
    const us = target.mono_us-source.mono_us;
    return us >= 0 ? {us, error:0} : null;
  }
  if (source.common === null || target.common === null) return null;
  const us = target.common-source.common;
  const error = source.error+target.error;
  return us >= error ? {us,error} : null;
}

export function summarize(events, reference = events) {
  const creations = group(reference.filter(e => e.event === 'create' && e.msg), e => e.msg);
  const displays = group(events.filter(e => e.event === 'display' && e.msg), e => e.msg);
  const confirmed = [...displays.keys()].filter(id => creations.has(id));
  const pairs = [];
  let repeated = 0;
  let unknown = 0;
  for (const [id, rows] of displays) {
    for (const byNode of group(rows,e => e.node).values()) {
      repeated += byNode.length-1;
      const origin = creations.get(id);
      // A repeated display is counted once. Across boots, pick the earliest
      // display only when every candidate has a comparable timestamp.
      const clockable = byNode.every(e => e.common !== null);
      const comparable = byNode.every(e => stream(e) === stream(byNode[0]));
      if (origin?.length !== 1 || (!clockable && !comparable)) { unknown++; continue; }
      const first = byNode.reduce((a,b) =>
        (comparable ? a.mono_us <= b.mono_us : a.common <= b.common) ? a : b);
      const sample = latency(origin[0], first);
      if (sample) pairs.push(sample);
      else unknown++;
    }
  }
  const bytes = {data:0, control:0, telemetry:0, unknown:0};
  let unmetered = 0;
  let rx = 0;
  for (const e of events) {
    if (e.event === 'tx') {
      if ('bytes' in e) bytes[e.traffic ?? 'unknown'] += e.bytes;
      else unmetered++;
    }
    if (e.event === 'rx') rx += e.bytes ?? 0;
  }
  const times = events.filter(e => e.common !== null).map(e => e.common);
  const aligned = times.length === events.length;
  const singleStream = group(events, stream).size === 1;
  const duration = singleStream ? span(events.map(e => e.mono_us)) : aligned ? span(times) : 0;
  const totalTX = Object.values(bytes).reduce((a,b) => a+b,0);
  return {created:creations.size, confirmed:confirmed.length, missing:creations.size-confirmed.length,
    pairs, unknown, repeated, bytes, rx, unmetered, duration, totalTX,
    duplicates:events.filter(e => e.event === 'duplicate').length};
}

function span(values) {
  let min = Infinity;
  let max = -Infinity;
  for (const value of values) { min = Math.min(min, value); max = Math.max(max, value); }
  return values.length > 1 ? max-min : 0;
}

export function gaps(events) {
  let previous = 0;
  const missing = [];
  for (const e of [...events].sort((a,b) => a.seq-b.seq)) {
    if (e.seq > previous+1) missing.push([previous+1,e.seq-1]);
    previous = e.seq;
  }
  return missing;
}
