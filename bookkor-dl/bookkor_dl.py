#!/usr/bin/env python3
# -*- coding: utf-8 -*-
#
# bookkor-dl : 북코(Bookkor) 웹소설을 시드 목록 기준으로 받아 EPUB/TXT로 저장하는 다운로더.
#   - 시드 파일의 작품 URL(또는 slug)을 읽는다.
#   - 회차 목록은 작품 페이지의 <script data-page="app"> JSON에서 파낸다.
#   - 회차 본문은 <article class="novel-reader">에서 서버 렌더 HTML을 그대로 읽는다.
#   - <출력>/<작품 제목>/NNNN_<회차>.epub(+.txt)로 저장 → Komga/BookOasis가 스캔한다.
#
# 사용법:  python3 bookkor_dl.py [--config /opt/bookkor-dl/config.json] [--dry-run]
# 캡챠("확인 중")에 막히면 config.json의 "cookie"에 브라우저 세션 쿠키를 넣거나,
# 브라우저에서 한 번 통과한 뒤 같은 쿠키 파일(state와 같은 폴더 cookies.txt)을 재사용한다.

import argparse
import html as htmlmod
import http.cookiejar
import json
import os
import re
import sys
import urllib.parse
import urllib.request
import uuid
import zipfile

UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36"
# 북코는 콘텐츠 호스트가 NN.bookkor.com 처럼 회전한다. 오래된 번호는 현재 호스트로 리다이렉트되므로
# 아무 host로 요청해 최종 주소를 current host로 쓴다.
PROBE_HOSTS = ["020.bookkor.com", "026.bookkor.com", "001.bookkor.com", "000.bookkor.com"]
CAPTCHA_MARKS = ("확인 중", "자동 수집 프로그램", '_pz')
APPJSON_RE = re.compile(r'<script[^>]+data-page="app"[^>]*>(.*?)</script>', re.S)
ARTICLE_RE = re.compile(r'<article[^>]*class="[^"]*novel-reader[^"]*"[^>]*>(.*?)</article>', re.S)


def log(msg):
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass
    print("[bookkor-dl] %s" % msg, flush=True)


def load_config(path):
    cfg = {
        "library_root": "/media/bookkor",
        "cookie": "",
        "host": "",
        "make_txt": True,
        "komga_url": "",
        "komga_api_key": "",
        "komga_library_id": "",
    }
    try:
        with open(path, encoding="utf-8") as f:
            cfg.update(json.load(f))
    except FileNotFoundError:
        log("config not found, using defaults: %s" % path)
    return cfg


def make_opener(cfg, base_dir):
    jar = http.cookiejar.MozillaCookieJar(os.path.join(base_dir, "cookies.txt"))
    try:
        jar.load(ignore_discard=True, ignore_expires=True)
    except (FileNotFoundError, OSError):
        pass
    if cfg.get("cookie"):
        for part in str(cfg["cookie"]).split(";"):
            part = part.strip()
            if "=" in part:
                k, v = part.split("=", 1)
                jar.set_cookie(http.cookiejar.Cookie(
                    version=0, name=k.strip(), value=v.strip(),
                    port=None, port_specified=False,
                    domain=".bookkor.com", domain_specified=True, domain_initial_dot=True,
                    path="/", path_specified=True, secure=False, expires=None, discard=False,
                    comment=None, comment_url=None, rest={}))
    op = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
    op.addheaders = [("User-Agent", UA), ("Accept-Language", "ko-KR,ko;q=0.9")]
    return op, jar


def fetch(op, url, referer=None, timeout=30):
    req = urllib.request.Request(url)
    if referer:
        req.add_header("Referer", referer)
    with op.open(req, timeout=timeout) as resp:
        return resp.geturl(), resp.read().decode("utf-8", "replace")


def is_captcha(page):
    head = page[:4000]
    return any(m in head for m in CAPTCHA_MARKS)


def detect_host(op, cfg):
    if cfg.get("host"):
        return str(cfg["host"])
    for h in PROBE_HOSTS:
        try:
            final, _ = fetch(op, "https://%s/" % h)
            net = urllib.parse.urlsplit(final).netloc
            if re.fullmatch(r"(?:\d{2,3}\.)?bookkor\.com", net) and "www." not in net:
                if not net.startswith("bookkor.com"):
                    return net
        except Exception:
            continue
    return "bookkor.com"


def app_props(page):
    m = APPJSON_RE.search(page)
    if not m:
        raise RuntimeError("app JSON not found (captcha or layout change?)")
    return json.loads(m.group(1))["props"]


