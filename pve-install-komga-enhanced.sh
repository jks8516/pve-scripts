#!/usr/bin/env bash

# ============================================================================
#  Komga Enhanced - Proxmox VE LXC Installer (personal script)
#  App repo: https://github.com/08shiro80/komga-enhanced
#  Installs the official Docker image (08shiro80/komga) inside a Debian 12 LXC.
#  The image bundles Java, gallery-dl and the CBZ repair tools, so no JDK setup.
#
#  Run on the Proxmox HOST: creates an LXC and installs inside it.
#    bash -c "$(curl -fsSL https://jks8516.github.io/pve-scripts/pve-install-komga-enhanced.sh)"
#  Interactive setup first (whiptail dialogs):
#    ASK=1 bash -c "$(curl -fsSL https://jks8516.github.io/pve-scripts/pve-install-komga-enhanced.sh)"
#  Run INSIDE an existing LXC (install only):
#    bash pve-install-komga-enhanced.sh --inside
#
#  Tunables via environment variables:
#    CTID=101                # desired VMID (default: next free, auto)
#    STORAGE=                # rootfs storage (default: auto-detected via pvesm)
#    BRIDGE=vmbr0            # network bridge
#    CT_CORES=2              # CPU cores (default 2)
#    CT_MEMORY=4096          # memory MB (default 4096 - Java app)
#    CT_DISK=16              # disk GB (default 16 - downloads need space)
#    ASK=1                   # interactive whiptail setup before install
#    PASSWORD=xxxx           # container root password (default: random)
#    MANGA_PATH=/mnt/nas/book  # host manga/books folder mounted rw at /data/manga
#    KOMGA_PORT=25600        # web port published on the container
#    SCRIPT_URL=...          # URL used to fetch this script into the container
# ============================================================================

# Default: served by GitHub Pages (same URL the copy-page uses)
SCRIPT_URL="${SCRIPT_URL:-https://jks8516.github.io/pve-scripts/pve-install-komga-enhanced.sh}"

