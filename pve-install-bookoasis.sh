#!/usr/bin/env bash

# ============================================================================
#  BookOasis (遺??ㅼ븘?쒖뒪) - Proxmox VE LXC Installer (媛쒖씤???ㅽ겕由쏀듃)
#  Repo: https://github.com/leeyj/BookOasis_stable
#
#  ?몄뒪??Proxmox)?먯꽌 ?ㅽ뻾?섎㈃ LXC(Debian 12)瑜?留뚮뱾怨?洹??덉뿉???ㅼ튂?쒕떎.
#    bash -c "$(curl -fsSL https://raw.githubusercontent.com/<ID>/pve-scripts/main/pve-install-bookoasis.sh)"
#  ?대? 留뚮뱾?댁쭊 LXC ?덉뿉??而⑦뀒?대꼫 ?몄뿉?? ?ㅽ뻾?섎젮硫?
#    bash pve-install-bookoasis.sh --inside
#
#  ?섍꼍蹂?섎줈 議곗젙 媛??
#    CTID=101                      # ?먰븯??VMID (湲곕낯: ?ㅼ쓬 鍮?ID ?먮룞)
#    STORAGE=local-lvm             # ??μ냼
#    BRIDGE=vmbr0                  # ?ㅽ듃?뚰겕 釉뚮━吏
#    PASSWORD=xxxx                 # 而⑦뀒?대꼫 root 鍮꾨?踰덊샇
#    BOOKS_PATH=/mnt/books         # ?몄뒪?몄쓽 梨??대뜑瑜?而⑦뀒?대꼫 /data/books(ro)濡?諛붿씤??留덉슫??#    WITH_REDIS=1                  # Redis ?ㅼ튂 ?щ? (湲곕낯 1, 0?대㈃ 誘몄꽕移?
#    SCRIPT_URL=...                # curl濡??ㅽ뻾????而⑦뀒?대꼫媛 ?ㅼ떆 諛쏆쓣 ?ㅽ겕由쏀듃 URL
# ============================================================================

# GitHub raw URL???ш린 吏?뺥븯硫?curl濡??ㅽ뻾?대룄 而⑦뀒?대꼫媛 ?ㅽ겕由쏀듃瑜??ㅼ뒪濡?諛쏆븘?⑤떎.
# ?? https://jks8516.github.io/pve-scripts/pve-install-bookoasis.sh
SCRIPT_URL="${SCRIPT_URL:-https://jks8516.github.io/pve-scripts/pve-install-bookoasis.sh}"

# ----------------------- ?꾩뿭 蹂??-------------------------------------------
APP_DIR="/opt/bookoasis"
APP_USER="bookoasis"
APP_PORT=5930
REPO_URL="https://github.com/leeyj/BookOasis_stable.git"
CT_PASS="${PASSWORD:-$(openssl rand -base64 12 2>/dev/null || echo ChangeMe123!)}"
CTID="${CTID:-}"
STORAGE="${STORAGE:-local-lvm}"
BRIDGE="${BRIDGE:-vmbr0}"
BOOKS_PATH="${BOOKS_PATH:-}"
WITH_REDIS="${WITH_REDIS:-1}"
RUN_INSIDE=0
[[ "$1" == "--inside" ]] && RUN_INSIDE=1

var_nextid() {
    while true; do
        CTID=$((RANDOM % 99890 + 100))
        [ ! -f "/etc/pve/lxc/${CTID}.conf" ] && break
    done
}

msg_info()  { echo -e "\e[1;34mTASK: $1\e[0m\n"; }
msg_ok()    { echo -e "\e[32m_COMPLETED: $1\e[0m\n"; }
msg_error() { echo -e "\e[1;31mERROR: $1\e[0m\n"; exit 1; }

