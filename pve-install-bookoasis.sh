#!/usr/bin/env bash

# ============================================================================
#  BookOasis - Proxmox VE LXC Installer (personal script)
#  App repo: https://github.com/leeyj/BookOasis_stable
#
#  Run on the Proxmox HOST: creates an LXC (Debian 12) and installs inside it.
#    bash -c "$(curl -fsSL https://jks8516.github.io/pve-scripts/pve-install-bookoasis.sh)"
#  Interactive setup first (whiptail dialogs, like community-scripts.org options):
#    ASK=1 bash -c "$(curl -fsSL https://jks8516.github.io/pve-scripts/pve-install-bookoasis.sh)"
#  Run INSIDE an existing LXC (install only):
#    bash pve-install-bookoasis.sh --inside
#
#  Tunables via environment variables:
#    CTID=101                # desired VMID (default: next free, auto)
#    STORAGE=local-lvm       # rootfs storage (default: auto-detected via pvesm)
#    BRIDGE=vmbr0            # network bridge
#    CT_CORES=2              # CPU cores (default 2)
#    CT_MEMORY=2048          # memory MB (default 2048)
#    CT_DISK=8               # disk GB (default 8)
#    ASK=1                   # interactive whiptail setup before install
#    PASSWORD=xxxx           # container root password (default: random)
#    BOOKS_PATH=/mnt/books   # bind-mount host books dir into CT at /data/books (ro)
#    WITH_REDIS=1            # install Redis cache (default 1, 0 = skip)
#    SCRIPT_URL=...          # URL used to fetch this script into the container
# ============================================================================

# Default: served by GitHub Pages (same URL the copy-page uses)
SCRIPT_URL="${SCRIPT_URL:-https://jks8516.github.io/pve-scripts/pve-install-bookoasis.sh}"

# ----------------------- globals --------------------------------------------
APP_DIR="/opt/bookoasis"
APP_USER="bookoasis"
APP_PORT=5930
REPO_URL="https://github.com/leeyj/BookOasis_stable.git"
CT_PASS="${PASSWORD:-$(openssl rand -base64 12 2>/dev/null || echo ChangeMe123!)}"
CTID="${CTID:-}"
STORAGE="${STORAGE:-}"
BRIDGE="${BRIDGE:-vmbr0}"
TEMPLATE_BASE="${TEMPLATE_BASE:-debian-12-standard}"
BOOKS_PATH="${BOOKS_PATH:-}"
WITH_REDIS="${WITH_REDIS:-1}"
RUN_INSIDE=0
RUN_CONFIG=0
for a in "$@"; do
    [[ "$a" == "--inside" ]] && RUN_INSIDE=1
    [[ "$a" == "--config" ]] && RUN_CONFIG=1
done
[[ "${ASK:-0}" == "1" ]] && RUN_CONFIG=1

msg_info()  { echo -e "\e[1;34mTASK: $1\e[0m\n"; }
msg_ok()    { echo -e "\e[32m_COMPLETED: $1\e[0m\n"; }
msg_error() { echo -e "\e[1;31mERROR: $1\e[0m\n" >&2; exit 1; }

var_nextid() {
    while true; do
        CTID=$(( (RANDOM % 9000) + 200 ))
        [ ! -f "/etc/pve/lxc/${CTID}.conf" ] && break
    done
}

# Pick a storage that can hold container rootfs (rootdir content).
# Prefers thin/LVM/ZFS over plain directory storage, but 'local' works too.
detect_storage() {
    local s
    s=$(pvesm status -content rootdir 2>/dev/null | awk 'NR>1 && $3=="active" && $1!="local" {print $1}' | head -1)
    [ -z "$s" ] && s=$(pvesm status -content rootdir 2>/dev/null | awk 'NR>1 && $3=="active" {print $1}' | head -1)
    [ -n "$s" ] || msg_error "No active storage with 'Container rootdir' content found (check 'pvesm status')."
    STORAGE="$s"
}

