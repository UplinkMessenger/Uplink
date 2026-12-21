// Install only the badge generator. No app, Caddy or release changes.
import { copyFileSync, mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { openBox, loadEnv, tarball } from './lib/box.mjs';
import { badges } from './ci/website_badges.mjs';

const dir = mkdtempSync(join(tmpdir(), 'uplink-badges-'));
const box = openBox(loadEnv());
try {
  copyFileSync(new URL('../apps/website/ci_badges.py', import.meta.url), join(dir, 'ci_badges.py'));
  writeFileSync(join(dir, 'badges.json'), JSON.stringify(badges));
  writeFileSync(join(dir, 'uplink-badges.service'), `[Unit]
Description=Refresh Uplink website CI badges
After=network-online.target
[Service]
Type=oneshot
User=uplink-badges
StateDirectory=uplink-badges
StateDirectoryMode=0755
ExecStart=/usr/bin/python3 -B /opt/uplink-badges/ci_badges.py /var/lib/uplink-badges
TimeoutStartSec=5min
ProtectSystem=strict
ProtectHome=yes
NoNewPrivileges=yes
PrivateTmp=yes
`);
  writeFileSync(join(dir, 'uplink-badges.timer'), `[Unit]
Description=Check which Uplink CI badges need refreshing
[Timer]
OnBootSec=1min
OnUnitActiveSec=1min
AccuracySec=5s
[Install]
WantedBy=timers.target
`);
  box.logIn();
  const result = box.exec(`set -eu
cd /opt
id uplink-badges >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin uplink-badges
install -d -m 755 uplink-badges
tar xzf - --no-same-owner -C uplink-badges
chmod 755 uplink-badges
chmod 644 uplink-badges/badges.json uplink-badges/ci_badges.py
install -m 644 uplink-badges/uplink-badges.timer uplink-badges/uplink-badges.service /etc/systemd/system/
systemctl daemon-reload
systemctl start uplink-badges.service
test "$(find /var/lib/uplink-badges/public -name '*.svg' | wc -l)" -eq ${Object.keys(badges).length}
ln -sfnT /var/lib/uplink-badges/public /opt/ghost-sms-site/ci-badges
systemctl enable --now uplink-badges.timer
systemctl is-active uplink-badges.timer`, { input: tarball(dir) });
  if (result.status !== 0) throw Error('Badge installation failed');
} finally {
  box.close();
  rmSync(dir, { recursive: true, force: true });
}
