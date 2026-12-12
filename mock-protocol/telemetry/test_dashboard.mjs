import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {setImmediate} from 'node:timers/promises';

const file = name => readFileSync(new URL(name,import.meta.url),'utf8');

class Element {
  children = [];
  value = '';
  max = '0';
  textContent = '';
  replaceChildren(...children) { this.children = children; }
  append(...children) { this.children.push(...children); }
  insertCell() { const cell = new Element(); this.append(cell); return cell; }
  getContext() { return new Proxy({}, {get:()=>()=>{}}); }
}

const elements = new Map([...file('index.html').matchAll(/id="([^"]+)"/g)]
  .map(([,id])=>[id,new Element()]));
elements.get('speed').value = '1';
const fixture = file('synthetic.jsonl').trim().split('\n').map(JSON.parse);
globalThis.document = {
  getElementById: id=>elements.get(id),
  createElement: ()=>new Element(),
  querySelectorAll: ()=>[],
};
globalThis.Option = class { constructor(text,value) { this.textContent=text; this.value=value; } };
globalThis.fetch = async path=>{
  assert.equal(path,'/api/data');
  return {ok:true,json:async()=>({events:fixture,sessions:{demo01:'synthetic'},imports:{}})};
};
let callback;
globalThis.requestAnimationFrame = fn=>{callback=fn;};
const js = file('app.js').replace('./metrics.mjs',new URL('./metrics.mjs',import.meta.url).href);
await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
await setImmediate();
const get = id=>elements.get(id);
assert.match(get('status').textContent,/27 observații/);
assert.equal(get('inspect').children.length,4);
assert.equal(get('compare').children.length,1);
get('seek').value = get('seek').max;
get('seek').oninput();
assert.match(get('edges').textContent,/A–B ble/);
assert.doesNotMatch(get('edges').textContent,/B–F ble/);
get('message').value = 'm01';
get('message').onchange();
assert.match(get('trace').textContent,/A tx B/);
assert.ok(get('history').children.every(row=>row.children.at(-1).textContent==='m01'));
get('play').onclick();
assert.equal(get('play').textContent,'Pauză');
get('speed').value = '50';
callback(performance.now()+1000);
assert.equal(get('play').textContent,'Redă');
get('node').value = 'F';
get('node').onchange();
get('clock').value = 'F/run31';
get('clock').onchange();
assert.equal(get('seek').max,15);
console.log('Replay, play/pause, seek, message, topology, phone and local clock controls passed.');
