#!/usr/bin/env bash
# Install the systemd timers that run make/refresh-on-server.sh on this server, on the schedules
# GitHub used to run (UTC): nightly (Mon-Sat 01:17) the core, weekly (Sun 01:17) the core + the
# registers, monthly (the 3rd, 05:17) public spending + Sodra. Runs that meet wait for each other.
# Run once, as root, from the refresh's own clone (NOT the deployment's checkout):
#     git clone https://github.com/AtomGraph/LTLOD.git /srv/ltlod-refresh
#     install -m 600 /dev/null /etc/ltlod-refresh.env     # then add GH_TOKEN=… and HARVEST_KEY=…
#     sudo /srv/ltlod-refresh/make/install-refresh-timer.sh
# Then: `systemctl list-timers 'ltlod-refresh*'`, `journalctl -u 'ltlod-refresh@*'` for the log,
# `systemctl start ltlod-refresh@weekly` to run one now. Re-running replaces the units.
set -euo pipefail

dir="$(cd "$(dirname "$0")/.." && pwd)"
conf="${REFRESH_CONF:-/etc/ltlod-refresh.env}"
[ "$(id -u)" = 0 ] || { echo "ERROR: run as root (systemd units)" >&2; exit 1; }
[ ! -f "$dir/.env" ] || { echo "ERROR: $dir has a .env - use a dedicated clone, not the deployment's checkout" >&2; exit 1; }
[ -f "$conf" ] || { echo "ERROR: no $conf - create it (mode 600) with GH_TOKEN=… and HARVEST_KEY=…" >&2; exit 1; }
[ "$(stat -c %a "$conf")" = 600 ] || { echo "ERROR: $conf must be mode 600 (it holds tokens)" >&2; exit 1; }
grep -q '^GH_TOKEN=.' "$conf" || { echo "ERROR: $conf has no GH_TOKEN" >&2; exit 1; }

docker build -q -t ltlod-refresh:local "$dir/make/refresh" >/dev/null
echo "built ltlod-refresh:local"

cat > /etc/systemd/system/ltlod-refresh@.service <<EOF
[Unit]
Description=LTLOD data refresh (%i)
After=docker.service network-online.target
Requires=docker.service
Wants=network-online.target

[Service]
Type=oneshot
WorkingDirectory=$dir
Environment=REFRESH_CONF=$conf
ExecStart=$dir/make/refresh-on-server.sh %i
TimeoutStartSec=18h
Nice=10
IOSchedulingClass=best-effort
IOSchedulingPriority=7
EOF

timer() { # <schedule> <OnCalendar> <description>
    cat > "/etc/systemd/system/ltlod-refresh-$1.timer" <<EOF
[Unit]
Description=LTLOD data refresh: $3

[Timer]
OnCalendar=$2
Unit=ltlod-refresh@$1.service
Persistent=true

[Install]
WantedBy=timers.target
EOF
}
timer nightly 'Mon..Sat *-*-* 01:17:00 UTC' 'the Seimas/officials core (Mon-Sat)'
timer weekly  'Sun *-*-* 01:17:00 UTC'      'the core + registers (Sunday)'
timer monthly '*-*-03 05:17:00 UTC'         'public spending + Sodra (the 3rd)'

systemctl daemon-reload
systemctl enable --now ltlod-refresh-nightly.timer ltlod-refresh-weekly.timer ltlod-refresh-monthly.timer
systemctl list-timers 'ltlod-refresh*' --no-pager