# ----------------------- globals --------------------------------------------
APP_NAME="komga-enhanced"
IMAGE="08shiro80/komga:latest"
APP_PORT="${KOMGA_PORT:-25600}"
DATA_DIR="/opt/${APP_NAME}"
CT_PASS="${PASSWORD:-$(openssl rand -base64 12 2>/dev/null || echo ChangeMe123!)}"
CTID="${CTID:-}"
STORAGE="${STORAGE:-}"
BRIDGE="${BRIDGE:-vmbr0}"
TEMPLATE_BASE="${TEMPLATE_BASE:-debian-12-standard}"
MANGA_PATH="${MANGA_PATH:-}"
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

    # Resources
    if command -v whiptail >/dev/null 2>&1; then
        CT_CORES=$(whiptail --inputbox "CPU cores" 10 60 "${CT_CORES:-2}" 3>&1 1>&2 2>&3) || exit 0
        CT_MEMORY=$(whiptail --inputbox "Memory (MB)" 10 60 "${CT_MEMORY:-4096}" 3>&1 1>&2 2>&3) || exit 0
        CT_DISK=$(whiptail --inputbox "Disk size (GB)" 10 60 "${CT_DISK:-16}" 3>&1 1>&2 2>&3) || exit 0
    else
        read -e -p "CPU cores [${CT_CORES:-2}]: " sel;      CT_CORES="${sel:-${CT_CORES:-2}}"
        read -e -p "Memory MB [${CT_MEMORY:-4096}]: " sel;  CT_MEMORY="${sel:-${CT_MEMORY:-4096}}"
        read -e -p "Disk GB [${CT_DISK:-16}]: " sel;        CT_DISK="${sel:-${CT_DISK:-16}}"
    fi

    # Manga/books folder (optional, mounted read-write for downloads)
    if command -v whiptail >/dev/null 2>&1; then
        sel=$(whiptail --inputbox "Host manga folder to mount at /data/manga (empty = skip)" 10 70 "${MANGA_PATH}" 3>&1 1>&2 2>&3) || exit 0
        MANGA_PATH="$sel"
    else
        read -e -p "Host manga folder to mount (empty = skip) [${MANGA_PATH}]: " sel
        MANGA_PATH="$sel"
    fi

    # Port
    if command -v whiptail >/dev/null 2>&1; then
        sel=$(whiptail --inputbox "Komga web port" 10 60 "${APP_PORT}" 3>&1 1>&2 2>&3) || exit 0
        APP_PORT="${sel:-$APP_PORT}"
    else
        read -e -p "Komga web port [${APP_PORT}]: " sel
        APP_PORT="${sel:-$APP_PORT}"
    fi

    echo
    echo "  VMID=${CTID} STORAGE=${STORAGE} BRIDGE=${BRIDGE} CORES=${CT_CORES:-2} MEMORY=${CT_MEMORY:-4096} DISK=${CT_DISK:-16}"
    echo "  MANGA_PATH=${MANGA_PATH:-<none>} PORT=${APP_PORT}"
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
        --cores "${CT_CORES:-2}" \
        --memory "${CT_MEMORY:-4096}" \
        --swap 1024 \
        --rootfs "${STORAGE}:${CT_DISK:-16}" \
        --net0 name=eth0,bridge=${BRIDGE},ip=dhcp \
        --onboot 1 \
        --hostname komga-enhanced \
        --password "$CT_PASS" >/dev/null \
        || msg_error "pct create failed (VMID ${CTID} on storage ${STORAGE})."
    if [ -n "$MANGA_PATH" ]; then
        [ -d "$MANGA_PATH" ] || msg_error "MANGA_PATH does not exist: $MANGA_PATH"
        # rw=1 so the integrated downloader can write chapters
        pct set "$CTID" -mp0 "${MANGA_PATH},mp=/data/manga,rw=1"
    fi
    pct start "$CTID" || msg_error "pct start failed for VMID ${CTID}."
    echo -e "\e[33mContainer root password: ${CT_PASS}\e[0m"
    msg_ok "Container created"

    msg_info "Run installer inside the container"
    sleep 5
    if [ -f "$0" ]; then
        pct push "$CTID" "$0" "/root/pve-install-komga-enhanced.sh" \
            || msg_error "pct push failed (is VMID ${CTID} running?)."
    else
        [ -n "$SCRIPT_URL" ] || msg_error "When run via curl, set SCRIPT_URL."
        curl -fsSL "$SCRIPT_URL" -o /tmp/pve-install-komga-enhanced.sh \
            || msg_error "Failed to download SCRIPT_URL: $SCRIPT_URL"
        pct push "$CTID" /tmp/pve-install-komga-enhanced.sh "/root/pve-install-komga-enhanced.sh" \
            || msg_error "pct push failed (is VMID ${CTID} running?)."
    fi
    pct exec "$CTID" -- env KOMGA_PORT="${APP_PORT}" bash /root/pve-install-komga-enhanced.sh --inside \
        || msg_error "Install inside the container failed. Check: pct exec ${CTID} -- bash"
    msg_ok "Install inside container finished"

    IP=$(pct exec "$CTID" -- hostname -I | awk '{print $1}')
    echo -e "\e[1;32m"
    echo "  Komga Enhanced installed successfully!"
    echo "  VMID:     ${CTID}"
    echo "  URL:      http://${IP}:${APP_PORT}"
    echo "  Note:     create the admin account on first login."
    echo -e "\e[0m"
}

# ============================================================================
#  Step 2 (inside the container): install Docker and run the Komga container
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
    apt-get install -yqq curl ca-certificates gnupg >/dev/null 2>&1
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

    msg_info "Create data directories"
    mkdir -p "${DATA_DIR}/config" "${DATA_DIR}/data"
    msg_ok "Data directories ready (${DATA_DIR})"

    # Map the bind-mounted host library (if any) into the container namespace.
    VOL_MANGA="${DATA_DIR}/data"
    if [ -d /data/manga ]; then
        mkdir -p /data/manga
        VOL_MANGA="/data/manga"
    fi

    msg_info "Pull image ${IMAGE} (large: includes gallery-dl)"
    docker pull "$IMAGE" || msg_error "docker pull failed: $IMAGE"
    msg_ok "Image pulled"

    if docker inspect komga >/dev/null 2>&1; then
        msg_info "Remove previous komga container"
        docker rm -f komga >/dev/null 2>&1
        msg_ok "Previous container removed"
    fi

    msg_info "Start komga container (port ${APP_PORT})"
    docker run -d \
        --name komga \
        --restart unless-stopped \
        -p "${APP_PORT}:25600" \
        -v "${DATA_DIR}/config:/config" \
        -v "${VOL_MANGA}:/manga" \
        -e TZ=Asia/Seoul \
        "$IMAGE" >/dev/null \
        || msg_error "docker run failed."
    msg_ok "Komga container started"

    local ip
    ip=$(hostname -I | awk '{print $1}')
    echo -e "\e[1;32m"
    echo "  Komga Enhanced installed successfully!"
    echo "  URL:        http://${ip}:${APP_PORT}"
    echo "  Config dir: ${DATA_DIR}/config (also reachable via the container 'komga')"
    echo "  Library:    ${VOL_MANGA} -> /manga in the container"
    echo "  Update:     docker rm -f komga && re-run this script (--inside)"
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
