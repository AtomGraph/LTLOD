#!/usr/bin/env bash
# Install the systemd timer that runs make/update-data.sh on this server every hour (with a random
# delay of up to 10 min, so it does not hit GitHub on the hour). Run once, as root, from the
# deployment's checkout:
#     sudo make/install-update-timer.sh
# Then: `systemctl list-timers ltlod-update-data`, `journalctl -u ltlod-update-data` for the log,
# `systemctl start ltlod-update-data` to update right away. Re-running replaces the units.
set -euo pipefail

dir="$(cd "$(dirname "$0")/.." && pwd)"
[ -f "$dir/.env" ] || { echo "ERROR: $dir has no .env - run this from the deployment's checkout" >&2; exit 1; }
[ "$(id -u)" = 0 ] || { echo "ERROR: run as root (systemd units)" >&2; exit 1; }

cat > /etc/systemd/system/ltlod-update-data.service <<EOF
[Unit]
Description=Load the latest LTLOD data release into the deployment
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
WorkingDirectory=$dir
ExecStart=$dir/make/update-data.sh
TimeoutStartSec=3h
EOF

cat > /etc/systemd/system/ltlod-update-data.timer <<'EOF'
[Unit]
Description=Check hourly for a new LTLOD data release

[Timer]
OnCalendar=hourly
RandomizedDelaySec=10min
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now ltlod-update-data.timer
systemctl list-timers ltlod-update-data.timer --no-pager
