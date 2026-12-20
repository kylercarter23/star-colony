import './style.css';
import { supabase, configured } from './supabase';

type Cost = { metal: number; crystal: number; deuterium: number; secs: number };
type Building = { slot: number; type: string; level: number; finish_at: string | null; next: Cost };
type PlanetData = {
  name: string; x: number; y: number; world: string;
  metal: number; crystal: number; deuterium: number;
  rates: { metal: number; crystal: number; deuterium: number };
  buildings: Building[]; now: string;
};

const LABELS: Record<string, string> = {
  command_core: 'Command Core', metal_mine: 'Metal Mine', crystal_extractor: 'Crystal Extractor',
  deuterium_rig: 'Deuterium Rig', shipyard: 'Shipyard', lab: 'Research Lab',
};

const app = document.getElementById('app')!;
let tick: number | undefined;

function html(s: string) { app.innerHTML = s; }
function $(id: string) { return document.getElementById(id) as HTMLElement; }
function fmt(n: number) { return Math.floor(n).toLocaleString(); }
function dur(s: number) {
  s = Math.max(0, Math.ceil(s));
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60;
  return h ? `${h}h ${m}m` : m ? `${m}m ${r}s` : `${r}s`;
}

async function start() {
  if (!configured) {
    html(`<h1>Star Colony</h1><div class="panel">Supabase is not configured. Set VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY (see README).</div>`);
    return;
  }
  const { data } = await supabase.auth.getSession();
  if (!data.session) return showAuth();
  const { data: player } = await supabase.from('players').select('name').maybeSingle();
  if (!player) return showJoin();
  showBase();
}

function showAuth() {
  clearInterval(tick);
  html(`<h1>Star Colony</h1><p class="dim">Build a colony. Command a fleet. Rule the sector.</p>
  <div class="panel">
    <input id="email" type="email" placeholder="Email" autocomplete="email" />
    <input id="pass" type="password" placeholder="Password (6+ chars)" autocomplete="current-password" />
    <div class="err" id="err"></div>
    <div class="row"><button id="in">Log in</button><button id="up" class="ghost">Sign up</button></div>
  </div>`);
  const creds = () => ({ email: (($('email') as HTMLInputElement).value).trim(), password: ($('pass') as HTMLInputElement).value });
  $('in').onclick = async () => {
    const { error } = await supabase.auth.signInWithPassword(creds());
    if (error) $('err').textContent = error.message; else start();
  };
  $('up').onclick = async () => {
    const { data, error } = await supabase.auth.signUp(creds());
    if (error) $('err').textContent = error.message;
    else if (!data.session) $('err').textContent = 'Check your email to confirm, then log in.';
    else start();
  };
}

function showJoin() {
  clearInterval(tick);
  html(`<h1>Choose your name</h1><p class="dim">You will be placed on a server automatically.</p>
  <div class="panel"><input id="cmd" placeholder="Commander name (3-16 chars)" maxlength="16" />
  <div class="err" id="err"></div><button id="go">Found my colony</button></div>`);
  $('go').onclick = async () => {
    const { error } = await supabase.rpc('join_world', { p_name: ($('cmd') as HTMLInputElement).value.trim() });
    if (error) $('err').textContent = error.message; else start();
  };
}

async function showBase() {
  const { data, error } = await supabase.rpc('get_planet');
  if (error || !data) { html(`<div class="panel err">${error?.message ?? 'Failed to load'}</div>`); return; }
  const p = data as PlanetData;
  const offset = new Date(p.now).getTime() - Date.now(); // server clock offset
  const t0 = Date.now() + offset;

  const render = () => {
    const nowMs = Date.now() + offset;
    const hrs = (nowMs - t0) / 3600000;
    const r = (k: 'metal' | 'crystal' | 'deuterium') => p[k] + p.rates[k] * hrs;
    const busy = p.buildings.some(b => b.finish_at && new Date(b.finish_at).getTime() > nowMs);
    const list = p.buildings.map(b => {
      const left = b.finish_at ? (new Date(b.finish_at).getTime() - nowMs) / 1000 : 0;
      const upgrading = b.finish_at && left > 0;
      const done = b.finish_at && left <= 0;
      const afford = r('metal') >= b.next.metal && r('crystal') >= b.next.crystal && r('deuterium') >= b.next.deuterium;
      const action = done ? `<button data-refresh="1">Collect</button>`
        : upgrading ? `<span class="dim">${dur(left)}</span>`
        : `<button data-slot="${b.slot}" ${busy || !afford ? 'disabled' : ''}>Upgrade</button>`;
      return `<div class="panel bld"><div><div class="name">${LABELS[b.type] ?? b.type} · Lv ${b.level}</div>
        <div class="meta">Next: ${fmt(b.next.metal)}M ${fmt(b.next.crystal)}C ${fmt(b.next.deuterium)}D · ${dur(b.next.secs)}</div></div>${action}</div>`;
    }).join('');
    html(`<h1>${p.name}</h1><div class="dim">${p.world} · Sector ${p.x}:${p.y}</div>
      <h2>Resources</h2><div class="panel res">
        <div><b>${fmt(r('metal'))}</b><small>Metal +${fmt(p.rates.metal)}/h</small></div>
        <div><b>${fmt(r('crystal'))}</b><small>Crystal +${fmt(p.rates.crystal)}/h</small></div>
        <div><b>${fmt(r('deuterium'))}</b><small>Deuterium +${fmt(p.rates.deuterium)}/h</small></div></div>
      <h2>Colony</h2>${list}<div id="err" class="err"></div>
      <button class="ghost" id="out">Log out</button>`);
    $('out').onclick = async () => { await supabase.auth.signOut(); showAuth(); };
    app.querySelectorAll<HTMLButtonElement>('button[data-slot]').forEach(btn => {
      btn.onclick = async () => {
        const { error: e } = await supabase.rpc('upgrade_building', { p_slot: Number(btn.dataset.slot) });
        if (e) $('err').textContent = e.message; else { clearInterval(tick); showBase(); }
      };
    });
    app.querySelectorAll<HTMLButtonElement>('button[data-refresh]').forEach(btn => {
      btn.onclick = () => { clearInterval(tick); showBase(); };
    });
  };
  clearInterval(tick);
  render();
  tick = window.setInterval(render, 1000);
}

start();
