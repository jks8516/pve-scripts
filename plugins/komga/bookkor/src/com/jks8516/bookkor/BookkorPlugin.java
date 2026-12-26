package com.jks8516.bookkor;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.gotson.komga.infrastructure.plugin.api.KomgaPluginType;
import org.gotson.komga.infrastructure.plugin.api.MetadataProviderPlugin;
import org.gotson.komga.infrastructure.plugin.api.PluginAuthor;
import org.gotson.komga.infrastructure.plugin.api.PluginContext;
import org.gotson.komga.infrastructure.plugin.api.PluginMetadataDetails;
import org.gotson.komga.infrastructure.plugin.api.PluginSearchResult;

import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Komga (fork) metadata plugin for Bookkor (bookkor.com).
 *
 * Bookkor renders every page server-side and embeds a JSON blob in
 * <script data-page="app"> - search results arrive at "/?keyword=..." as
 * props.comics.data[], series data at "/<slug>" as props.comic/props.episodes.
 * The bot-protection captcha is per-session: pass a browser session cookie via
 * the plugin config ("cookie") if searches return nothing.
 */
public class BookkorPlugin implements MetadataProviderPlugin {

    private static final ObjectMapper MAPPER = new ObjectMapper();
    private static final Pattern APP_JSON =
        Pattern.compile("<script[^>]+data-page=\"app\"[^>]*>(.*?)</script>", Pattern.DOTALL);
    private static final List<String> PROBE_HOSTS =
        List.of("020.bookkor.com", "026.bookkor.com", "001.bookkor.com");

    private PluginContext context;
    private final HttpClient http = HttpClient.newBuilder()
        .followRedirects(HttpClient.Redirect.NORMAL)
        .connectTimeout(Duration.ofSeconds(15))
        .build();
    private volatile String cachedHost;

    @Override public String getId() { return "bookkor"; }
    @Override public String getName() { return "Bookkor"; }
    @Override public String getVersion() { return "1.0.0"; }
    @Override public String getAuthor() { return "jks8516"; }
    @Override public String getDescription() {
        return "북코(Bookkor) 웹소설 검색. 시리즈 페이지의 서버 렌더 JSON을 사용합니다. "
             + "검색이 계속 비면 config의 cookie에 브라우저 세션 쿠키를 넣으세요.";
    }
    @Override public KomgaPluginType getType() { return KomgaPluginType.METADATA; }

    @Override public String getConfigSchema() {
        return """
        {
          "type": "object",
          "properties": {
            "cookie": { "type": "string", "title": "Session cookie (선택, 캡챠 통과 세션)" },
            "host":   { "type": "string", "title": "호스트 고정 (선택, 예: 027.bookkor.com)" }
          }
        }""";
    }

    @Override
    public void initialize(org.gotson.komga.infrastructure.plugin.api.PluginContext context) {
        this.context = context;
        context.info("Bookkor plugin initialized");
    }

    @Override public void shutdown() { }

    @Override
    public List<PluginSearchResult> search(String query) {
        List<PluginSearchResult> out = new ArrayList<>();
        try {
            String url = "https://" + host() + "/?keyword="
                + URLEncoder.encode(query, StandardCharsets.UTF_8);
            JsonNode props = appProps(fetch(url, null));
            for (JsonNode item : props.path("comics").path("data")) {
                String slug = item.path("slug").asText("");
                if (slug.isEmpty()) continue;
                out.add(new PluginSearchResult(
                    slug,
                    item.path("title").asText(slug),
                    null,
                    coverUrl(props, item.path("thumbnail").asText("")),
                    null,
                    null,
                    item.path("completed_at").isNull() || item.path("completed_at").asText("").isEmpty()
                        ? "ongoing" : "completed",
                    splitTags(item.path("tags_string").asText(""))));
            }
        } catch (Exception e) {
            warn("search failed: " + e.getMessage());
        }
        return out;
    }