# ============================================================================
#  1?④퀎: LXC ?앹꽦 諛??ㅼ튂 ?ㅽ겕由쏀듃 ?꾨떖 (?몄뒪?몄뿉???ㅽ뻾????
# ============================================================================
create_container() {
    command -v pct >/dev/null 2>&1 || msg_error "pct 紐낅졊??李얠쓣 ???놁뒿?덈떎. Proxmox ?몄뒪?몄뿉???ㅽ뻾?섏꽭??"
    [ -z "$CTID" ] && var_nextid

    msg_info "Debian 12 ?쒗뵆由??ㅼ슫濡쒕뱶"
    pveam update >/dev/null
    TEMPLATE_NAME="debian-12-standard"
    MAPFILE < <(pveam available | awk "{print $2}" | grep -m 1 "${TEMPLATE_NAME}\.")
    TEMPLATE="${MAPFILE[0]}"
    pveam download local "$TEMPLATE" >/dev/null || true
    msg_ok "?쒗뵆由??ㅼ슫濡쒕뱶"

    msg_info "而⑦뀒?대꼫 ?앹꽦 (VMID: ${CTID})"
    pct create "$CTID" "local:vztmpl/${TEMPLATE}" \
        --unprivileged 1 \
        --cores 2 \
        --memory 2048 \
        --swap 512 \
        --rootfs "${STORAGE}:8" \
        --net0 name=eth0,bridge=${BRIDGE},ip=dhcp \
        --onboot 1 \
        --hostname bookoasis \
        --password "$CT_PASS" >/dev/null
    # 梨??대뜑 諛붿씤??留덉슫??(吏?뺥븳 寃쎌슦)
    if [ -n "$BOOKS_PATH" ]; then
        [ -d "$BOOKS_PATH" ] || msg_error "BOOKS_PATH濡?吏?뺥븳 ?대뜑媛 ?놁뒿?덈떎: $BOOKS_PATH"
        pct set "$CTID" -mp0 "${BOOKS_PATH},mp=/data/books,ro=1"
    fi
    pct start "$CTID"
    echo -e "\e[33m而⑦뀒?대꼫 root 鍮꾨?踰덊샇: ${CT_PASS}\e[0m"
    msg_ok "而⑦뀒?대꼫 ?앹꽦"

    # ?ㅼ튂 吏꾪뻾: ?뚯씪濡??ㅽ뻾??寃쎌슦???ㅽ겕由쏀듃瑜?push, curl濡??ㅽ뻾??寃쎌슦??而⑦뀒?대꼫媛 吏곸젒 諛쏆쓬
    msg_info "而⑦뀒?대꼫 ?대? ?ㅼ튂 吏꾪뻾"
    sleep 5
    if [ -f "$0" ]; then
        pct push "$CTID" "$0" "/root/pve-install-bookoasis.sh"
        pct exec "$CTID" -- bash -c "bash /root/pve-install-bookoasis.sh --inside"
    else
        # ?몄뒪?몄뿉??諛쏆븘??push (而⑦뀒?대꼫?먮뒗 ?꾩쭅 curl???놁쓣 ???덉쓬)
        [ -n "$SCRIPT_URL" ] || msg_error "curl ?ㅽ뻾 ?쒖뿉??SCRIPT_URL ?섍꼍蹂?섎? 吏?뺥븯?몄슂."
        curl -fsSL "$SCRIPT_URL" -o /tmp/pve-install-bookoasis.sh \
            || msg_error "SCRIPT_URL ?ㅼ슫濡쒕뱶 ?ㅽ뙣: $SCRIPT_URL"
        pct push "$CTID" /tmp/pve-install-bookoasis.sh "/root/pve-install-bookoasis.sh"
        pct exec "$CTID" -- bash /root/pve-install-bookoasis.sh --inside
    fi
    msg_ok "而⑦뀒?대꼫 ?대? ?ㅼ튂 ?꾨즺"

    IP=$(pct exec "$CTID" -- hostname -I | awk '{print $1}')
    echo -e "\e[1;32m"
    echo "  BookOasis ?ㅼ튂 ?꾨즺!"
    echo "  URL:      http://${IP}:${APP_PORT}"
    echo "  濡쒓렇??   admin / admin  (泥?濡쒓렇????鍮꾨?踰덊샇 蹂寃쏀븯?몄슂)"
    echo -e "\e[0m"
}

