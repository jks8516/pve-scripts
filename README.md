# pve-scripts

개인용 Proxmox VE helper scripts 모음. GitHub Pages로 배포됩니다.

## 목록

| 스크립트 | 설명 |
| --- | --- |
| [pve-install-bookoasis.sh](pve-install-bookoasis.sh) | BookOasis(북 오아시스)를 LXC로 설치 (Debian 12, 포트 5930) |
| [pve-install-komga-enhanced.sh](pve-install-komga-enhanced.sh) | Komga Enhanced(다운로더 내장)를 LXC + Docker로 설치 (포트 25600) |
| [pve-install-bookkor-dl.sh](pve-install-bookkor-dl.sh) | 북코(Bookkor) 웹소설 다운로더를 LXC 안에 설치 — 시드 목록 → EPUB/TXT, systemd timer로 매일 자동 (LXC 안에서 실행) |
| [pve-install-freellmapi.sh](pve-install-freellmapi.sh) | FreeLLMAPI(무료 LLM 통합 게이트웨이)를 LXC + Docker로 설치 (포트 3001) |

## 사용법

페이지: <https://jks8516.github.io/pve-scripts/> — 웹 페이지에서
설치 명령을 버튼 한 번으로 복사할 수 있습니다. 터미널에서는:

```bash
# Proxmox 호스트에서 (LXC 생성 + 설치 전체 자동)
bash -c "$(curl -fsSL https://jks8516.github.io/pve-scripts/pve-install-bookoasis.sh)"

# 이미 있는 LXC 안에서 설치만
curl -fsSL https://jks8516.github.io/pve-scripts/pve-install-bookoasis.sh | bash -s -- --inside
```

옵션은 명령 앞에 `KEY=value` 형태로 붙입니다 (`CTID`, `STORAGE`, `BRIDGE`, `CT_CORES`, `CT_MEMORY`, `CT_DISK`, `PASSWORD`, `BOOKS_PATH`, `WITH_REDIS`). Komga Enhanced는 대신 `MANGA_PATH`(읽기쓰기 라이브러리 폴더), `KOMGA_PORT`를 받습니다.

대화형 설정(VMID·저장소·사양 등을 whiptail로 물어서 진행)을 쓰려면:

```bash
ASK=1 bash -c "$(curl -fsSL https://jks8516.github.io/pve-scripts/pve-install-bookoasis.sh)"
```

## 저장소 구조

GitHub Pages는 main 브랜치 루트를 그대로 서빙합니다 (빌드 불필요).

```
index.html                   # 소개 + 명령어 복사 페이지
pve-install-bookoasis.sh     # 스크립트 본체 (Pages에서 서빙 = SCRIPT_URL로 바로 사용 가능)
```

## 새 스크립트 추가 방법

1. 루트에 `.sh` 파일 추가 (줄바꿈은 **LF** 유지: `.gitattributes` 참고)
2. `index.html` 의 `SCRIPTS` 배열에 항목 추가
3. push → GitHub Pages가 자동 갱신 (Settings → Pages: Deploy from branch / main / root)
