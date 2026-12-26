# Bookkor Komga plugin (JAR)

Komga Enhanced용 **메타데이터 플러그인** (JDK 17+ javac로만 빌드, gradle/kotlinc 불필요).

- `search()` → 북코 `/?keyword=` 검색 결과 (앱 JSON `props.comics.data[]`)
- `getMetadata()` → 시리즈 페이지 앱 JSON `props.comic` (제목/작가/줄거리/장르/표지)

> 다운로드는 Komga 포크에서 플러그인화 불가능(DOWNLOAD is intentionally not pluggable)하므로,
> 자동 다운로드는 별개의 `bookkor-dl`(LXC 설치 스크립트)로 제공합니다.

## build

```powershell
./build.ps1     # -> bookkor-komga-plugin-1.0.0.jar
```

`stub-src/`는 컴파일 전용 SPI/Jackson 스터브이며 JAR에 포함되지 않습니다
(런타임에는 Komga 부모 클래스로더가 실제 SPI와 Jackson을 제공).

## install

1. Komga → 설정 → 플러그인(Plugin Manager) → **Install Plugin** → URL 입력:
   `https://github.com/jks8516/pve-scripts/raw/main/plugins/komga/bookkor/bookkor-komga-plugin-1.0.0.jar`
   또는 JAR를 `/opt/komga-enhanced/config/plugins/`에 복사 후 komga 컨테이너 재시작.
2. 플러그인 설정에서 `host`를 현재 북코 호스트(예: `027.bookkor.com`)로 고정하면 좋습니다.
3. 검색이 계속 비면 북코 캡챠 때문입니다 — 브라우저에서 북코를 한 번 열어 통과한 뒤,
   개발자도구의 `Cookie` 헤더 값을 `cookie` 설정에 붙여넣으세요.
