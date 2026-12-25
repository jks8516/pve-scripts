#!/usr/bin/env bash

# ============================================================================
#  bookkor-dl - Bookkor (bookkor.com) novel downloader installer
#
#  Run INSIDE an LXC (e.g. the komga-enhanced container) that can write to a
#  library folder mounted from the host:
#    curl -fsSL https://jks8516.github.io/pve-scripts/pve-install-bookkor-dl.sh | bash
#
#  Tunables via environment variables:
#    LIB_ROOT=/media/bookkor   # output folder (must be visible to Komga/BookOasis)
#    TIMER_ON="06:00"          # daily run time (systemd timer)
#    SCRIPT_BASE=...           # base URL for bookkor_dl.py (default: GitHub Pages)
#
#  After install:
#    1) put Bookkor novel URLs into /opt/bookkor-dl/seeds.txt (one per line)
#    2) test:  python3 /opt/bookkor-dl/bookkor_dl.py --dry-run
#    3) run:   systemctl start bookkor-dl     (timer runs daily at $TIMER_ON)
# ============================================================================

set -u

SCRIPT_BASE="${SCRIPT_BASE:-https://jks8516.github.io/pve-scripts}"
LIB_ROOT="${LIB_ROOT:-/media/bookkor}"
TIMER_ON="${TIMER_ON:-06:00}"
APP_DIR="/opt/bookkor-dl"

msg_info()  { echo -e "\e[1;34mTASK: $1\e[0m\n"; }
msg_ok()    { echo -e "\e[32m_COMPLETED: $1\e[0m\n"; }
msg_error() { echo -e "\e[1;31mERROR: $1\e[0m\n" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || msg_error "Run as root (inside the container)."

msg_info "Install python3"
if ! command -v python3 >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -yqq python3 >/dev/null 2>&1 || msg_error "apt install python3 failed."
fi
msg_ok "python3 ready: $(python3 --version 2>&1)"

msg_info "Download bookkor_dl.py"
mkdir -p "$APP_DIR"
curl -fsSL "${SCRIPT_BASE}/bookkor-dl/bookkor_dl.py" -o "${APP_DIR}/bookkor_dl.py" \
    || msg_error "Failed to download ${SCRIPT_BASE}/bookkor-dl/bookkor_dl.py"
chmod 644 "${APP_DIR}/bookkor_dl.py"
msg_ok "Script installed: ${APP_DIR}/bookkor_dl.py"

if [ ! -f "${APP_DIR}/config.json" ]; then
    msg_info "Create default config"
    cat > "${APP_DIR}/config.json" <<EOF
{
  "library_root": "${LIB_ROOT}",
  "cookie": "",
  "host": "",
  "make_txt": true,
  "komga_url": "http://127.0.0.1:25600",
  "komga_api_key": "",
  "komga_library_id": ""
}
EOF
    msg_ok "Config created: ${APP_DIR}/config.json"
else
    msg_ok "Config already exists (kept): ${APP_DIR}/config.json"
fi

if [ ! -f "${APP_DIR}/seeds.txt" ]; then
    cat > "${APP_DIR}/seeds.txt" <<'EOF'
# Bookkor novel URLs, one per line. Example:
# https://027.bookkor.com/하녀
EOF
fi

msg_info "Install systemd service + timer (daily ${TIMER_ON})"
cat > /etc/systemd/system/bookkor-dl.service <<EOF
[Unit]
Description=bookkor-dl - Bookkor novel downloader

[Service]
Type=oneshot
ExecStart=/usr/bin/python3 ${APP_DIR}/bookkor_dl.py --config ${APP_DIR}/config.json
EOF

HOUR="${TIMER_ON%%:*}"
MIN="${TIMER_ON##*:}"
cat > /etc/systemd/system/bookkor-dl.timer <<EOF
[Unit]
Description=Run bookkor-dl daily

[Timer]
OnCalendar=*-*-* ${HOUR#0}:${MIN#0}
OnBootSec=10min
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now bookkor-dl.timer >/dev/null 2>&1 || msg_error "Failed to enable bookkor-dl.timer"
msg_ok "Timer active"

echo -e "\e[1;32m"
echo "  bookkor-dl installed successfully!"
echo "  1) Edit seeds:   ${APP_DIR}/seeds.txt   (Bookkor novel URLs)"
echo "  2) Try a run:    python3 ${APP_DIR}/bookkor_dl.py --dry-run"
echo "  3) Output goes to: ${LIB_ROOT}/<novel title>/NNNN_<episode>.epub"
echo "  4) Logs:         journalctl -u bookkor-dl.service -n 50"
echo -e "\e[0m"
