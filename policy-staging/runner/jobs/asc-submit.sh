#!/bin/bash
# App Store release for ONE app version, from .runner/release/request.json: mode "check" only READS and prints the plan; mode "submit" sets What's New, attaches the build and submits for review.
# Only on Eddie's go for that version. Apps allowed: imow, ssnyc, wuzi, bathroom, players. Key: "Claude release" (App Manager, 5W6Z8YZHZ6). Never prints the key. Never releases to the public (release type is left as it is).
REQ="$HOME/Development/Active/Skadoodle/.runner/release/request.json"
[ -f "$REQ" ] || { echo "no $REQ"; exit 1; }
SNAP="$REQ.done-$(date +%Y%m%d-%H%M%S)"; mv "$REQ" "$SNAP" || exit 1
export REQ_FILE="$SNAP"
export ASC_KEY_ID="5W6Z8YZHZ6"
export ASC_ISSUER="885ab70a-d8d1-4eba-95b3-68197711e234"
export ASC_KEY_FILE="$HOME/.appstoreconnect/private_keys/AuthKey_5W6Z8YZHZ6.p8"
/usr/bin/env node --input-type=module <<'EOF'
import crypto from 'node:crypto';
import fs from 'node:fs';
const BUNDLES = {imow: 'maxsdad.TellMe', ssnyc: 'maxsdad.SimpleSubwayNYC', wuzi: 'maxsdad.WhereWuzi', bathroom: 'maxsdad.NearestBathroomNYC', players: 'maxsdad.shuffleboard-ratings'};
const req = JSON.parse(fs.readFileSync(process.env.REQ_FILE, 'utf8'));
const bundle = BUNDLES[req.app];
const die = m => { console.log('STOPPED: ' + m); process.exit(1); };
if (!bundle) die(`unknown app "${req.app}" (allowed: ${Object.keys(BUNDLES).join(', ')})`);
if (!/^\d+(\.\d+){1,2}$/.test(req.version || '')) die('bad version');
if (!/^\d+$/.test(String(req.build || ''))) die('bad build');
if (!['check', 'submit'].includes(req.mode)) die('mode must be check or submit');
if (typeof req.whatsNew !== 'string' || req.whatsNew.trim().length < 5 || req.whatsNew.length > 4000) die('whatsNew missing or too long');
const b64u = b => Buffer.from(b).toString('base64url');
const now = Math.floor(Date.now() / 1000);
const head = b64u(JSON.stringify({alg: 'ES256', kid: process.env.ASC_KEY_ID, typ: 'JWT'}));
const body = b64u(JSON.stringify({iss: process.env.ASC_ISSUER, iat: now, exp: now + 1200, aud: 'appstoreconnect-v1'}));
const sig = crypto.sign('sha256', Buffer.from(head + '.' + body), {key: fs.readFileSync(process.env.ASC_KEY_FILE), dsaEncoding: 'ieee-p1363'});
const jwt = head + '.' + body + '.' + b64u(sig);
const api = async (method, p, data) => {
  const r = await fetch('https://api.appstoreconnect.apple.com' + p, {method,
    headers: {Authorization: 'Bearer ' + jwt, 'Content-Type': 'application/json'}, body: data ? JSON.stringify({data}) : undefined});
  const t = await r.text();
  if (!r.ok) throw new Error(`${method} ${p} -> HTTP ${r.status} ${t.slice(0, 600)}`);
  return t ? JSON.parse(t) : {};
};
const SUBMIT = req.mode === 'submit';
console.log(`${SUBMIT ? 'SUBMIT' : 'CHECK (read-only)'}: ${req.app} ${req.version} (${req.build}) at ${new Date().toISOString()}`);
try {
  const app = (await api('GET', `/v1/apps?filter[bundleId]=${bundle}&fields[apps]=name`)).data[0];
  if (!app) die('app not found for ' + bundle);
  console.log(`app: ${app.attributes.name} (${app.id})`);
  const builds = (await api('GET', `/v1/builds?filter[app]=${app.id}&filter[version]=${req.build}&filter[preReleaseVersion.version]=${req.version}&fields[builds]=version,processingState,usesNonExemptEncryption,uploadedDate`)).data;
  const build = builds[0];
  if (!build) die(`build ${req.version} (${req.build}) not found in App Store Connect yet`);
  console.log(`build: ${req.version} (${req.build}) ${build.attributes.processingState}, encryption flag: ${build.attributes.usesNonExemptEncryption}`);
  if (build.attributes.processingState !== 'VALID') die('build is not done processing (' + build.attributes.processingState + ')');
  const vs = (await api('GET', `/v1/apps/${app.id}/appStoreVersions?filter[platform]=IOS&limit=10&fields[appStoreVersions]=versionString,appVersionState,appStoreState,releaseType`)).data;
  const live = vs.find(v => ['READY_FOR_SALE', 'READY_FOR_DISTRIBUTION'].includes(v.attributes.appVersionState || v.attributes.appStoreState));
  console.log('live version: ' + (live ? live.attributes.versionString : 'none'));
  let ver = vs.find(v => v.attributes.versionString === req.version);
  if (ver) console.log(`version ${req.version} exists: ${ver.attributes.appVersionState || ver.attributes.appStoreState}, release type ${ver.attributes.releaseType}`);
  else console.log(`version ${req.version} does not exist yet${SUBMIT ? ': creating' : ': would create'}`);
  const editable = s => ['PREPARE_FOR_SUBMISSION', 'DEVELOPER_REJECTED', 'REJECTED', 'METADATA_REJECTED'].includes(s);
  if (ver && !editable(ver.attributes.appVersionState || ver.attributes.appStoreState)) die('version is not in an editable state');
  const other = vs.find(v => v !== ver && editable(v.attributes.appVersionState || v.attributes.appStoreState));
  if (!ver && other) die(`another editable version (${other.attributes.versionString}) exists; fix by hand`);
  if (!SUBMIT) {
    console.log("What's New would be:\n---\n" + req.whatsNew + '\n---');
    if (req.descriptionReplace) console.log(`description change: "${req.descriptionReplace.old}" -> "${req.descriptionReplace.new}" (checked against the live text when submitting)`);
    console.log('PLAN: ' + [ver ? null : 'create version', "set What's New (all languages)", 'attach build',
      build.attributes.usesNonExemptEncryption == null ? 'answer encryption: none' : null, 'submit for review'].filter(Boolean).join(' -> '));
    console.log('CHECK OK');
    process.exit(0);
  }
  if (!ver) ver = (await api('POST', '/v1/appStoreVersions', {type: 'appStoreVersions',
    attributes: {platform: 'IOS', versionString: req.version}, relationships: {app: {data: {type: 'apps', id: app.id}}}})).data;
  console.log('version id ' + ver.id);
  const locs = (await api('GET', `/v1/appStoreVersions/${ver.id}/appStoreVersionLocalizations`)).data;
  for (const l of locs) {
    const attributes = {whatsNew: req.whatsNew};
    const d = l.attributes.description || '';
    if (req.descriptionReplace) {
      const {old: o, new: n} = req.descriptionReplace;
      if (d.split(o).length === 2) { attributes.description = d.replace(o, n); console.log(`description: "${o}" -> "${n}" (${l.attributes.locale})`); }
      else console.log(`description NOT changed (${l.attributes.locale}): the old sentence wasn't found exactly once`);
    }
    await api('PATCH', `/v1/appStoreVersionLocalizations/${l.id}`, {type: 'appStoreVersionLocalizations', id: l.id, attributes});
    console.log(`What's New set (${l.attributes.locale})`);
  }
  if (build.attributes.usesNonExemptEncryption == null) {
    await api('PATCH', `/v1/builds/${build.id}`, {type: 'builds', id: build.id, attributes: {usesNonExemptEncryption: false}});
    console.log('encryption answered: none');
  }
  await api('PATCH', `/v1/appStoreVersions/${ver.id}/relationships/build`, {type: 'builds', id: build.id});
  console.log('build attached');
  const open = (await api('GET', `/v1/reviewSubmissions?filter[app]=${app.id}&filter[state]=READY_FOR_REVIEW&filter[platform]=IOS`)).data;
  let sub = open[0];
  if (!sub) sub = (await api('POST', '/v1/reviewSubmissions', {type: 'reviewSubmissions',
    attributes: {platform: 'IOS'}, relationships: {app: {data: {type: 'apps', id: app.id}}}})).data;
  await api('POST', '/v1/reviewSubmissionItems', {type: 'reviewSubmissionItems', relationships: {
    reviewSubmission: {data: {type: 'reviewSubmissions', id: sub.id}}, appStoreVersion: {data: {type: 'appStoreVersions', id: ver.id}}}});
  await api('PATCH', `/v1/reviewSubmissions/${sub.id}`, {type: 'reviewSubmissions', id: sub.id, attributes: {submitted: true}});
  const after = (await api('GET', `/v1/appStoreVersions/${ver.id}?fields[appStoreVersions]=versionString,appVersionState,appStoreState`)).data;
  console.log(`SUBMITTED: ${req.app} ${req.version} (${req.build}) is now ${after.attributes.appVersionState || after.attributes.appStoreState}`);
} catch (e) { console.log('ERROR ' + e.message); process.exit(2); }
EOF
RC=$?
echo "DONE (exit $RC)"
exit $RC
