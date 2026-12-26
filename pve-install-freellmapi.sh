#!/usr/bin/env bash

# ============================================================================
#  FreeLLMAPI - Proxmox VE LXC Installer (personal script)
#  App repo: https://github.com/tashfeenahmed/freellmapi
#  Runs the official Docker image (ghcr.io/tashfeenahmed/freellmapi) inside a
#  Debian 12 LXC: one OpenAI-compatible endpoint in front of free LLM tiers.
#
#  Run on the Proxmox HOST: creates an LXC and installs inside it.
#    bash -c "$(curl -fsSL https://jks8516.github.io/pve-scripts/pve-install-freellmapi.sh)"
#  Interactive setup first (whiptail dialogs):
#    ASK=1 bash -c "$(curl -fsSL https://jks8516.github.io/pve-scripts/pve-install-freellmapi.sh)"
#  Run INSIDE an existing LXC (install only):
#    bash pve-install-freellmapi.sh --inside
#
#  Tunables via environment variables:
#    CTID=                   # desired VMID (default: next free, auto)
#    STORAGE=                # rootfs storage (default: auto-detected via pvesm)
#    BRIDGE=vmbr0            # network bridge
#    CT_CORES=1              # CPU cores
#    CT_MEMORY=1024          # memory MB (Node app, ~40MB idle RSS)
#    CT_DISK=8               # disk GB
#    ASK=1                   # interactive whiptail setup before install
#    PASSWORD=xxxx           # container root password (default: random)
#    FLLM_PORT=3001          # web/API port published on the container
#    LAN_BIND=1              # 1 = publish on 0.0.0.0 (LAN), 0 = container-local only
#    SCRIPT_URL=...          # URL used to fetch this script into the container
# ============================================================================

# Default: served by GitHub Pages (same URL the copy-page uses)
SCRIPT_URL="${SCRIPT_URL:-https://jks8516.github.io/pve-scripts/pve-install-freellmapi.sh}"

# ----------------------- globals --------------------------------------------
APP_NAME="freellmapi"
IMAGE="ghcr.io/tashfeenahmed/freellmapi:latest"
APP_PORT="${FLLM_PORT:-3001}"
LAN_BIND="${LAN_BIND:-1}"
DATA_DIR="/opt/${APP_NAME}"
CT_PASS="${PASSWORD:-$(openssl rand -base64 12 2>/dev/null || echo ChangeMe123!)}"
CTID="${CTID:-}"
STORAGE="${STORAGE:-}"
BRIDGE="${BRIDGE:-vmbr0}"
TEMPLATE_BASE="${TEMPLATE_BASE:-debian-12-standard}"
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
detect_storage() {
    local s
    s=$(pvesm status -content rootdir 2>/dev/null | awk 'NR>1 && $3=="active" && $1!="local" {print $1}' | head -1)
    [ -z "$s" ] && s=$(pvesm status -content rootdir 2>/dev/null | awk 'NR>1 && $3=="active" {print $1}' | head -1)
    [ -n "$s" ] || msg_error "No active storage with 'Container rootdir' content found (check 'pvesm status')."
    STORAGE="$s"
}

