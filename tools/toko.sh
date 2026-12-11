#!/usr/bin/env bash
# Bekukan / aktifkan toko Digimap Staff Portal. Jalankan di Google Cloud Shell:
#   bash <(curl -sL https://raw.githubusercontent.com/digidashboard/digidashboard.github.io/main/tools/toko.sh) bekukan M246 "Pesan opsional"
#   bash <(curl -sL https://raw.githubusercontent.com/digidashboard/digidashboard.github.io/main/tools/toko.sh) aktifkan M246
set -euo pipefail
AKSI=$(echo "${1:-}" | tr 'A-Z' 'a-z'); KODE=$(echo "${2:-}" | tr 'A-Z' 'a-z'); PESAN="${3:-}"
declare -A PROJ=(
  [m223]=digidashboard-6336a
  [m246]=digimap-m246-101610
  [m229]=digimap-m229-110943
)
if [[ "$AKSI" != "bekukan" && "$AKSI" != "aktifkan" ]] || [ -z "${PROJ[$KODE]:-}" ]; then
  echo "Pakai: toko.sh bekukan|aktifkan <KODE> [pesan]"; echo "Kode toko: ${!PROJ[*]}"; exit 1
fi
export AKSI PESAN PROJECT="${PROJ[$KODE]}" KODE
curl -sfL "https://raw.githubusercontent.com/digidashboard/digidashboard.github.io/main/firestore.rules" -o /tmp/firestore.rules
export TOKEN=$(gcloud auth print-access-token)
python3 - <<'PY'
import json, os, time, urllib.request, urllib.error
P=os.environ['PROJECT']; T=os.environ['TOKEN']; A=os.environ['AKSI']
def call(method, url, body=None, quiet=False):
    h={'Content-Type':'application/json','Authorization':'Bearer '+T,'X-Goog-User-Project':P}
    req=urllib.request.Request(url, data=json.dumps(body).encode() if body is not None else None, headers=h, method=method)
    try:
        with urllib.request.urlopen(req) as r: return json.loads(r.read() or b'{}')
    except urllib.error.HTTPError as e:
        msg=e.read().decode()
        if quiet: return {'__error': msg}
        raise SystemExit(f'GAGAL {method} {url}\n{msg}')
FROZEN_RULES = """rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /public/{d} { allow read: if true; }
    match /{document=**} { allow read, write: if false; }
  }
}"""
src = FROZEN_RULES if A == 'bekukan' else open('/tmp/firestore.rules').read()
frozen = A == 'bekukan'
# 1. status untuk tampilan aplikasi
call('PATCH', f'https://firestore.googleapis.com/v1/projects/{P}/databases/(default)/documents/public/status',
     {'fields': {'frozen': {'booleanValue': frozen}, 'message': {'stringValue': os.environ.get('PESAN','')}, 'updatedAt': {'stringValue': time.strftime('%Y-%m-%d %H:%M:%S')}}})
# 2. rules database
rs = call('POST', f'https://firebaserules.googleapis.com/v1/projects/{P}/rulesets', {'source': {'files': [{'name': 'firestore.rules', 'content': src}]}})
rel = {'name': f'projects/{P}/releases/cloud.firestore', 'rulesetName': rs['name']}
r = call('PATCH', f'https://firebaserules.googleapis.com/v1/projects/{P}/releases/cloud.firestore', {'release': rel}, quiet=True)
if '__error' in r: call('POST', f'https://firebaserules.googleapis.com/v1/projects/{P}/releases', rel)
k = os.environ['KODE'].upper()
print(f'\n== {k} DIBEKUKAN ==\nWeb menampilkan layar "Akses dibekukan" dan database terkunci total. Data tetap aman.' if frozen
      else f'\n== {k} AKTIF ==\nRules normal terpasang dan web bisa dipakai lagi seperti biasa.')
print('(Perubahan rules butuh hingga 1 menit untuk berlaku.)')
PY
