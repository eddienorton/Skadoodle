#!/bin/bash
# READ-ONLY: App Store sales summary (units + proceeds per app) for the last 12 months, monthly, plus the last 14 days.
# Uses the "Claude Sales" API key (Finance, 773GV68L4D). Never prints the key. Changes nothing.
# Output also saved as TSV files in manager/private/sales/ (private, never pushed).
export ASC_KEY_ID="773GV68L4D"
export ASC_ISSUER="885ab70a-d8d1-4eba-95b3-68197711e234"
export ASC_KEY_FILE="$HOME/.appstoreconnect/private_keys/AuthKey_773GV68L4D.p8"
export ASC_VENDOR="91069738"
export OUT_DIR="$HOME/Development/Active/Skadoodle/manager/private/sales"
mkdir -p "$OUT_DIR"
/usr/bin/env node --input-type=module <<'EOF'
import crypto from 'node:crypto';
import fs from 'node:fs';
import zlib from 'node:zlib';
const b64u = b => Buffer.from(b).toString('base64url');
const now = Math.floor(Date.now()/1000);
const head = b64u(JSON.stringify({alg:'ES256', kid:process.env.ASC_KEY_ID, typ:'JWT'}));
const body = b64u(JSON.stringify({iss:process.env.ASC_ISSUER, iat:now, exp:now+1200, aud:'appstoreconnect-v1'}));
const sig = crypto.sign('sha256', Buffer.from(head+'.'+body),
  {key: fs.readFileSync(process.env.ASC_KEY_FILE), dsaEncoding:'ieee-p1363'});
const jwt = head+'.'+body+'.'+b64u(sig);
async function report(freq, date, version = '1_1') {
  const q = new URLSearchParams({'filter[frequency]':freq,'filter[reportType]':'SALES','filter[reportSubType]':'SUMMARY',
    'filter[vendorNumber]':process.env.ASC_VENDOR,'filter[reportDate]':date,'filter[version]':version});
  const r = await fetch('https://api.appstoreconnect.apple.com/v1/salesReports?'+q, {headers:{Authorization:'Bearer '+jwt, Accept:'application/a-gzip'}});
  if (r.status === 404) return null;           // no sales that period, or report not ready yet
  if (!r.ok) {
    const text = await r.text();
    // Older periods only exist as report version 1_0 (Apple says so in the 400 error): retry once with it.
    if (r.status === 400 && version === '1_1' && text.includes('1_0')) return report(freq, date, '1_0');
    throw new Error(freq+' '+date+' -> HTTP '+r.status+' '+text.slice(0,300));
  }
  const tsv = zlib.gunzipSync(Buffer.from(await r.arrayBuffer())).toString('utf8');
  fs.writeFileSync(`${process.env.OUT_DIR}/${freq.toLowerCase()}-${date}.tsv`, tsv);
  return tsv;
}
// Sum units and developer proceeds (in the row's currency, converted roughly to USD is NOT attempted) per app title.
function summarize(tsv) {
  const [h, ...rows] = tsv.trim().split('\n'); const c = h.split('\t');
  const i = n => c.indexOf(n);
  const out = {};
  for (const line of rows) { const f = line.split('\t');
    const t = f[i('Title')], type = f[i('Product Type Identifier')];
    const k = t + (['1','1F','1T','F1'].includes(type) ? '' : ` [${type}]`);
    const o = out[k] ??= {units:0, proceeds:{}};
    const u = Number(f[i('Units')]) || 0; o.units += u;
    const cur = f[i('Currency of Proceeds')]; o.proceeds[cur] = (o.proceeds[cur]||0) + u*(Number(f[i('Developer Proceeds')])||0);
  }
  return out;
}
const fmt = o => Object.entries(o).sort((a,b)=>b[1].units-a[1].units).map(([t,v]) =>
  `    ${t}: ${v.units} units, proceeds ${Object.entries(v.proceeds).filter(([,p])=>p).map(([c,p])=>p.toFixed(2)+' '+c).join(', ')||'0'}`).join('\n');
console.log('ASC sales at', new Date().toISOString(), '(units include free downloads; proceeds are what Apple pays after its cut)');
const d = new Date();
console.log('\n== MONTHLY (last 12 months)');
for (let k = 1; k <= 12; k++) {
  const m = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth()-k, 1)); const ym = m.toISOString().slice(0,7);
  try { const t = await report('MONTHLY', ym); console.log(`  ${ym}:` + (t ? '\n'+fmt(summarize(t)) : ' no report')); }
  catch (e) { console.log(`  ${ym}: ERROR ${e.message}`); }
}
console.log('\n== DAILY (last 14 days)');
for (let k = 1; k <= 14; k++) {
  const day = new Date(Date.now() - k*86400000).toISOString().slice(0,10);
  try { const t = await report('DAILY', day); console.log(`  ${day}:` + (t ? '\n'+fmt(summarize(t)) : ' no report')); }
  catch (e) { console.log(`  ${day}: ERROR ${e.message}`); }
}
EOF
echo "DONE"
