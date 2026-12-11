#!/usr/bin/env bash
# Setup database Firebase untuk toko baru Digimap Staff Portal.
# Jalankan di Google Cloud Shell:
#   bash <(curl -sL https://raw.githubusercontent.com/digidashboard/digidashboard.github.io/main/tools/setup-toko.sh) M246 [project-id-lanjutan]
set -euo pipefail
KODE="${1:-}"
if [ -z "$KODE" ]; then read -rp "Kode toko (mis. M246): " KODE; fi
KODE_LC=$(echo "$KODE" | tr 'A-Z' 'a-z' | tr -cd 'a-z0-9')
export KODE KODE_LC
echo ""
read -rp "Username admin pertama [admin]: " ADMIN_USER; ADMIN_USER=${ADMIN_USER:-admin}
read -rp "Nama admin (sesuai nama di SPW): " ADMIN_NAME
while true; do
  read -rsp "Password admin (min 6 karakter): " ADMIN_PASS; echo
  [ ${#ADMIN_PASS} -ge 6 ] && break; echo "Password terlalu pendek."
done
export ADMIN_USER ADMIN_NAME ADMIN_PASS
PROJECT="${2:-}"
if [ -n "$PROJECT" ] && gcloud projects describe "$PROJECT" >/dev/null 2>&1; then
  echo ""; echo "== Melanjutkan project $PROJECT =="
else
  PROJECT="digimap-${KODE_LC}-$(date +%y%m%d%H%M | tail -c 7)"
  echo ""; echo "== Membuat project $PROJECT =="
  gcloud projects create "$PROJECT" --name="Digimap $KODE" --quiet
fi
export PROJECT
echo "== Mengaktifkan layanan (1-2 menit) =="
for i in 1 2 3; do
  gcloud services enable firebase.googleapis.com firestore.googleapis.com identitytoolkit.googleapis.com firebaserules.googleapis.com --project "$PROJECT" --quiet && break
  echo "Coba lagi..."; sleep 15
done
curl -sL https://raw.githubusercontent.com/digidashboard/digidashboard.github.io/main/firestore.rules -o /tmp/firestore.rules
export TOKEN=$(gcloud auth print-access-token)
python3 - <<'PY'
import json, os, time, urllib.request, urllib.error
P=os.environ['PROJECT']; T=os.environ['TOKEN']
def call(method, url, body=None, auth=True, quiet=False):
    h={'Content-Type':'application/json'}
    if auth: h.update({'Authorization':'Bearer '+T,'X-Goog-User-Project':P})
    req=urllib.request.Request(url, data=json.dumps(body).encode() if body is not None else None, headers=h, method=method)
    for attempt in range(12):
        try:
            with urllib.request.urlopen(req) as r: return json.loads(r.read() or b'{}')
        except urllib.error.HTTPError as e:
            msg=e.read().decode()
            if 'USER_PROJECT_DENIED' in msg or 'SERVICE_DISABLED' in msg:
                print('  izin project belum aktif, menunggu 20 detik...'); time.sleep(20)
                req=urllib.request.Request(url, data=json.dumps(body).encode() if body is not None else None, headers=h, method=method)
                continue
            break
    else:
        msg='izin project belum aktif setelah 4 menit'
    if True:
        if quiet: return {'__error': msg}
        raise SystemExit(f'GAGAL {method} {url}\n{msg}')
def wait(op, base):
    while not op.get('done'):
        time.sleep(3); op=call('GET', base+op['name'])
    if 'error' in op: raise SystemExit('GAGAL: '+json.dumps(op['error']))
    return op
FB='https://firebase.googleapis.com/v1beta1/'
print('== Menyambungkan ke Firebase ==')
for i in range(12):
    r=call('POST', FB+f'projects/{P}:addFirebase', {}, quiet=True)
    if '__error' not in r: wait(r, FB); break
    if 'ALREADY_EXISTS' in r['__error'] or 'already' in r['__error'].lower(): break
    print('  menunggu project siap...'); time.sleep(15)
else: raise SystemExit('GAGAL addFirebase: '+r['__error'])
print('== Membuat database Firestore (Jakarta) ==')
FS=f'https://firestore.googleapis.com/v1/projects/{P}/databases'
have=call('GET', FS, quiet=True)
if not any(d.get('name','').endswith('/(default)') for d in have.get('databases',[])):
    for i in range(12):
        r=call('POST', FS+'?databaseId=(default)', {'locationId':'asia-southeast2','type':'FIRESTORE_NATIVE'}, quiet=True)
        if '__error' not in r:
            wait(r, 'https://firestore.googleapis.com/v1/'); break
        if 'ALREADY_EXISTS' in r['__error']: break
        print('  menunggu project siap...'); time.sleep(15)
    else: raise SystemExit('GAGAL membuat Firestore: '+r['__error'])
print('== Mendaftarkan web app ==')
apps=call('GET', FB+f'projects/{P}/webApps').get('apps',[])
if not apps:
    wait(call('POST', FB+f'projects/{P}/webApps', {'displayName':'Digimap '+os.environ['KODE']}), FB)
    apps=call('GET', FB+f'projects/{P}/webApps')['apps']
app=apps[0]
cfg=call('GET', FB+app['name']+'/config')
print('== Memasang Firestore rules ==')
src=open('/tmp/firestore.rules').read()
rs=call('POST', f'https://firebaserules.googleapis.com/v1/projects/{P}/rulesets', {'source':{'files':[{'name':'firestore.rules','content':src}]}})
rel={'name':f'projects/{P}/releases/cloud.firestore','rulesetName':rs['name']}
r=call('POST', f'https://firebaserules.googleapis.com/v1/projects/{P}/releases', rel, quiet=True)
if '__error' in r:
    if 'ALREADY_EXISTS' not in r['__error']: raise SystemExit('GAGAL memasang rules: '+r['__error'])
    call('PATCH', f'https://firebaserules.googleapis.com/v1/projects/{P}/releases/cloud.firestore', {'release':rel})
print('== Mengaktifkan login Email/Password ==')
IT=f'https://identitytoolkit.googleapis.com/admin/v2/projects/{P}/config'
r=call('PATCH', IT+'?updateMask=signIn.email.enabled,signIn.email.passwordRequired,authorizedDomains',
       {'signIn':{'email':{'enabled':True,'passwordRequired':True}},'authorizedDomains':['localhost',P+'.firebaseapp.com',P+'.web.app','digidashboard.github.io']}, quiet=True)
if '__error' in r:
    call('POST', f'https://identitytoolkit.googleapis.com/v2/projects/{P}/identityPlatform:initializeAuth', {}, quiet=True)
    r=call('PATCH', IT+'?updateMask=signIn.email.enabled,signIn.email.passwordRequired', {'signIn':{'email':{'enabled':True,'passwordRequired':True}}}, quiet=True)
if '__error' in r:
    print('\n!! Login Email/Password belum bisa dinyalakan otomatis.')
    print(f'   Buka https://console.firebase.google.com/project/{P}/authentication/providers')
    print('   klik "Get started" -> Email/Password -> Enable -> Save.')
    print('   Tekan Enter kalau sudah... ', end='', flush=True); open('/dev/tty').readline()
print('== Membuat akun admin ==')
email=os.environ['ADMIN_USER'].strip().lower()+'@digimap-m223.app'
for i in range(5):
    u=call('POST', 'https://identitytoolkit.googleapis.com/v1/accounts:signUp?key='+cfg['apiKey'],
           {'email':email,'password':os.environ['ADMIN_PASS'],'returnSecureToken':True}, auth=False, quiet=True)
    if '__error' not in u: break
    if 'EMAIL_EXISTS' in u['__error']:
        u=call('POST', 'https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key='+cfg['apiKey'],
               {'email':email,'password':os.environ['ADMIN_PASS'],'returnSecureToken':True}, auth=False, quiet=True)
        if '__error' not in u: break
        raise SystemExit('Username sudah ada dengan password lain. Pakai password yang sama, atau username lain.')
    time.sleep(5)
else: raise SystemExit('GAGAL membuat akun admin: '+u['__error'])
name=os.environ['ADMIN_NAME'].strip() or 'Admin'
key=name.lower().replace('/','_')
now=str(int(time.time()*1000))
call('PATCH', f'https://firestore.googleapis.com/v1/projects/{P}/databases/(default)/documents/users/'+u['localId'],
     {'fields':{'name':{'stringValue':name},'staffKey':{'stringValue':key},'username':{'stringValue':os.environ['ADMIN_USER'].strip().lower()},'role':{'stringValue':'admin'},'createdAt':{'stringValue':now}}})
print('\n================ SELESAI ================')
print('Salin dan kirim ke Claude:\n')
print(json.dumps({'toko':os.environ['KODE'],'projectId':cfg.get('projectId'),'apiKey':cfg.get('apiKey'),'authDomain':cfg.get('authDomain'),'storageBucket':cfg.get('storageBucket',''),'messagingSenderId':cfg.get('messagingSenderId'),'appId':cfg.get('appId')}, indent=1))
PY
