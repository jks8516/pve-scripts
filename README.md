# pve-scripts

개인용 Proxmox VE helper scripts 모음. GitLab Pages로 배포됩니다.

## 목록

| 스크립트 | 설명 |
| --- | --- |
| [pve-install-bookoasis.sh](public/pve-install-bookoasis.sh) | BookOasis(북 오아시스)를 LXC로 설치 (Debian 12, 포트 5930) |

## 사용법

프로젝트 페이지가 배포되면( `https://<id>.gitlab.io/pve-scripts/` ) 웹 페이지에서
설치 명령을 버튼 한 번으로 복사할 수 있습니다. 터미널에서는:

```bash
# Proxmox 호스트에서 (LXC 생성 + 설치 전체 자동)
SCRIPT_URL="https://<id>.gitlab.io/pve-scripts/pve-install-bookoasis.sh" \
bash -c "$(curl -fsSL https://<id>.gitlab.io/pve-scripts/pve-install-bookoasis.sh)"

# 이미 있는 LXC 안에서 설치만
curl -fsSL https://<id>.gitlab.io/pve-scripts/pve-install-bookoasis.sh | bash -s -- --inside
```

## 저장소 구조

```
public/                      # GitLab Pages로 그대로 배포되는 폴더
├── index.html               # 소개 + 명령어 복사 페이지
└── pve-install-bookoasis.sh # 스크립트本体 (Pages에서 서빙 = SCRIPT_URL로 바로 사용 가능)
.gitlab-ci.yml               # pages 잡
```

## 새 스크립트 추가 방법

1. `public/` 에 `.sh` 파일 추가 (줄바꿈은 **LF** 유지: `.gitattributes` 참고)
2. `public/index.html` 의 `SCRIPTS` 배열에 항목 추가
3. push → 파이프라인 통과 후 Pages 자동 갱신
