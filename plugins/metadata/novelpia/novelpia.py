# -*- coding: utf-8 -*-
"""
novelpia.py - 노벨피아(novelpia.com) 소설 메타데이터 플러그인

BookOasis 메타데이터 플러그인 계약(search/apply)을 노벨피아의 공개 JSON 엔드포인트
(/proc/novel?cmd=novel_search)에 연결한다. API 키가 필요 없다.

- 검색: 제목/내용으로 검색해 제목·작가·줄거리·커버·회차수/연재상태를 후보로 돌려준다.
- 적용: 선택한 후보의 줄거리와 커버를 도서에 반영하고, 원작 링크를 summary에 남긴다.
- 검색 결과는 플러그인 Redis 캐시에 10분간 재사용한다(안 쓰면 그대로 원본 조회 폴백).

설치: 이 폴더째로 plugins/metadata/novelpia/ 에 복사 후 재시작, 설정에서 활성화.
"""
import difflib
import hashlib
import json
import re
import urllib.parse
import urllib.request

from plugins.metadata.base import BaseMetadataProvider

_SITE = 'https://novelpia.com'
_PROC_URL = _SITE + '/proc/novel'
_HEADERS = {
    'User-Agent': 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/124.0 Safari/537.36',
    'Referer': _SITE + '/search',
    'X-Requested-With': 'XMLHttpRequest',
    'Accept': 'application/json',
}
_STATUS_TEXT = {1: '연재중', 2: '완결', 3: '휴재'}
_NOVEL_URL_RE = re.compile(r'/novel/(\d+)')


