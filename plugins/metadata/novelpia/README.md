# 노벨피아 메타데이터 플러그인 (novelpia)

BookOasis에 **노벨피아(novelpia.com)** 소설 검색·메타데이터 연동을 추가하는 플러그인입니다.
별도의 API 키나 가입이 필요 없습니다.

## 기능

| 기능 | 설명 |
| :--- | :--- |
| 🔍 도서 검색 | 도서 메타데이터 검색 창에서 제목으로 노벨피아를 검색. 제목·작가·줄거리·커버·회차수/연재상태 표시 |
| ✅ 적용 | 선택한 후보의 줄거리와 커버를 도서에 반영 (원작 링크를 줄거리에 함께 저장) |
| 🔗 우클릭 메뉴 | 도서 우클릭 → "노벨피아에서 검색"으로 원작 페이지 바로 열기 |

- 검색 결과는 10분간 Redis에 캐시되어 같은 검색어는 즉시 나옵니다.
- 검색어와 제목이 비슷한 순으로 정렬됩니다.

## 설치

Proxmox 호스트에서 (컨테이너 ID에 맞게 수정):

```bash
CT=7129
pct exec $CT -- bash -c '
  D=/opt/bookoasis/plugins/metadata/novelpia
  mkdir -p "$D"
  B=https://raw.githubusercontent.com/jks8516/pve-scripts/main/plugins/metadata/novelpia
  for f in __init__.py novelpia.py VERSION README.md; do
    curl -fsSL "$B/$f" -o "$D/$f"
  done
  chown -R bookoasis:bookoasis /opt/bookoasis/plugins
  systemctl restart bookoasis
'
```

그 후 웹 UI에서:

1. **설정 → 플러그인 관리**에서 "노벨피아"를 활성화
2. 도서 상세 → 메타데이터 검색 → 검색어 입력 → 노벨피아 결과 선택 → 적용

## 파일 구성

```
novelpia/
├── __init__.py     # 패키지 표식
├── novelpia.py     # 플러그인 본체 (search / apply / 컨텍스트 메뉴)
├── VERSION         # 버전
└── README.md       # 본 문서
```

## 동작 원리

- 검색: `https://novelpia.com/proc/novel?cmd=novel_search&search_type=novel_name&...`
  (노벨피아 웹에서 쓰이는 자체 JSON 엔드포인트, 제목 검색 후 없으면 전체 검색으로 폴백)
- 적용: DB 게이트웨이(`get_db_gateway`)로 `books.summary`, `books.cover_image`만 UPDATE.
  제목/작가는 파일 구조 기반 스캔 정보가 망가질 수 있어 건드리지 않습니다.

## 한계

- 노벨피아 공식 공개 API가 아니라 웹 사이트 내부 엔드포인트를 사용합니다.
  사이트 개편 시 응답이 바뀌면 검색이 실패할 수 있습니다 (에러 메시지로 안내).
- adult 세션에서 검색하면 노벨피아 일반/성인 구분 없이 결과가 나올 수 있습니다.

License: AGPLv3 (코어와 동일)