# Interactive setup, like community-scripts.org "Advanced" options.
ask_config() {
    local sel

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

    # Resources (light app: Node + SQLite)
    if command -v whiptail >/dev/null 2>&1; then
        CT_CORES=$(whiptail --inputbox "CPU cores" 10 60 "${CT_CORES:-1}" 3>&1 1>&2 2>&3) || exit 0
        CT_MEMORY=$(whiptail --inputbox "Memory (MB)" 10 60 "${CT_MEMORY:-1024}" 3>&1 1>&2 2>&3) || exit 0
        CT_DISK=$(whiptail --inputbox "Disk size (GB)" 10 60 "${CT_DISK:-8}" 3>&1 1>&2 2>&3) || exit 0
    else
        read -e -p "CPU cores [${CT_CORES:-1}]: " sel;       CT_CORES="${sel:-${CT_CORES:-1}}"
        read -e -p "Memory MB [${CT_MEMORY:-1024}]: " sel;   CT_MEMORY="${sel:-${CT_MEMORY:-1024}}"
        read -e -p "Disk GB [${CT_DISK:-8}]: " sel;          CT_DISK="${sel:-${CT_DISK:-8}}"
    fi

    # Port
    if command -v whiptail >/dev/null 2>&1; then
        sel=$(whiptail --inputbox "FreeLLMAPI web/API port" 10 60 "${APP_PORT}" 3>&1 1>&2 2>&3) || exit 0
        APP_PORT="${sel:-$APP_PORT}"
    else
        read -e -p "FreeLLMAPI web/API port [${APP_PORT}]: " sel
        APP_PORT="${sel:-$APP_PORT}"
    fi

    # LAN binding
    if command -v whiptail >/dev/null 2>&1; then
        if whiptail --yesno "Publish the port on the LAN (0.0.0.0)?\nNo = reachable only from inside this container." 10 60 "$([[ "$LAN_BIND" == "1" ]] && echo yes || echo no)" 3>&1 1>&2 2>&3; then
            LAN_BIND=1
        else
            LAN_BIND=0
        fi
    fi

    echo
    echo "  VMID=${CTID} STORAGE=${STORAGE} BRIDGE=${BRIDGE} CORES=${CT_CORES:-1} MEMORY=${CT_MEMORY:-1024} DISK=${CT_DISK:-8}"
    echo "  PORT=${APP_PORT} LAN_BIND=${LAN_BIND}"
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
    pveam update >/dev/null 2>&1 || true
    TEMPLATE=$(pveam available --section system 2>/dev/null | awk '{print $2}' | grep -m 1 "^${TEMPLATE_BASE}\.")
    if [ -z "$TEMPLATE" ]; then
        msg_info "pveam index has no ${TEMPLATE_BASE} - falling back to download.proxmox.com"
        TEMPLATE=$(curl -fsSL "https://download.proxmox.com/images/system/" \
            | grep -oE "${TEMPLATE_BASE}[0-9._-]*_amd64\.tar\.zst" | sort -V | tail -1)
    fi
    [ -n "$TEMPLATE" ] || msg_error "Could not find a ${TEMPLATE_BASE} template (pveam and download.proxmox.com both failed)."
    VZTMPL_DIR="/var/lib/vz/template/cache"
    if [ ! -f "${VZTMPL_DIR}/${TEMPLATE}" ]; then
        mkdir -p "$VZTMPL_DIR"
        curl -fsSL "https://download.proxmox.com/images/system/${TEMPLATE}" \
            -o "${VZTMPL_DIR}/${TEMPLATE}" \
            || msg_error "Failed to download template: $TEMPLATE"
    fi
    msg_ok "Template ready: ${TEMPLATE}"

    msg_info "Create container (VMID: ${CTID})"
    # nesting=1 is required: this script runs Docker inside the LXC.
    pct create "$CTID" "local:vztmpl/${TEMPLATE}" \
        --unprivileged 1 \
        --features nesting=1 \
        --cores "${CT_CORES:-1}" \
        --memory "${CT_MEMORY:-1024}" \
        --swap 1024 \
        --rootfs "${STORAGE}:${CT_DISK:-8}" \
        --net0 name=eth0,bridge=${BRIDGE},ip=dhcp \
        --onboot 1 \
        --hostname freellmapi \
        --password "$CT_PASS" >/dev/null \
        || msg_error "pct create failed (VMID ${CTID} on storage ${STORAGE})."
    pct start "$CTID" || msg_error "pct start failed for VMID ${CTID}."
    echo -e "\e[33mContainer root password: ${CT_PASS}\e[0m"
    msg_ok "Container created"

    msg_info "Run installer inside the container"
    sleep 5
    if [ -f "$0" ]; then
        pct push "$CTID" "$0" "/root/pve-install-freellmapi.sh" \
            || msg_error "pct push failed (is VMID ${CTID} running?)."
    else
        [ -n "$SCRIPT_URL" ] || msg_error "When run via curl, set SCRIPT_URL."
        curl -fsSL "$SCRIPT_URL" -o /tmp/pve-install-freellmapi.sh \
            || msg_error "Failed to download SCRIPT_URL: $SCRIPT_URL"
        pct push "$CTID" /tmp/pve-install-freellmapi.sh "/root/pve-install-freellmapi.sh" \
            || msg_error "pct push failed (is VMID ${CTID} running?)."
    fi
    pct exec "$CTID" -- env FLLM_PORT="${APP_PORT}" LAN_BIND="${LAN_BIND}" \
        bash /root/pve-install-freellmapi.sh --inside \
        || msg_error "Install inside the container failed. Check: pct exec ${CTID} -- bash"
    msg_ok "Install inside container finished"

    IP=$(pct exec "$CTID" -- hostname -I | awk '{print $1}')
    # Grab the one-time first-run setup code from the container log (if any).
    SETUP_CODE=$(pct exec "$CTID" -- sh -c "docker logs freellmapi 2>&1 | grep -m1 -oE 'setup code: [A-Za-z0-9]+' | awk '{print \$3}'" 2>/dev/null)
    echo -e "\e[1;32m"
    echo "  FreeLLMAPI installed successfully!"
    echo "  VMID:      ${CTID}"
    echo "  URL:       http://${IP}:${APP_PORT}"
    echo "  API base:  http://${IP}:${APP_PORT}/v1"
    echo "  First run: open the URL and create the dashboard account."
    if [ -n "$SETUP_CODE" ]; then
        echo "  Setup code: ${SETUP_CODE}"
        echo "             enter it in the 'Setup code' field of the account form."
    elif [ "$LAN_BIND" = "1" ]; then
        echo "             if the form asks for a setup code, read it with:"
        echo "             pct exec ${CTID} -- docker logs freellmapi | grep 'setup code'"
    fi
    echo -e "\e[0m"
}

