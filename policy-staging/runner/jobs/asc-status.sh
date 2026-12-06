#!/bin/bash
# READ-ONLY: App Store Connect status for every app (latest versions + their state, latest builds).
# Uses the existing "Claude" API key (App Manager, T3RMNVVD9U). Never prints the key. Changes nothing.
export ASC_KEY_ID="T3RMNVVD9U"
export ASC_ISSUER="885ab70a-d8d1-4eba-95b3-68197711e234"
export ASC_KEY_FILE="$HOME/.appstoreconnect/private_keys/AuthKey_T3RMNVVD9U.p8"
/usr/bin/env node --input-type=module <<'EOF'
import crypto from 'node:crypto';
import fs from 'node:fs';
const b64u = b => Buffer.from(b).toString('base64url');
const now = Math.floor(Date.now()/1000);
const head = b64u(JSON.stringify({alg:'ES256', kid:process.env.ASC_KEY_ID, typ:'JWT'}));
const body = b64u(JSON.stringify({iss:process.env.ASC_ISSUER, iat:now, exp:now+600, aud:'appstoreconnect-v1'}));
const sig = crypto.sign('sha256', Buffer.from(head+'.'+body),
  {key: fs.readFileSync(process.env.ASC_KEY_FILE), dsaEncoding:'ieee-p1363'});
const jwt = head+'.'+body+'.'+b64u(sig);
const get = async p => { const r = await fetch('https://api.appstoreconnect.apple.com'+p, {headers:{Authorization:'Bearer '+jwt}});
  if (!r.ok) throw new Error(p+' -> HTTP '+r.status+' '+(await r.text()).slice(0,300)); return r.json(); };
console.log('ASC status at', new Date().toISOString());
const apps = (await get('/v1/apps?limit=50&fields[apps]=name,bundleId')).data;
for (const a of apps) {
  console.log(`\n== ${a.attributes.name} (${a.attributes.bundleId}) id ${a.id}`);
  try {
    const v = (await get(`/v1/apps/${a.id}/appStoreVersions?limit=3&fields[appStoreVersions]=versionString,appStoreState,appVersionState,createdDate`)).data;
    for (const x of v) console.log(`  version ${x.attributes.versionString}: ${x.attributes.appVersionState || x.attributes.appStoreState}  (created ${(x.attributes.createdDate||'').slice(0,10)})`);
    const b = (await get(`/v1/builds?filter[app]=${a.id}&sort=-uploadedDate&limit=3&fields[builds]=version,processingState,uploadedDate`)).data;
    for (const x of b) console.log(`  build ${x.attributes.version}: ${x.attributes.processingState}  (uploaded ${(x.attributes.uploadedDate||'').slice(0,16)})`);
  } catch (e) { console.log('  ERROR', e.message); }
}
EOF
echo "DONE"