    @Override
    public PluginMetadataDetails getMetadata(String externalId) {
        try {
            JsonNode props = appProps(fetch("https://" + host() + "/" + encPath(externalId), null));
            JsonNode comic = props.path("comic");
            if (comic.isMissingNode()) return null;
            String desc = cleanHtml(comic.path("description").asText(""));
            List<PluginAuthor> authors = new ArrayList<>();
            String author = comic.path("author").asText("");
            if (!author.isEmpty()) authors.add(new PluginAuthor(author, "writer"));
            List<String> tags = splitTags(comic.path("tags_string").asText(""));
            return new PluginMetadataDetails(
                comic.path("title").asText(externalId), null, desc, null, null,
                comic.path("published_at").asText(""),
                authors, tags, tags, "ko",
                comic.path("completed_at").isNull() || comic.path("completed_at").asText("").isEmpty()
                    ? "ongoing" : "completed",
                coverUrl(props, comic.path("thumbnail").asText("")),
                Collections.emptyMap());
        } catch (Exception e) {
            warn("getMetadata failed: " + e.getMessage());
            return null;
        }
    }

    // ------------------------------------------------------------------ http

    private String host() throws Exception {
        Map<String, String> cfg = context != null ? context.getConfig() : Map.of();
        String fixed = cfg.getOrDefault("host", "");
        if (!fixed.isBlank()) return fixed.trim();
        String c = cachedHost;
        if (c != null) return c;
        for (String probe : PROBE_HOSTS) {
            try {
                HttpResponse<String> r = send("https://" + probe + "/", null);
                String h = r.uri().getHost();
                if (h != null && h.matches("\\d{2,3}\\.bookkor\\.com")) {
                    cachedHost = h;
                    return h;
                }
            } catch (Exception ignore) { }
        }
        return "bookkor.com";
    }

    private HttpResponse<String> send(String url, String referer) throws Exception {
        HttpRequest.Builder b = HttpRequest.newBuilder(URI.create(url))
            .timeout(Duration.ofSeconds(30))
            .header("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/131.0")
            .header("Accept-Language", "ko-KR,ko;q=0.9")
            .GET();
        if (referer != null) b.header("Referer", referer);
        String cookie = context != null ? context.getConfig().getOrDefault("cookie", "") : "";
        if (!cookie.isBlank()) b.header("Cookie", cookie.trim());
        return http.send(b.build(), HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
    }

    private String fetch(String url, String referer) throws Exception {
        HttpResponse<String> r = send(url, referer);
        String body = r.body();
        String head = body.substring(0, Math.min(body.length(), 4000));
        if (head.contains("확인 중") || head.contains("자동 수집")) {
            throw new IllegalStateException("북코 캡챠에 막힘 - config의 cookie를 갱신하세요");
        }
        return body;
    }

    private JsonNode appProps(String page) throws Exception {
        Matcher m = APP_JSON.matcher(page);
        if (!m.find()) throw new IllegalStateException("app JSON 없음 (캡챠 또는 구조 변경?)");
        return MAPPER.readTree(m.group(1)).path("props");
    }

    // ------------------------------------------------------------------ misc

    private String coverUrl(JsonNode props, String thumb) {
        if (thumb == null || thumb.isEmpty()) return null;
        String domain = props.path("image_domain").asText("");
        if (domain.isEmpty()) domain = "https://image.bookkor.com";
        return domain.replaceAll("/+$", "") + "/" + encPath(thumb);
    }

    private static List<String> splitTags(String s) {
        List<String> out = new ArrayList<>();
        for (String t : s.split(",")) {
            String tag = t.trim();
            if (!tag.isEmpty()) out.add(tag);
        }
        return out;
    }

    private static String cleanHtml(String s) {
        return s.replaceAll("(?i)<br\\s*/?>", "\n")
                .replaceAll("<[^>]+>", "")
                .replace("&nbsp;", " ")
                .replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">")
                .trim();
    }

    private static String encPath(String s) {
        StringBuilder sb = new StringBuilder();
        for (String seg : s.split("/")) {
            if (sb.length() > 0) sb.append('/');
            sb.append(URLEncoder.encode(seg, StandardCharsets.UTF_8).replace("+", "%20"));
        }
        return sb.toString();
    }

    private void warn(String msg) {
        if (context != null) context.warn(msg);
    }
}