def parse_series(op, host, slug):
    """returns (comic_meta, [(n, ep_id, ep_slug, ep_title, date), ...] ascending)"""
    eps, comic, total = [], {}, 0
    page_no = 0
    while True:
        page_no += 1
        url = "https://%s/%s" % (host, urllib.parse.quote(slug))
        if page_no > 1:
            url += "?page=%d" % page_no
        _, page = fetch(op, url)
        if is_captcha(page):
            raise RuntimeError("북코 캡챠에 막혔습니다. 브라우저에서 한 번 접속해 통과하거나 config.json의 cookie를 갱신하세요.")
        props = app_props(page)
        comic = props.get("comic") or comic
        total = int(props.get("episodesTotal") or 0) or total
        batch = props.get("episodes") or []
        # 목록은 최신순(desc)으로 온다. id 기준 중복 제거하며 모은 뒤 오래된 순으로 뒤집는다.
        for item in batch:
            try:
                ep_id, ep_title, ep_slug = int(item[0]), str(item[1]), str(item[2])
            except (TypeError, ValueError, IndexError):
                continue
            if all(ep_id != e[1] for e in eps):
                eps.append((0, ep_id, ep_slug, ep_title, str(item[3]) if len(item) > 3 else ""))
        last_page = (props.get("epPages") or {}).get("last") or 1
        if len(eps) >= total or page_no >= int(last_page) or not batch:
            break
    eps = [((i + 1),) + e[1:] for i, e in enumerate(reversed(eps))]
    return comic, eps


def parse_episode_text(op, host, series_slug, ep_slug):
    url = "https://%s/%s/%s" % (host, urllib.parse.quote(series_slug), urllib.parse.quote(ep_slug))
    _, page = fetch(op, url, referer="https://%s/%s" % (host, urllib.parse.quote(series_slug)))
    if is_captcha(page):
        raise RuntimeError("북코 캡챠에 막혔습니다 (%s)." % ep_slug)
    m = ARTICLE_RE.search(page)
    if not m:
        raise RuntimeError("본문(article.novel-reader)을 찾지 못했습니다: %s" % url)
    frag = m.group(1)
    frag = re.sub(r'<br\s*/?>', "\n", frag, flags=re.I)
    frag = re.sub(r'</(p|div|h\d|li)>', "\n", frag, flags=re.I)
    text = htmlmod.unescape(re.sub(r"<[^>]+>", "", frag))
    text = re.sub(r"[ \t]+\n", "\n", text)
    return re.sub(r"\n{3,}", "\n\n", text).strip()


def safe_name(name, fallback="untitled"):
    name = re.sub(r'[\\/:*?"<>|-‏]', " ", str(name or "")).strip()
    name = re.sub(r"\s{2,}", " ", name)
    return (name[:120] or fallback).strip(". ")


def write_txt(path, title, text):
    with open(path, "w", encoding="utf-8") as f:
        f.write("%s\n\n%s\n" % (title, text))


def write_epub(path, title, author, chapter_title, text):
    ident = "urn:uuid:" + str(uuid.uuid5(uuid.NAMESPACE_URL, (title or "") + "|" + (chapter_title or "")))
    esc = htmlmod.escape
    body = "".join("<p>%s</p>" % esc(ln) for ln in text.split("\n") if ln.strip()) or "<p> </p>"
    xhtml = (
        '<?xml version="1.0" encoding="utf-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="ko"><head><title>%s</title></head>'
        '<body><h2>%s</h2>%s</body></html>' % (esc(chapter_title), esc(chapter_title), body))
    opf = (
        '<?xml version="1.0" encoding="utf-8"?>'
        '<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="bookid">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:identifier id="bookid">%s</dc:identifier>'
        '<dc:title>%s</dc:title><dc:language>ko</dc:language>'
        '<dc:creator>%s</dc:creator>'
        '<meta name="cover" content="cover"/>'
        '</metadata>'
        '<manifest><item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/>'
        '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/></manifest>'
        '<spine toc="ncx"><itemref idref="c1"/></spine></package>') % (
        esc(ident), esc("%s - %s" % (title, chapter_title)), esc(author or "unknown"))
    ncx = (
        '<?xml version="1.0" encoding="utf-8"?>'
        '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">'
        '<head><meta name="dtb:uid" content="%s"/></head>'
        '<docTitle><text>%s</text></docTitle>'
        '<navMap><navPoint id="c1" playOrder="1"><navLabel><text>%s</text></navLabel>'
        '<content src="c1.xhtml"/></navPoint></navMap></ncx>') % (esc(ident), esc(title), esc(chapter_title))
    tmp = path + ".tmp"
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        zi = zipfile.ZipInfo("mimetype")
        zi.compress_type = zipfile.ZIP_STORED
        z.writestr(zi, "application/epub+zip")
        z.writestr("META-INF/container.xml",
                   '<?xml version="1.0"?><container version="1.0" '
                   'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
                   '<rootfiles><rootfile full-path="OEBPS/content.opf" '
                   'media-type="application/oebps-package+xml"/></rootfiles></container>')
        z.writestr("OEBPS/content.opf", opf)
        z.writestr("OEBPS/toc.ncx", ncx)
        z.writestr("OEBPS/c1.xhtml", xhtml)
    os.replace(tmp, path)


