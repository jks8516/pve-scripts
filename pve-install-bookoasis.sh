#!/usr/bin/env bash

# ============================================================================
#  BookOasis (북 오아시스) - Proxmox VE LXC Installer (개인용 스크립트)
#  Repo: https://github.com/leeyj/BookOasis_stable
#
#  호스트(Proxmox)에서 실행하면 LXC(Debian 12)를 만들고 그 안에서 설치한다.
#    bash -c "$(curl -fsSL https://raw.githubusercontent.com/<ID>/pve-scripts/main/pve-install-bookoasis.sh)"
#  이미 만들어진 LXC 안에서(컨테이너 셸에서) 실행하려면:
#    bash pve-install-bookoasis.sh --inside
#
#  환경변수로 조정 가능:
#    CTID=101                      # 원하는 VMID (기본: 다음 빈 ID 자동)
#    STORAGE=local-lvm             # 저장소
#    BRIDGE=vmbr0                  # 네트워크 브리지
#    PASSWORD=xxxx                 # 컨테이너 root 비밀번호
#    BOOKS_PATH=/mnt/books         # 호스트의 책 폴더를 컨테이너 /data/books(ro)로 바인드 마운트
#    WITH_REDIS=1                  # Redis 설치 여부 (기본 1, 0이면 미설치)
#    SCRIPT_URL=...                # curl로 실행할 때 컨테이너가 다시 받을 스크립트 URL
# ============================================================================

# GitHub raw URL을 여기 지정하면 curl로 실행해도 컨테이너가 스크립트를 스스로 받아온다.
# 예: https://jks8516-blip.github.io/pve-scripts/pve-install-bookoasis.sh
SCRIPT_URL="${SCRIPT_URL:-https://jks8516-blip.github.io/pve-scripts/pve-install-bookoasis.sh}"

# ----------------------- 전역 변수 -------------------------------------------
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
#  1단계: LXC 생성 및 설치 스크립트 전달 (호스트에서 실행될 때)
# ============================================================================
create_container() {
    command -v pct >/dev/null 2>&1 || msg_error "pct 명령을 찾을 수 없습니다. Proxmox 호스트에서 실행하세요."
    [ -z "$CTID" ] && var_nextid

    msg_info "Debian 12 템플릿 다운로드"
    pveam update >/dev/null
    TEMPLATE_NAME="debian-12-standard"
    MAPFILE < <(pveam available | awk "{print $2}" | grep -m 1 "${TEMPLATE_NAME}\.")
    TEMPLATE="${MAPFILE[0]}"
    pveam download local "$TEMPLATE" >/dev/null || true
    msg_ok "템플릿 다운로드"

    msg_info "컨테이너 생성 (VMID: ${CTID})"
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
    # 책 폴더 바인드 마운트 (지정한 경우)
    if [ -n "$BOOKS_PATH" ]; then
        [ -d "$BOOKS_PATH" ] || msg_error "BOOKS_PATH로 지정한 폴더가 없습니다: $BOOKS_PATH"
        pct set "$CTID" -mp0 "${BOOKS_PATH},mp=/data/books,ro=1"
    fi
    pct start "$CTID"
    echo -e "\e[33m컨테이너 root 비밀번호: ${CT_PASS}\e[0m"
    msg_ok "컨테이너 생성"

    # 설치 진행: 파일로 실행한 경우엔 스크립트를 push, curl로 실행한 경우엔 컨테이너가 직접 받음
    msg_info "컨테이너 내부 설치 진행"
    sleep 5
    if [ -f "$0" ]; then
        pct push "$CTID" "$0" "/root/pve-install-bookoasis.sh"
        pct exec "$CTID" -- bash -c "bash /root/pve-install-bookoasis.sh --inside"
    else
        # 호스트에서 받아서 push (컨테이너에는 아직 curl이 없을 수 있음)
        [ -n "$SCRIPT_URL" ] || msg_error "curl 실행 시에는 SCRIPT_URL 환경변수를 지정하세요."
        curl -fsSL "$SCRIPT_URL" -o /tmp/pve-install-bookoasis.sh \
            || msg_error "SCRIPT_URL 다운로드 실패: $SCRIPT_URL"
        pct push "$CTID" /tmp/pve-install-bookoasis.sh "/root/pve-install-bookoasis.sh"
        pct exec "$CTID" -- bash /root/pve-install-bookoasis.sh --inside
    fi
    msg_ok "컨테이너 내부 설치 완료"

    IP=$(pct exec "$CTID" -- hostname -I | awk '{print $1}')
    echo -e "\e[1;32m"
    echo "  BookOasis 설치 완료!"
    echo "  URL:      http://${IP}:${APP_PORT}"
    echo "  로그인:   admin / admin  (첫 로그인 후 비밀번호 변경하세요)"
    echo -e "\e[0m"
}

# ============================================================================
#  2단계: 컨테이너 내부 실제 설치
# ============================================================================
install_inside() {
    [ "$(id -u)" -ne 0 ] && msg_error "root로 실행하세요."

    export DEBIAN_FRONTEND=noninteractive

    msg_info "필수 패키지 설치"
    apt-get update -qq
    apt-get install -yqq git curl python3 python3-venv python3-pip \
        libxml2-dev libxslt1-dev libjpeg-dev zlib1g-dev \
        ca-certificates sudo >/dev/null 2>&1
    msg_ok "패키지 설치"

    if [ "$WITH_REDIS" = "1" ]; then
        msg_info "Redis 설치 (진행도 캐시용, 선택 기능)"
        apt-get install -yqq redis-server >/dev/null 2>&1
        systemctl enable --now redis-server >/dev/null 2>&1
        msg_ok "Redis 설치"
    fi

    msg_info "서비스 계정 생성"
    id -u "$APP_USER" &>/dev/null || useradd -m -d "$APP_DIR" -s /bin/bash "$APP_USER"
    msg_ok "서비스 계정 생성"

    msg_info "BookOasis 소스 클론"
    if [ -d "$APP_DIR/.git" ]; then
        sudo -u "$APP_USER" git -C "$APP_DIR" pull --ff-only
    else
        sudo -u "$APP_USER" git clone --depth 1 "$REPO_URL" "$APP_DIR"
    fi
    msg_ok "소스 클론"

    msg_info "Python 가상환경 및 의존성 설치 (onnxruntime 포함이라 좀 걸립니다)"
    sudo -u "$APP_USER" python3 -m venv "$APP_DIR/venv"
    sudo -u "$APP_USER" "$APP_DIR/venv/bin/pip" install --upgrade pip >/dev/null
    sudo -u "$APP_USER" "$APP_DIR/venv/bin/pip" install -r "$APP_DIR/requirements.txt" >/dev/null
    msg_ok "의존성 설치"

    msg_info ".env 설정 생성"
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
    msg_ok ".env 설정 생성"

    msg_info "systemd 서비스 등록"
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
    msg_ok "systemd 서비스 등록"

    local ip
    ip=$(hostname -I | awk '{print $1}')
    echo -e "\e[1;32m"
    echo "  BookOasis 설치 완료!"
    echo "  URL:      http://${ip}:${APP_PORT}"
    echo "  로그인:   admin / admin  (첫 로그인 후 비밀번호 변경하세요)"
    echo "  설정파일: ${APP_DIR}/.env   (책 경로는 웹 UI에서 등록)"
    echo "  서비스:   systemctl {status|restart} bookoasis"
    echo -e "\e[0m"
}

# ----------------------- 실행 ----------------------------------------------
if [ "$RUN_INSIDE" = "1" ]; then
    install_inside
else
    create_container
fi