# ============================================================================
#  2?④퀎: 而⑦뀒?대꼫 ?대? ?ㅼ젣 ?ㅼ튂
# ============================================================================
install_inside() {
    [ "$(id -u)" -ne 0 ] && msg_error "root濡??ㅽ뻾?섏꽭??"

    export DEBIAN_FRONTEND=noninteractive

    msg_info "?꾩닔 ?⑦궎吏 ?ㅼ튂"
    apt-get update -qq
    apt-get install -yqq git curl python3 python3-venv python3-pip \
        libxml2-dev libxslt1-dev libjpeg-dev zlib1g-dev \
        ca-certificates sudo >/dev/null 2>&1
    msg_ok "?⑦궎吏 ?ㅼ튂"

    if [ "$WITH_REDIS" = "1" ]; then
        msg_info "Redis ?ㅼ튂 (吏꾪뻾??罹먯떆?? ?좏깮 湲곕뒫)"
        apt-get install -yqq redis-server >/dev/null 2>&1
        systemctl enable --now redis-server >/dev/null 2>&1
        msg_ok "Redis ?ㅼ튂"
    fi

    msg_info "?쒕퉬??怨꾩젙 ?앹꽦"
    id -u "$APP_USER" &>/dev/null || useradd -m -d "$APP_DIR" -s /bin/bash "$APP_USER"
    msg_ok "?쒕퉬??怨꾩젙 ?앹꽦"

    msg_info "BookOasis ?뚯뒪 ?대줎"
    if [ -d "$APP_DIR/.git" ]; then
        sudo -u "$APP_USER" git -C "$APP_DIR" pull --ff-only
    else
        sudo -u "$APP_USER" git clone --depth 1 "$REPO_URL" "$APP_DIR"
    fi
    msg_ok "?뚯뒪 ?대줎"

    msg_info "Python 媛?곹솚寃?諛??섏〈???ㅼ튂 (onnxruntime ?ы븿?대씪 醫 嫄몃┰?덈떎)"
    sudo -u "$APP_USER" python3 -m venv "$APP_DIR/venv"
    sudo -u "$APP_USER" "$APP_DIR/venv/bin/pip" install --upgrade pip >/dev/null
    sudo -u "$APP_USER" "$APP_DIR/venv/bin/pip" install -r "$APP_DIR/requirements.txt" >/dev/null
    msg_ok "?섏〈???ㅼ튂"

    msg_info ".env ?ㅼ젙 ?앹꽦"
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
    msg_ok ".env ?ㅼ젙 ?앹꽦"

    msg_info "systemd ?쒕퉬???깅줉"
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
    msg_ok "systemd ?쒕퉬???깅줉"

    local ip
    ip=$(hostname -I | awk '{print $1}')
    echo -e "\e[1;32m"
    echo "  BookOasis ?ㅼ튂 ?꾨즺!"
    echo "  URL:      http://${ip}:${APP_PORT}"
    echo "  濡쒓렇??   admin / admin  (泥?濡쒓렇????鍮꾨?踰덊샇 蹂寃쏀븯?몄슂)"
    echo "  ?ㅼ젙?뚯씪: ${APP_DIR}/.env   (梨?寃쎈줈????UI?먯꽌 ?깅줉)"
    echo "  ?쒕퉬??   systemctl {status|restart} bookoasis"
    echo -e "\e[0m"
}

# ----------------------- ?ㅽ뻾 ----------------------------------------------
if [ "$RUN_INSIDE" = "1" ]; then
    install_inside
else
    create_container
fi