def trigger_komga_scan(cfg, count):
    if not count or not cfg.get("komga_url"):
        return
    lib = str(cfg.get("komga_library_id") or "")
    if not lib:
        log("komga_library_id가 비어 있어 스캔 생략")
        return
    url = cfg["komga_url"].rstrip("/") + "/api/v1/libraries/%s/scan" % lib
    req = urllib.request.Request(url, data=b"", method="POST")
    req.add_header("X-API-Key", cfg.get("komga_api_key", ""))
    try:
        with urllib.request.urlopen(req, timeout=15):
            log("Komga 라이브러리 %s 스캔 요청 완료" % lib)
    except Exception as exc:
        log("Komga 스캔 요청 실패: %s" % exc)


def run_series(op, jar, cfg, state, seed, dry=False):
    slug = seed["slug"]
    host = detect_host(op, cfg)
    comic, eps = parse_series(op, host, slug)
    title = safe_name(comic.get("title") or slug)
    author = str(comic.get("author") or "")
    series_dir = os.path.join(cfg["library_root"], title)
    st = state.setdefault(slug, {"title": title, "done": {}})
    st["title"] = title
    log("시리즈: %s (작가 %s) 총 %d화" % (title, author or "?", len(eps)))
    saved = 0
    for n, ep_id, ep_slug, ep_title, date in eps:
        key = str(ep_id)
        if key in st["done"]:
            continue
        base = "%04d %s" % (n, safe_name(ep_title, "ep" + key))
        epub_path = os.path.join(series_dir, base + ".epub")
        if os.path.exists(epub_path):
            st["done"][key] = base
            continue
        try:
            text = parse_episode_text(op, host, slug, ep_slug)
        except Exception as exc:
            log("  회차 %s 실패: %s" % (base, exc))
            if "캡챠" in str(exc):
                break
            continue
        log("  저장: %s (%d자)" % (base, len(text)))
        if not dry:
            os.makedirs(series_dir, exist_ok=True)
            write_epub(epub_path, title, author, ep_title, text)
            if cfg.get("make_txt", True):
                write_txt(os.path.join(series_dir, base + ".txt"), "%s %s" % (title, ep_title), text)
            st["done"][key] = base
            saved += 1
        try:
            jar.save(ignore_discard=True, ignore_expires=True)
        except OSError:
            pass
    return saved


def main():
    ap = argparse.ArgumentParser(description="Bookkor downloader (see header comment)")
    ap.add_argument("--config", default="/opt/bookkor-dl/config.json")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    base_dir = os.path.dirname(os.path.abspath(args.config))
    cfg = load_config(args.config)
    if not cfg.get("dry") and not cfg.get("library_root"):
        sys.exit("library_root is required in config.json")
    os.makedirs(cfg["library_root"], exist_ok=True)

    seeds_path = os.path.join(base_dir, "seeds.txt")
    seeds = []
    try:
        with open(seeds_path, encoding="utf-8") as f:
            for line in f:
                line = line.split("#", 1)[0].strip()
                if not line:
                    continue
                path = urllib.parse.urlsplit(line).path if line.startswith("http") else line
                slug = path.strip("/").split("/")[0]
                if slug:
                    seeds.append({"slug": urllib.parse.unquote(slug)})
    except FileNotFoundError:
        log("seeds.txt가 없습니다: %s (북코 작품 URL을 한 줄에 하나씩)" % seeds_path)
        return

    state_path = os.path.join(base_dir, "state.json")
    state = {}
    try:
        with open(state_path, encoding="utf-8") as f:
            state = json.load(f)
    except (FileNotFoundError, ValueError):
        pass

    op, jar = make_opener(cfg, base_dir)
    total = 0
    for seed in seeds:
        try:
            total += run_series(op, jar, cfg, state, seed, dry=args.dry_run)
        except Exception as exc:
            log("시리즈 %s 실패: %s" % (seed["slug"], exc))
        with open(state_path, "w", encoding="utf-8") as f:
            json.dump(state, f, ensure_ascii=False, indent=1)
    log("완료: 새 회차 %d개" % total)
    trigger_komga_scan(cfg, total)


if __name__ == "__main__":
    main()
