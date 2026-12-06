/**
 * Apaga pedidos e chamados na nuvem (não mexe em contas nem mesas).
 *
 *   cd plataforma
 *   $env:SUPABASE_URL="https://prsjpbbvqhqdggsdnzog.supabase.co"
 *   $env:SUPABASE_SERVICE_ROLE_KEY="…"   # só no PC, nunca no Git
 *   node scripts/wipe-ops.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

function loadDotEnv() {
  const p = path.join(path.dirname(fileURLToPath(import.meta.url)), '../.env');
  try {
    if (!fs.existsSync(p)) return;
    for (const line of fs.readFileSync(p, 'utf8').split(/\r?\n/)) {
      const t = line.trim();
      if (!t || t.startsWith('#')) continue;
      const i = t.indexOf('=');
      if (i < 1) continue;
      const k = t.slice(0, i).trim();
      let v = t.slice(i + 1).trim();
      if ((v.startsWith('"') && v.endsWith('"')) || (v.startsWith("'") && v.endsWith("'"))) v = v.slice(1, -1);
      if (k && process.env[k] == null) process.env[k] = v;
    }
  } catch { /* */ }
}
loadDotEnv();

const URL = String(process.env.SUPABASE_URL || '').replace(/\/$/, '');
const KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || process.env.SUPABASE_SECRET_KEY || '';
if (!URL || !KEY) {
  console.error('Defina SUPABASE_URL e SUPABASE_SERVICE_ROLE_KEY.');
  process.exit(1);
}

async function api(path, method, extra = {}) {
  const res = await fetch(URL + path, {
    method,
    headers: {
      apikey: KEY,
      Authorization: 'Bearer ' + KEY,
      'Content-Type': 'application/json',
      Prefer: extra.prefer || 'return=representation,count=exact',
      ...(extra.range ? { Range: extra.range } : {})
    }
  });
  const text = await res.text();
  let data = null;
  try { data = text ? JSON.parse(text) : null; } catch { data = text; }
  if (!res.ok) {
    const err = new Error((data && (data.message || data.error)) || text || res.statusText);
    err.status = res.status;
    throw err;
  }
  const range = res.headers.get('content-range') || '';
  const total = range.includes('/') ? Number(range.split('/')[1]) : (Array.isArray(data) ? data.length : null);
  return { data, total };
}

async function count(table) {
  const r = await api('/rest/v1/' + table + '?select=id&limit=1', 'GET', { range: '0-0', prefer: 'count=exact' });
  return Number.isFinite(r.total) ? r.total : 0;
}

async function wipe(table) {
  await api('/rest/v1/' + table + '?id=not.is.null', 'DELETE', { prefer: 'return=minimal' });
}

const before = {
  orders: await count('orders'),
  waiter_calls: await count('waiter_calls'),
  order_events: await count('order_events').catch(() => 0)
};
console.log('Antes:', before);

await wipe('order_events').catch(() => {});
await wipe('waiter_calls');
await wipe('orders');

const after = {
  orders: await count('orders'),
  waiter_calls: await count('waiter_calls'),
  order_events: await count('order_events').catch(() => 0)
};
console.log('Depois:', after);
if (after.orders || after.waiter_calls) {
  console.error('Ainda há linhas. Corra sistema/supabase/schema_v14_limpar_ops.sql no SQL Editor.');
  process.exit(2);
}
console.log('Pedidos e chamados esvaziados.');