# Interactive setup, like community-scripts.org "Advanced" options.
# Uses whiptail dialogs when available (shipped with Proxmox), plain prompts otherwise.
ask_config() {
    local tmp sel
    tmp=$(mktemp)

    # VMID
    local nextid=""
    if [ -z "$CTID" ]; then
        var_nextid; nextid="$CTID"; CTID=""
    fi
    if command -v whiptail >/dev/null 2>&1; then
        CTID=$(whiptail --inputbox "Container VMID" 10 60 "${nextid:-$CTID}" 3>&1 1>&2 2>&3) || exit 0
    else
        read -e -p "Container VMID [${nextid:-$CTID}]: " CTID
        CTID="${CTID:-${nextid:-$CTID}}"
    fi
    [ -z "$CTID" ] && msg_error "VMID is required."

    # Storage
    detect_storage
    local def_storage="$STORAGE"
    if command -v whiptail >/dev/null 2>&1; then
        local opts=()
        while read -r s; do opts+=("$s" ""); done < <(pvesm status -content rootdir 2>/dev/null | awk 'NR>1 && $3=="active" {print $1}')
        if [ ${#opts[@]} -gt 0 ]; then
            sel=$(whiptail --menu "Rootfs storage" 15 60 7 "${opts[@]}" 3>&1 1>&2 2>&3) || exit 0
            [ -n "$sel" ] && STORAGE="$sel"
        else
            STORAGE="$def_storage"
        fi
    else
        read -e -p "Rootfs storage [${def_storage}]: " sel
        STORAGE="${sel:-$def_storage}"
    fi

    # Bridge
    local def_bridge="$BRIDGE"
    local bridges
    bridges=$(ls -d /sys/class/net/vmbr* 2>/dev/null | xargs -r -n1 basename)
    if command -v whiptail >/dev/null 2>&1 && [ -n "$bridges" ]; then
        local bopts=()
        while read -r b; do bopts+=("$b" ""); done <<< "$bridges"
        sel=$(whiptail --menu "Network bridge" 15 60 7 "${bopts[@]}" 3>&1 1>&2 2>&3) || exit 0
        [ -n "$sel" ] && BRIDGE="$sel"
    else
        read -e -p "Network bridge [${def_bridge}]: " sel
        BRIDGE="${sel:-$def_bridge}"
    fi

    # Resources
    if command -v whiptail >/dev/null 2>&1; then
        CT_CORES=$(whiptail --inputbox "CPU cores" 10 60 "${CT_CORES:-2}" 3>&1 1>&2 2>&3) || exit 0
        CT_MEMORY=$(whiptail --inputbox "Memory (MB)" 10 60 "${CT_MEMORY:-2048}" 3>&1 1>&2 2>&3) || exit 0
        CT_DISK=$(whiptail --inputbox "Disk size (GB)" 10 60 "${CT_DISK:-8}" 3>&1 1>&2 2>&3) || exit 0
    else
        read -e -p "CPU cores [${CT_CORES:-2}]: " sel;      CT_CORES="${sel:-${CT_CORES:-2}}"
        read -e -p "Memory MB [${CT_MEMORY:-2048}]: " sel;  CT_MEMORY="${sel:-${CT_MEMORY:-2048}}"
        read -e -p "Disk GB [${CT_DISK:-8}]: " sel;         CT_DISK="${sel:-${CT_DISK:-8}}"
    fi

    # Books path (optional)
    if command -v whiptail >/dev/null 2>&1; then
        sel=$(whiptail --inputbox "Host books folder to mount at /data/books (empty = skip)" 10 70 "${BOOKS_PATH}" 3>&1 1>&2 2>&3) || exit 0
        BOOKS_PATH="$sel"
    else
        read -e -p "Host books folder to mount (empty = skip) [${BOOKS_PATH}]: " sel
        BOOKS_PATH="$sel"
    fi

    # Redis
    local redis_def="ON"
    [ "$WITH_REDIS" = "0" ] && redis_def="OFF"
    if command -v whiptail >/dev/null 2>&1; then
        whiptail --yesno "Install Redis (recommended cache)?" --yes-button "Yes" --no-button "No" 10 60 || WITH_REDIS=0
    else
        read -e -p "Install Redis? [Y/n]: " sel
        [[ "$sel" =~ ^[Nn] ]] && WITH_REDIS=0
    fi

    rm -f "$tmp"
    echo
    echo "  VMID=${CTID} STORAGE=${STORAGE} BRIDGE=${BRIDGE} CORES=${CT_CORES:-2} MEMORY=${CT_MEMORY:-2048} DISK=${CT_DISK:-8}"
    echo "  BOOKS_PATH=${BOOKS_PATH:-<none>} REDIS=${WITH_REDIS}"
    echo
}

# ============================================================================
#  Step 1 (host): create the LXC, then run this script inside it
# ============================================================================
create_container() {
    command -v pct >/dev/null 2>&1 || msg_error "pct not found - run this on the Proxmox host."
    [ -z "$CTID" ] && var_nextid
    [ -z "$STORAGE" ] && detect_storage

    msg_info "Download Debian container template"
    TEMPLATE=""
    # 1st try: pveam index (works with the community repository)
    pveam update >/dev/null 2>&1 || true
    TEMPLATE=$(pveam available --section system 2>/dev/null | awk '{print $2}' | grep -m 1 "^${TEMPLATE_BASE}\.")
    # Fallback: fetch directly from download.proxmox.com (enterprise repos / broken index)
    if [ -z "$TEMPLATE" ]; then
        msg_info "pveam index has no ${TEMPLATE_BASE} - falling back to download.proxmox.com"
        TEMPLATE=$(curl -fsSL "https://download.proxmox.com/images/system/" \
            | grep -oE "${TEMPLATE_BASE}[0-9._-]*_amd64\.tar\.zst" | sort -V | tail -1)
    fi
    [ -n "$TEMPLATE" ] || msg_error "Could not find a ${TEMPLATE_BASE} template (pveam and download.proxmox.com both failed)."
    # Ensure the template file exists in the local vztmpl cache
    VZTMPL_DIR="/var/lib/vz/template/cache"
    if [ ! -f "${VZTMPL_DIR}/${TEMPLATE}" ]; then
        mkdir -p "$VZTMPL_DIR"
        curl -fsSL "https://download.proxmox.com/images/system/${TEMPLATE}" \
            -o "${VZTMPL_DIR}/${TEMPLATE}" \
            || msg_error "Failed to download template: $TEMPLATE"
    fi
    msg_ok "Template ready: ${TEMPLATE}"

    msg_info "Create container (VMID: ${CTID})"
    pct create "$CTID" "local:vztmpl/${TEMPLATE}" \
        --unprivileged 1 \
        --cores "${CT_CORES:-2}" \
        --memory "${CT_MEMORY:-2048}" \
        --swap 512 \
        --rootfs "${STORAGE}:${CT_DISK:-8}" \
        --net0 name=eth0,bridge=${BRIDGE},ip=dhcp \
        --onboot 1 \
        --hostname bookoasis \
        --password "$CT_PASS" >/dev/null \
        || msg_error "pct create failed (VMID ${CTID} on storage ${STORAGE})."
    if [ -n "$BOOKS_PATH" ]; then
        [ -d "$BOOKS_PATH" ] || msg_error "BOOKS_PATH does not exist: $BOOKS_PATH"
        pct set "$CTID" -mp0 "${BOOKS_PATH},mp=/data/books,ro=1"
    fi
    pct start "$CTID" || msg_error "pct start failed for VMID ${CTID}."
    echo -e "\e[33mContainer root password: ${CT_PASS}\e[0m"
    msg_ok "Container created"

    msg_info "Run installer inside the container"
    sleep 5
    if [ -f "$0" ]; then
        pct push "$CTID" "$0" "/root/pve-install-bookoasis.sh" \
            || msg_error "pct push failed (is VMID ${CTID} running?)."
    else
        [ -n "$SCRIPT_URL" ] || msg_error "When run via curl, set SCRIPT_URL."
        curl -fsSL "$SCRIPT_URL" -o /tmp/pve-install-bookoasis.sh \
            || msg_error "Failed to download SCRIPT_URL: $SCRIPT_URL"
        pct push "$CTID" /tmp/pve-install-bookoasis.sh "/root/pve-install-bookoasis.sh" \
            || msg_error "pct push failed (is VMID ${CTID} running?)."
    fi
    pct exec "$CTID" -- bash /root/pve-install-bookoasis.sh --inside \
        || msg_error "Install inside the container failed. Check: pct exec ${CTID} -- bash"
    msg_ok "Install inside container finished"

    IP=$(pct exec "$CTID" -- hostname -I | awk '{print $1}')
    echo -e "\e[1;32m"
    echo "  BookOasis installed successfully!"
    echo "  VMID:     ${CTID}"
    echo "  URL:      http://${IP}:${APP_PORT}"
    echo "  Login:    admin / admin   (change the password after first login)"
    echo -e "\e[0m"
}

# ============================================================================
#  Step 2 (inside the container): actual installation
# ============================================================================
install_inside() {
    [ "$(id -u)" -eq 0 ] || msg_error "Run as root."

    export DEBIAN_FRONTEND=noninteractive

    msg_info "Install required packages"
    apt-get update -qq
    apt-get install -yqq git curl python3 python3-venv python3-pip \
        libxml2-dev libxslt1-dev libjpeg-dev zlib1g-dev \
        ca-certificates sudo openssl >/dev/null 2>&1
    msg_ok "Packages installed"

    if [ "$WITH_REDIS" = "1" ]; then
        msg_info "Install Redis (progress cache, optional feature)"
        apt-get install -yqq redis-server >/dev/null 2>&1
        systemctl enable --now redis-server >/dev/null 2>&1
        msg_ok "Redis installed"
    fi

    msg_info "Create service user"
    id -u "$APP_USER" &>/dev/null || useradd -M -d "$APP_DIR" -s /bin/bash "$APP_USER"
    mkdir -p "$APP_DIR"
    chown "$APP_USER:$APP_USER" "$APP_DIR"
    msg_ok "Service user created"

    msg_info "Clone BookOasis source"
    if [ -d "$APP_DIR/.git" ]; then
        sudo -u "$APP_USER" git -C "$APP_DIR" pull --ff-only
    else
        # Clone into a temp dir and merge (useradd may have left skeleton dotfiles in APP_DIR)
        mkdir -p "${APP_DIR}.clone"
        chown "$APP_USER:$APP_USER" "${APP_DIR}.clone"
        sudo -u "$APP_USER" git clone --depth 1 "$REPO_URL" "${APP_DIR}.clone" \
            || msg_error "git clone failed: $REPO_URL"
        ( shopt -s dotglob nullglob; mv -f "${APP_DIR}.clone"/* "$APP_DIR"/ )
        rmdir "${APP_DIR}.clone" 2>/dev/null || rm -rf "${APP_DIR}.clone"
        chown -R "$APP_USER:$APP_USER" "$APP_DIR"
    fi
    msg_ok "Source cloned"

    msg_info "Create Python venv and install dependencies (takes a while, onnxruntime)"
    sudo -u "$APP_USER" python3 -m venv "$APP_DIR/venv"
    sudo -u "$APP_USER" "$APP_DIR/venv/bin/pip" install --upgrade pip >/dev/null
    sudo -u "$APP_USER" "$APP_DIR/venv/bin/pip" install -r "$APP_DIR/requirements.txt" \
        || msg_error "pip install failed - see output above."
    msg_ok "Dependencies installed"

    msg_info "Create .env configuration"
    if [ ! -f "$APP_DIR/.env" ]; then
        sudo -u "$APP_USER" cp "$APP_DIR/.env.example" "$APP_DIR/.env"
        SECRET=$(openssl rand -hex 32)
        sed -i "s|^SECRET_KEY=.*|SECRET_KEY=${SECRET}|" "$APP_DIR/.env"
        sed -i "s|^#TZ=.*|TZ=Asia/Seoul|" "$APP_DIR/.env"
        if [ "$WITH_REDIS" = "1" ]; then
            sed -i "s|^REDIS_URL=.*|REDIS_URL=redis://127.0.0.1:6379/9|" "$APP_DIR/.env"
        else
            sed -i "s|^REDIS_URL=.*|#REDIS_URL=|" "$APP_DIR/.env"
        fi
    fi
    msg_ok ".env configuration created"

    msg_info "Create systemd service"
    cat > /etc/systemd/system/bookoasis.service <<EOF
[Unit]
Description=BookOasis Media Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${APP_USER}
WorkingDirectory=${APP_DIR}
ExecStart=${APP_DIR}/venv/bin/python core.py
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable --now bookoasis.service
    msg_ok "Systemd service created and started"

    local ip
    ip=$(hostname -I | awk '{print $1}')
    echo -e "\e[1;32m"
    echo "  BookOasis installed successfully!"
    echo "  URL:      http://${ip}:${APP_PORT}"
    echo "  Login:    admin / admin   (change the password after first login)"
    echo "  Config:   ${APP_DIR}/.env  (add book paths in the web UI)"
    echo "  Service:  systemctl {status|restart} bookoasis"
    echo -e "\e[0m"
}

# ----------------------- dispatch --------------------------------------------
if [ "$RUN_INSIDE" = "1" ]; then
    install_inside
else
    # --config (or ASK=1): interactive setup like community-scripts.org
    if [ "$RUN_CONFIG" = "1" ]; then
        [ -t 0 ] || msg_error "--config needs a terminal (or pass CTID=, STORAGE=, ... as env vars)."
        ask_config
    fi
    create_container
fi
