// Install only the public worker and its service unit. The master key stays on
// the deployment host. Never package local rosters, generated keys or fixtures.
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { loadEnv, openBox } from '../lib/box.mjs';

const source = (file) => readFileSync(fileURLToPath(new URL(file, import.meta.url)));
const site = source('deploy-site.mjs').toString();
const route = site.match(/\t@uplinkbots path [\s\S]*?\n\t\}/)?.[0];
if (!route || !route.includes('127.0.0.1:18804')) throw new Error('Missing service route');
const encoded = (file) => source('../../services/bots/' + file).toString('base64');
const script = String.raw`set -euo pipefail
umask 077
exec 9>/run/lock/uplink-bots.lock
flock -n 9
test "$(id -u)" = 0
systemctl is-active --quiet caddy
systemctl is-active --quiet ghost-relay
/usr/bin/python3 -IB -c 'import cryptography, sqlite3'
conf=/etc/caddy/Caddyfile
unit=/etc/systemd/system/uplink-bots.service
app=/opt/uplink-bots/hosted.py
work=$(mktemp -d /var/backups/uplink-bots.XXXXXXXX)
cp -p "$conf" "$work/Caddyfile"
test ! -f "$unit" || cp -p "$unit" "$work/old.service"
test ! -f "$app" || cp -p "$app" "$work/old.py"
echo '${encoded('hosted.py')}' | base64 -d > "$work/hosted.py"
echo '${encoded('uplink-bots.service')}' | base64 -d > "$work/uplink-bots.service"
cat > "$work/route" <<'ROUTE'
${route}
ROUTE
cd "$work"
/usr/bin/python3 -IB - <<'PY'
from pathlib import Path
import runpy
runpy.run_path("hosted.py")
conf=Path("Caddyfile").read_text()
route=Path("route").read_text()
header="deepspaceshipping.co, sea.deepspaceshipping.co {\n"
assert conf.count(header)==1
if route not in conf:
    assert '/bots/v1/' not in conf and '18804' not in conf
    start=conf.index(header)+len(header)
    at=conf.index("\t@vpnnode path ",start)
    assert at<conf.index("\n}",start)
    conf=conf[:at]+route+conf[at:]
Path("next").write_text(conf)
PY
caddy validate --adapter caddyfile --config "$work/next" >"$work/validation.log" 2>&1 || { echo "Proxy validation failed. See $work/validation.log"; exit 1; }
systemd-analyze verify "$work/uplink-bots.service" > "$work/unit.log" 2>&1 || { echo "Unit validation failed. See $work/unit.log"; exit 1; }
if ! test -f "$unit" && ss -H -ltn 'sport = :18804' | grep -q .; then echo 'Port in use'; exit 1; fi
install -d -m 0700 /etc/uplink-bots
if ! test -f /etc/uplink-bots/store.key; then
  test ! -s /var/lib/uplink-bots/jobs.db
  openssl rand -out /etc/uplink-bots/store.key 32
fi
test "$(stat -c %s /etc/uplink-bots/store.key)" = 32
install -d -m 0755 /opt/uplink-bots
proxy=0
rollback() {
  echo "Rolling back bot rollout. Logs in $work"
  if [ "$proxy" = 1 ]; then cp -p "$work/Caddyfile" "$conf"; systemctl reload caddy || true; fi
  if test -f "$work/old.service" && test -f "$work/old.py"; then
    cp -p "$work/old.service" "$unit"; cp -p "$work/old.py" "$app"
    systemctl daemon-reload
    systemctl restart uplink-bots || true
  else
    systemctl disable --now uplink-bots || true
  fi
}
trap rollback ERR
install -m 0644 "$work/hosted.py" "$app"
install -m 0644 "$work/uplink-bots.service" "$unit"
systemctl daemon-reload
systemctl restart uplink-bots
curl -fsS --max-time 3 --retry 6 --retry-delay 1 --retry-connrefused http://127.0.0.1:18804/bots/v1/health
if ! cmp -s "$work/next" "$conf"; then
  cmp -s "$work/Caddyfile" "$conf"
  proxy=1
  install -m 0644 "$work/next" "$conf"
  systemctl reload caddy
fi
curl -fsS --max-time 7 --retry 2 --resolve deepspaceshipping.co:443:127.0.0.1 https://deepspaceshipping.co/bots/v1/health | grep -F 'uplink-bots'
systemctl is-active --quiet ghost-relay
systemctl enable uplink-bots
trap - ERR
echo "Bot service healthy. Rollback files in $work"
`;
if (process.argv.includes('--check')) {
  console.log('Worker, service unit and proxy route present');
} else {
  const box = openBox(loadEnv());
  box.logIn();
  const result = box.exec('bash -s', {input:script});
  process.exitCode = result.status ?? 1;
}