class NovelpiaMetadataProvider(BaseMetadataProvider):
    """노벨피아 웹소설 검색·메타데이터 연동."""

    id = 'novelpia'
    name = '노벨피아'
    is_searchable = True
    config_schema = []

    # ------------------------------------------------------------------ utils
    def _http_get_json(self, url):
        req = urllib.request.Request(url, headers=_HEADERS)
        with urllib.request.urlopen(req, timeout=15) as resp:
            return json.loads(resp.read().decode('utf-8', 'replace'))

    def _cover_url(self, item):
        # cover_url: //images.novelpia.com/... (프로토콜 생략), novel_thumb_all: /imagebox/...
        for key in ('cover_url', 'novel_thumb_all', 'novel_img_all', 'novel_thumb'):
            path = (item.get(key) or '').strip()
            if path:
                if path.startswith('//'):
                    return 'https:' + path
                if path.startswith('http'):
                    return path
                return _SITE + (path if path.startswith('/') else '/' + path)
        return ''

    def _summary_text(self, item):
        parts = []
        story = (item.get('novel_story') or '').strip()
        if story:
            parts.append(story)
        info = []
        try:
            info.append('회차 %s' % int(item.get('novel_count') or 0))
        except (TypeError, ValueError):
            pass
        status = _STATUS_TEXT.get(item.get('novel_status'))
        if status:
            info.append(status)
        genres = item.get('novel_genre_arr')
        if isinstance(genres, list) and genres:
            info.append(' '.join('#' + str(g) for g in genres[:6]))
        if info:
            parts.append(' · '.join(info))
        url = '%s/novel/%s' % (_SITE, item.get('novel_no'))
        parts.append('출처: ' + url)
        return '\n'.join(parts)

    def _to_item(self, raw):
        novel_no = raw.get('novel_no')
        if not novel_no:
            return None
        return {
            'title': (raw.get('novel_name') or '').strip(),
            'author': (raw.get('writer_nick') or '').strip(),
            'publisher': '노벨피아',
            'description': self._summary_text(raw),
            'pubDate': _STATUS_TEXT.get(raw.get('novel_status'), ''),
            'cover': self._cover_url(raw),
            'link': '%s/novel/%s' % (_SITE, novel_no),
            # apply()에서 재사용할 원본 식별자 (코어는 모르는 추가 키, 그대로 전달됨)
            'novelpia_no': str(novel_no),
            'url': '%s/novel/%s' % (_SITE, novel_no),
        }

    # ---------------------------------------------------------------- search
    def search(self, db_type, query):
        print(f"[NovelpiaMetadataProvider] search db_type={db_type!r} query={query!r}")
        q = str(query or '').strip()
        if not q:
            return []

        cache_key = 'search:' + hashlib.md5(q.encode('utf-8')).hexdigest()
        cached = self.cache_get(cache_key)
        if cached:
            try:
                return json.loads(cached)
            except ValueError:
                pass

        params = urllib.parse.urlencode({
            'cmd': 'novel_search',
            'search_type': 'novel_name',
            'search_val': q,
            'page': 1,
            'rows': 20,
            'sort_col': 'view_count',
            'list_display': 'list',
        })
        try:
            data = self._http_get_json(_PROC_URL + '?' + params)
        except Exception as exc:  # 네트워크/파싱 실패
            print(f"[NovelpiaMetadataProvider] search failed: {exc}")
            return []

        if data.get('status') != 200 or not isinstance(data.get('list'), list):
            # 제목 전용 검색에서 없으면 전체 검색으로 한 번 더
            params = params.replace('search_type=novel_name', 'search_type=all')
            try:
                data = self._http_get_json(_PROC_URL + '?' + params)
            except Exception as exc:
                print(f"[NovelpiaMetadataProvider] search fallback failed: {exc}")
                return []
            if data.get('status') != 200 or not isinstance(data.get('list'), list):
                print("[NovelpiaMetadataProvider] unexpected response shape")
                return []

        items = []
        q_norm = re.sub(r'[\s\W_]+', '', q).lower()
        for raw in data['list']:
            item = self._to_item(raw or {})
            if item and item['title']:
                items.append(item)
        # 제목이 검색어와 비슷한 순서로 정렬 (동일 제목 우선)
        items.sort(
            key=lambda it: difflib.SequenceMatcher(
                None, q_norm, re.sub(r'[\s\W_]+', '', it['title']).lower()
            ).ratio(),
            reverse=True,
        )
        items = items[:20]

        try:
            self.cache_set(cache_key, json.dumps(items, ensure_ascii=False), ttl=600)
        except Exception:
            pass
        print(f"[NovelpiaMetadataProvider] search q={q!r} -> {len(items)} items")
        return items

    # ----------------------------------------------------------------- apply
    def apply(self, db_type, book_id, item_data):
        item_data = item_data or {}
        novelpia_no = str(item_data.get('novelpia_no') or '').strip()
        source_url = str(item_data.get('url') or '').strip()
        if not novelpia_no and not source_url:
            return False, '노벨피아 정보가 없는 항목입니다.'

        summary = str(item_data.get('description') or item_data.get('summary') or '').strip()
        cover = str(item_data.get('cover') or '').strip()
        if not summary and not cover:
            return False, '적용할 줄거리/커버가 없습니다.'

        try:
            gateway = self.get_db_gateway(db_type)
            sets, args = [], []
            if summary:
                sets.append('summary = ?')
                args.append(summary)
            if cover:
                sets.append('cover_image = ?')  # 외부 URL 허용
                args.append(cover)
            args.append(book_id)
            gateway.execute(
                'UPDATE books SET %s WHERE id = ?' % ', '.join(sets), tuple(args)
            )
        except Exception as exc:
            return False, '정보 적용 실패: %s' % exc

        return True, '노벨피아 정보를 적용했습니다. (novel %s)' % (novelpia_no or '-')

    # -------------------------------------------------------- context menu
    def get_context_menu_items(self, db_type, context):
        return [{
            'id': 'open_novelpia_search',
            'label': '노벨피아에서 검색',
            'icon': 'fa-solid fa-book-open',
        }]

    def run_context_menu_action(self, db_type, action_id, context):
        if action_id != 'open_novelpia_search':
            return {'success': False, 'error': '알 수 없는 액션입니다.'}
        title = (context or {}).get('book_title') or ''
        url = _SITE + '/search?keyword=' + urllib.parse.quote(title)
        return {'success': True, 'open_url': url}