# ============================================================================
#  Step 2 (inside the container): install Docker and run the app container
# ============================================================================
install_inside() {
    [ "$(id -u)" -eq 0 ] || msg_error "Run as root."

    export DEBIAN_FRONTEND=noninteractive

    # Docker inside an LXC needs the cgroup mounts that nesting=1 provides.
    if ! grep -qs '^cgroup2 /sys/fs/cgroup' /proc/mounts && ! mount | grep -q 'cgroup'; then
        msg_error "No cgroup mounted - re-create this LXC with --features nesting=1 (the host mode of this script does it)."
    fi

    msg_info "Install required packages"
    apt-get update -qq
    apt-get install -yqq curl ca-certificates gnupg openssl >/dev/null 2>&1
    msg_ok "Packages installed"

    if ! command -v docker >/dev/null 2>&1; then
        msg_info "Install Docker"
        curl -fsSL https://get.docker.com | sh >/dev/null 2>&1 \
            || msg_error "Docker install failed - see https://get.docker.com output."
        systemctl enable --now docker >/dev/null 2>&1
        msg_ok "Docker installed"
    else
        msg_ok "Docker already installed"
    fi

    msg_info "Prepare data dir and encryption key"
    mkdir -p "${DATA_DIR}/data"
    # ENCRYPTION_KEY must never change after keys are stored (AES-256-GCM at rest).
    if [ ! -f "${DATA_DIR}/.env" ]; then
        umask 077
        printf 'ENCRYPTION_KEY=%s\n' "$(openssl rand -hex 32)" > "${DATA_DIR}/.env"
        msg_ok "Encryption key generated: ${DATA_DIR}/.env"
    else
        msg_ok "Keeping existing ${DATA_DIR}/.env"
    fi

    msg_info "Pull image ${IMAGE}"
    docker pull "$IMAGE" || msg_error "docker pull failed: $IMAGE"
    msg_ok "Image pulled"

    if docker inspect freellmapi >/dev/null 2>&1; then
        msg_info "Remove previous freellmapi container"
        docker rm -f freellmapi >/dev/null 2>&1
        msg_ok "Previous container removed"
    fi

    # Bind address inside the LXC: LAN_BIND=0 keeps the app container-local.
    HOST_BIND="127.0.0.1"
    [ "$LAN_BIND" = "1" ] && HOST_BIND="0.0.0.0"

    msg_info "Start freellmapi container (port ${APP_PORT})"
    docker run -d \
        --name freellmapi \
        --restart unless-stopped \
        --env-file "${DATA_DIR}/.env" \
        -e TZ=Asia/Seoul \
        -v "${DATA_DIR}/data:/app/server/data" \
        -p "${HOST_BIND}:${APP_PORT}:3001" \
        "$IMAGE" >/dev/null \
        || msg_error "docker run failed."
    msg_ok "FreeLLMAPI container started"

    # First run (non-loopback bind) prints a one-time setup code to create the
    # first account. Grab it from the log so the user does not have to hunt.
    SETUP_CODE=""
    for _ in 1 2 3 4 5 6; do
        SETUP_CODE=$(docker logs freellmapi 2>&1 | grep -m1 -oE 'setup code: [A-Za-z0-9]+' | awk '{print $3}')
        [ -n "$SETUP_CODE" ] && break
        sleep 2
    done

    local ip
    ip=$(hostname -I | awk '{print $1}')
    echo -e "\e[1;32m"
    echo "  FreeLLMAPI installed successfully!"
    echo "  URL:        http://${ip}:${APP_PORT}"
    echo "  API base:   http://${ip}:${APP_PORT}/v1  (unified key from the Keys page)"
    echo "  Data dir:   ${DATA_DIR} (.env = encryption key, do not change it)"
    if [ -n "$SETUP_CODE" ]; then
        echo "  Setup code: ${SETUP_CODE}  <- enter it in the first-run account form"
        echo "              (one-time; valid until the account is created)"
    else
        echo "  First run:  create the dashboard account; if the login form asks for a"
        echo "              setup code: docker logs freellmapi | grep 'setup code'"
    fi
    echo "  Update:     docker rm -f freellmapi && re-run this script (--inside)"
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
