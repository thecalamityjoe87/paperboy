/*
 * Copyright (C) 2025  Isaac Joseph <calamityjoe87@gmail.com>
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

using GLib;
using Gee;

/*
 * Reader-view article extraction: fetches an article's HTML and pulls out
 * its title/byline/hero image/body text using a small Readability-style
 * heuristic (find the DOM container with the highest paragraph-text
 * density, low link density) rather than a full browser render.
 */

public enum ArticleBlockKind { TEXT, IMAGE, VIDEO_FILE, VIDEO_EMBED, VIDEO_LINK }

// One piece of article body content in document order. TEXT carries
// `text`; IMAGE carries `image_url`; VIDEO_FILE carries `video_url` (the
// playable media file) and optionally `image_url` as its poster;
// VIDEO_EMBED carries `video_url` (the provider's embed page URL);
// VIDEO_LINK carries `video_url` (a watch-page URL for a proprietary
// in-house player we can't play inline) and optionally `image_url` as its
// thumbnail - rendered as a "watch on site" card that opens the live page.
public class ArticleBlock : GLib.Object {
    public ArticleBlockKind kind;
    public string? text;
    public string? image_url;
    public string? video_url;
}

public class ExtractedArticle : GLib.Object {
    public string title { get; set; default = ""; }
    public string? author { get; set; default = null; }
    public string? published { get; set; default = null; }
    public string? hero_image_url { get; set; default = null; }
    public string? site_name { get; set; default = null; }
    // The site's own reading time (Yoast meta tags or JSON-LD timeRequired), 0 if none.
    public int reported_minutes { get; set; default = 0; }
    public Gee.ArrayList<ArticleBlock> blocks;
    public bool success { get; set; default = false; }

    public ExtractedArticle() {
        blocks = new Gee.ArrayList<ArticleBlock>();
    }
}

public delegate void ArticleExtractedCallback(ExtractedArticle article);

public class ArticleExtractorService : GLib.Object {

    // allow_rendered_fallback gates the WebKit/Readability fallback below -
    // each hidden WebView it opens is expensive and uncapped, so background,
    // best-effort callers (e.g. thumbnail backfill) should pass false and
    // just accept whatever the plain fetch found.
    // background: the reader didn't ask for this article, so leave sites that object alone.
    public static void extract_async(string url, bool allow_rendered_fallback, owned ArticleExtractedCallback on_done, bool background = false) {
        new Thread<void*>("article-extract", () => {
            // Google News links only redirect via JS, so decode them up front.
            string target_url = url;
            if (GoogleNewsUrlResolver.is_google_news_url(url)) {
                target_url = GoogleNewsUrlResolver.resolve_sync(url) ?? url;
            }

            if (background && UrlUtils.blocks_background_fetches(target_url)) {
                Idle.add(() => {
                    on_done(new ExtractedArticle());
                    return false;
                });
                return null;
            }

            string? html = fetch_html_sync(target_url);
            // Only a reader-view load is worth fetching the article's other pages for.
            var result = html != null ? parse_html(html, target_url, allow_rendered_fallback) : new ExtractedArticle();
            // An undecoded Google News page's og:image is just Google's logo.
            if (GoogleNewsUrlResolver.is_google_news_url(target_url)) result.hero_image_url = null;

            Idle.add(() => {
                if (result.success || !allow_rendered_fallback) {
                    record_reading_time(url, result, result.reported_minutes);
                    on_done(result);
                    return false;
                }

                // The plain fetch didn't get us a readable article - this
                // is what a consent wall/interstitial, a JS-only-hydrated
                // page, an active anti-bot challenge (e.g. DataDome), or
                // our own density heuristic picking the wrong container
                // all look like from here. Rather than guess which one it
                // is, fall back to actually loading the page in a hidden
                // WebKit view and running Mozilla's real Readability
                // algorithm against the live rendered DOM.
                RenderedPageFetcher.fetch_async(target_url, (readability_result) => {
                    var rendered_result = readability_result != null ? build_article_from_readability(readability_result, target_url, result.hero_image_url) : null;
                    var final_result = rendered_result != null && rendered_result.success ? rendered_result : result;
                    record_reading_time(url, final_result, result.reported_minutes);
                    on_done(final_result);
                });
                return false;
            });
            return null;
        });
    }

    private static void record_reading_time(string url, ExtractedArticle article, int reported_minutes) {
        if (!article.success) return;
        int minutes = reported_minutes;
        if (minutes <= 0) {
            int words = 0;
            foreach (var block in article.blocks) {
                if (block.kind == ArticleBlockKind.TEXT && block.text != null) words += ArticleReadingTimeCache.count_words(block.text);
            }
            if (words < 50) return;
            minutes = ArticleReadingTimeCache.minutes_for_words(words);
        }
        ArticleReadingTimeCache.get_instance().set_minutes(url, minutes);
    }

    private static string? fetch_html_sync(string url) {
        var client = Paperboy.HttpClientUtils.get_default();
        var options = new Paperboy.HttpClientUtils.RequestOptions().with_browser_headers().with_timeout(Paperboy.HttpClientUtils.TIMEOUT_SLOW);
        var response = client.fetch_sync(url, options);
        if (!response.is_success() || response.body == null) return null;

        string html = response.get_body_string() ?? "";
        return html.length > 0 ? html : null;
    }

    public static ExtractedArticle parse_html(string html, string url, bool follow_pages = false) {
        var article = new ExtractedArticle();

        extract_meta(html, article);
        if (article.reported_minutes <= 0) article.reported_minutes = json_ld_time_required_minutes(html);

        article.blocks = guess_body(html, url, article.hero_image_url, false);
        if (count_words(article.blocks) < THIN_WORDS) {
            var relaxed = guess_body(html, url, article.hero_image_url, true);
            if (count_words(relaxed) > count_words(article.blocks) * CLEARLY_MORE) article.blocks = relaxed;
        }
        apply_site_rules(html, url, article, follow_pages);

        int text_block_count = count_text_blocks(article);

        // A near-empty result here usually isn't a truly empty page - it's
        // a consent wall/interstitial replacing the real page, or a
        // JS-hydrated site that never puts real <p> text in the raw HTML
        // at all. Most sites doing either still publish the clean article
        // text as schema.org JSON-LD for search engines regardless, so try
        // that before giving up and showing the reader-view error screen.
        if (text_block_count < 2) {
            if (try_extract_from_json_ld(html, article)) {
                text_block_count = count_text_blocks(article);
            }
        }

        // Some sites' DOM content extracts fine but don't expose author/date
        // via <meta> tags at all (e.g. Business Insider) - schema.org
        // JSON-LD still carries them, so backfill just those two fields
        // regardless of how well the body content itself already extracted.
        backfill_author_and_date_from_json_ld(html, article);

        bool has_video = add_lead_video(html, url, article);

        if (article.title.length == 0 && text_block_count == 0) {
            article.success = false;
        } else {
            // A video-only watch page has no body text but is still worth showing.
            article.success = text_block_count > 0 || has_video;
        }
        return article;
    }

    // Fewer words than this is a teaser, or the wrong part of the page.
    private const int THIN_WORDS = 150;
    // How many times more text a fallback has to find to replace what's already there.
    private const double CLEARLY_MORE = 1.5;

    // The page's densest stretch of paragraphs. `relaxed` is the second try, for pages
    // whose markup hides the article from the first.
    private static Gee.ArrayList<ArticleBlock> guess_body(string html, string url, string? hero_image_url, bool relaxed) {
        var blocks = new Gee.ArrayList<ArticleBlock>();
        int opts = Html.ParserOption.RECOVER | Html.ParserOption.NOERROR | Html.ParserOption.NOWARNING | Html.ParserOption.NONET;
        // Force UTF-8 explicitly rather than letting libxml2 auto-detect
        // from the page's own (sometimes wrong, or absent) <meta charset>
        // declaration - HttpClientUtils/our own string handling already
        // treat the raw response as UTF-8, so if the parser second-guesses
        // that based on a stale/incorrect in-page declaration it can
        // mis-decode already-correct UTF-8 bytes (typical symptom: curly
        // quotes/apostrophes turning into "â€œ"/"â€™"-style mojibake).
        Html.Doc* doc = Html.Doc.read_memory(html.to_utf8(), (int) html.length, url, "UTF-8", opts);
        if (doc == null) {
            return blocks;
        }

        Xml.Node* root = doc->get_root_element();
        if (root != null) {
            if (relaxed) relax_page(root);
            var scores = new Gee.HashMap<string, double?>();
            score_pass(root, scores);

            string? best_path = null;
            double best_score = 0;
            foreach (var entry in scores.entries) {
                if (entry.value > best_score) {
                    best_score = entry.value;
                    best_path = entry.key;
                }
            }

            if (best_path != null) best_path = widen_to_split_body(scores, best_path, best_score);
            debug("ArticleExtractor: %s: body container %s (score %.0f)", url, best_path ?? "(none)", best_score);
            if (best_path != null) {
                Xml.Node* container = find_node_by_path(root, best_path);
                if (container != null && container->children != null) {
                    var seen_video_urls = new Gee.HashSet<string>();
                    extract_content_nodes(container->children, blocks, url, hero_image_url, seen_video_urls);
                }
            }
        }

        delete doc;
        return blocks;
    }

    // Class names like "article-with-sidebar" or "layout--sidebar" on the element around the
    // whole article look like clutter to has_boilerplate_hint(). Whatever holds most of the
    // page's paragraphs isn't clutter, so this takes its name away. A comment section keeps its.
    private static void relax_page(Xml.Node* root) {
        normalize_body(root, null);
        int total = paragraph_text_length(root);
        Xml.Node* wrapper = root;
        while (wrapper != null) {
            Xml.Node* inner = null;
            for (Xml.Node* n = wrapper->children; n != null; n = n->next) {
                if (n->type == Xml.ElementType.ELEMENT_NODE && paragraph_text_length(n) * 2 > total) {
                    inner = n;
                    break;
                }
            }
            if (inner == null || inner->name.down() == "p") return;
            string names = ((inner->get_prop("class") ?? "") + " " + (inner->get_prop("id") ?? "")).down();
            if (names.contains("comment")) return;
            inner->unset_prop("class");
            inner->unset_prop("id");
            wrapper = inner;
        }
    }

    private static int paragraph_text_length(Xml.Node* node) {
        if (node->name.down() == "p") return node_text(node).length;
        int sum = 0;
        for (Xml.Node* n = node->children; n != null; n = n->next) {
            if (n->type == Xml.ElementType.ELEMENT_NODE && !is_skip_tag(n->name.down())) sum += paragraph_text_length(n);
        }
        return sum;
    }

    // For pages whose video isn't in the body markup, adds the page's lead video as the first block.
    // Returns whether the article has a video.
    private static bool add_lead_video(string html, string url, ExtractedArticle article) {
        foreach (var b in article.blocks) {
            if (b.kind != ArticleBlockKind.TEXT && b.kind != ArticleBlockKind.IMAGE) return true;
        }
        var block = detect_page_video(html, url);
        if (block == null) return false;
        block.image_url = article.hero_image_url;
        article.blocks.insert(0, block);
        return true;
    }

    // Site rules first (VideoEmbedResolver), then the standard signals publishers add for search engines
    // and social cards: schema.org VideoObject, twitter:player, og:video, and Brightcove's embed markup.
    // A player page is preferred over a raw media file, so the publisher's own player plays it.
    private static ArticleBlock? detect_page_video(string html, string url) {
        var embeds = new Gee.ArrayList<string>();
        var contents = new Gee.ArrayList<string>();
        collect_video_objects(html, embeds, contents);
        var meta = meta_values(html);

        var site_candidates = new Gee.ArrayList<string>();
        site_candidates.add(url);
        site_candidates.add_all(embeds);
        site_candidates.add_all(contents);
        foreach (var c in site_candidates) {
            if (VideoEmbedResolver.for_url(c) != null) return video_block(ArticleBlockKind.VIDEO_LINK, c);
        }
        string? site_lead = VideoEmbedResolver.lead_video_url_from_page(url, html);
        if (site_lead != null) return video_block(ArticleBlockKind.VIDEO_LINK, site_lead);

        var players = new Gee.ArrayList<string>();
        players.add_all(embeds);
        if (meta.has_key("twitter:player")) players.add(meta.get("twitter:player"));
        string og_type = meta.has_key("og:video:type") ? meta.get("og:video:type").down() : "";
        foreach (var key in new string[] { "og:video:secure_url", "og:video:url", "og:video" }) {
            if (meta.has_key(key) && (og_type == "text/html" || og_type == "")) players.add(meta.get(key));
        }
        string? brightcove = brightcove_player_url(html);
        if (brightcove != null) players.add(brightcove);
        foreach (var p in players) {
            if (is_player_page(p, url)) return video_block(ArticleBlockKind.VIDEO_EMBED, p);
        }

        var files = new Gee.ArrayList<string>();
        files.add_all(contents);
        files.add_all(embeds);
        foreach (var key in new string[] { "og:video:secure_url", "og:video:url", "og:video" }) {
            if (meta.has_key(key)) files.add(meta.get(key));
        }
        foreach (var f in files) {
            if (f.has_prefix("https://") && VideoEmbedResolver.is_media_file(f)) return video_block(ArticleBlockKind.VIDEO_FILE, f);
        }
        return null;
    }

    private static ArticleBlock video_block(ArticleBlockKind kind, string video_url) {
        return new ArticleBlock() { kind = kind, video_url = video_url };
    }

    // An https page other than the article itself (some sites point og:video back at the article).
    private static bool is_player_page(string candidate, string page_url) {
        if (!candidate.has_prefix("https://") || VideoEmbedResolver.is_media_file(candidate)) return false;
        return candidate.split("#")[0].replace("http://", "https://") != page_url.split("#")[0].replace("http://", "https://");
    }

    // Brightcove's standard embed markup: <video-js data-account=.. data-player=.. data-video-id=..>.
    private static string? brightcove_player_url(string html) {
        try {
            GLib.MatchInfo mi;
            if (new GLib.Regex("<(?:video-js|video|div)\\b[^>]*\\bdata-account=[\"'](\\d+)[\"'][^>]*>").match(html, 0, out mi)) {
                string tag = mi.fetch(0);
                string account = mi.fetch(1);
                string player = stripHtmlUtils.extract_attr(tag, "data-player");
                string video_id = stripHtmlUtils.extract_attr(tag, "data-video-id");
                if (video_id.length > 0 && GLib.Regex.match_simple("^[A-Za-z0-9_:-]+$", video_id)) {
                    return "https://players.brightcove.net/%s/%s_default/index.html?videoId=%s".printf(
                        account, player.length > 0 ? player : "default", GLib.Uri.escape_string(video_id, null, false));
                }
            }
        } catch (GLib.RegexError e) {
        }
        return null;
    }

    // First value of each <meta> name/property, entity-decoded.
    private static Gee.HashMap<string, string> meta_values(string html) {
        var values = new Gee.HashMap<string, string>();
        string lower = html.down();
        int pos = 0;
        while ((pos = lower.index_of("<meta", pos)) >= 0) {
            int end = lower.index_of(">", pos);
            if (end < 0) break;
            string tag = html.substring(pos, end - pos + 1);
            string key = stripHtmlUtils.extract_attr(tag, "property").down();
            if (key.length == 0) key = stripHtmlUtils.extract_attr(tag, "name").down();
            string content = stripHtmlUtils.extract_attr(tag, "content").strip();
            if (key.length > 0 && content.length > 0 && !values.has_key(key)) values.set(key, stripHtmlUtils.strip_html(content));
            pos = end + 1;
        }
        return values;
    }

    // embedUrl and contentUrl of every schema.org VideoObject; publishers disagree on which holds what.
    private static void collect_video_objects(string html, Gee.ArrayList<string> embeds, Gee.ArrayList<string> contents) {
        if (!html.contains("VideoObject")) return;
        foreach (var raw in find_json_ld_scripts(html)) {
            try {
                var parser = new Json.Parser();
                parser.load_from_data(raw);
                collect_video_object_urls(parser.get_root(), embeds, contents);
            } catch (GLib.Error e) {
            }
        }
    }

    private static void collect_video_object_urls(Json.Node? node, Gee.ArrayList<string> embeds, Gee.ArrayList<string> contents) {
        if (node == null) return;
        if (node.get_node_type() == Json.NodeType.ARRAY) {
            foreach (var el in node.get_array().get_elements()) collect_video_object_urls(el, embeds, contents);
            return;
        }
        if (node.get_node_type() != Json.NodeType.OBJECT) return;
        var obj = node.get_object();
        var type_node = obj.get_member("@type");
        if (type_node != null && type_node.get_node_type() == Json.NodeType.VALUE && type_node.get_value_type() == typeof(string)
            && type_node.get_string() == "VideoObject") {
            string? e = json_string_member(obj, "embedUrl");
            if (e != null) embeds.add(e);
            string? c = json_string_member(obj, "contentUrl");
            if (c != null) contents.add(c);
        }
        foreach (var member in obj.get_members()) {
            var child = obj.get_member(member);
            if (child.get_node_type() == Json.NodeType.OBJECT || child.get_node_type() == Json.NodeType.ARRAY) collect_video_object_urls(child, embeds, contents);
        }
    }

    private static string? json_string_member(Json.Object obj, string key) {
        var v = obj.get_member(key);
        if (v == null || v.get_node_type() != Json.NodeType.VALUE || v.get_value_type() != typeof(string)) return null;
        return v.get_string();
    }

    private static int count_text_blocks(ExtractedArticle article) {
        int count = 0;
        foreach (var b in article.blocks) {
            if (b.kind == ArticleBlockKind.TEXT) count++;
        }
        return count;
    }

    // Readability.js already found the right container and stripped the
    // boilerplate around it, so this skips score_pass/find_node_by_path
    // entirely and reuses extract_content_nodes directly on its cleaned
    // output - the same image/video/data-video-id handling as the normal
    // path, just fed a different (already-narrowed) piece of DOM.
    private static ExtractedArticle build_article_from_readability(ReadabilityResult result, string url, string? fallback_hero_image_url = null) {
        var article = new ExtractedArticle();

        string? title = result.title;
        article.title = title != null ? stripHtmlUtils.strip_html(title) : "";
        // Readability's byline sometimes pulls in surrounding nav/social
        // markup as extra whitespace-separated lines (e.g. a "Social Links
        // Navigation" chunk) - keep only the first line, which is
        // consistently the real byline text in practice.
        if (result.byline != null) {
            string first_line = stripHtmlUtils.strip_html(result.byline.split("\n")[0]);
            article.author = first_line.length > 0 ? first_line : null;
        }
        article.site_name = result.site_name != null ? stripHtmlUtils.strip_html(result.site_name) : null;
        article.published = result.published;

        if (result.content_html.length == 0) {
            article.success = false;
            return article;
        }

        // Determine the real hero image up front - the live rendered page's
        // own og:image (result.lead_image_url), reflecting whatever
        // actually loaded in the WebView (the only successful fetch at all
        // on sites whose static HTML is bot-walled, e.g. PBS NewsHour's AWS
        // WAF challenge), falling back to fallback_hero_image_url (the
        // plain static-HTML fetch's own og:image scrape). Knowing this
        // before extracting body content lets extract_content_nodes dedupe
        // it out of the body flow the same way the non-Readability path
        // does, rather than blindly promoting whichever image happens to be
        // first in document order (which isn't always the actual hero, and
        // previously left real duplicates in the body untouched).
        article.hero_image_url = result.lead_image_url ?? fallback_hero_image_url;

        int opts = Html.ParserOption.RECOVER | Html.ParserOption.NOERROR | Html.ParserOption.NOWARNING | Html.ParserOption.NONET;
        Html.Doc* doc = Html.Doc.read_memory(result.content_html.to_utf8(), (int) result.content_html.length, url, "UTF-8", opts);
        if (doc == null) {
            article.success = article.title.length > 0;
            return article;
        }

        Xml.Node* root = doc->get_root_element();
        if (root != null && root->children != null) {
            var seen_video_urls = new Gee.HashSet<string>();
            extract_content_nodes(root->children, article.blocks, url, article.hero_image_url, seen_video_urls);
        }
        delete doc;

        // No hero image known ahead of time (e.g. Substack pages, where the
        // hero photo is a JS-driven banner absent from both og:image and
        // the cleaned content) - fall back to promoting whichever image
        // came first in the body, same as before.
        if (article.hero_image_url == null) {
            for (int i = 0; i < article.blocks.size; i++) {
                if (article.blocks[i].kind == ArticleBlockKind.IMAGE) {
                    article.hero_image_url = article.blocks[i].image_url;
                    article.blocks.remove_at(i);
                    break;
                }
            }
        }

        article.success = count_text_blocks(article) > 0;
        return article;
    }

    // ---- JSON-LD fallback (schema.org Article/NewsArticle) ----

    // Finds every <script type="application/ld+json"> block's raw content.
    // Manual scanning (matching extract_meta's approach above) rather than
    // an XPath query, since some sites emit malformed JSON-LD that would
    // otherwise need its own separate lenient parser pass.
    private static Gee.ArrayList<string> find_json_ld_scripts(string html) {
        var results = new Gee.ArrayList<string>();
        string lower = html.down();
        int pos = 0;
        while ((pos = lower.index_of("application/ld+json", pos)) >= 0) {
            int tag_start = lower.last_index_of("<script", pos);
            int tag_end = lower.index_of(">", pos);
            if (tag_start < 0 || tag_end < 0) { pos += 1; continue; }
            int close = lower.index_of("</script>", tag_end);
            if (close < 0) { pos = tag_end + 1; continue; }
            string content = html.substring(tag_end + 1, close - (tag_end + 1)).strip();
            if (content.length > 0) results.add(content);
            pos = close + 9;
        }
        return results;
    }

    private static bool is_article_type(Json.Object obj) {
        if (!obj.has_member("@type")) return false;
        var type_node = obj.get_member("@type");
        var candidates = new Gee.ArrayList<string>();
        if (type_node.get_node_type() == Json.NodeType.VALUE) {
            string? v = type_node.get_string();
            if (v != null) candidates.add(v);
        } else if (type_node.get_node_type() == Json.NodeType.ARRAY) {
            foreach (var el in type_node.get_array().get_elements()) {
                if (el.get_node_type() == Json.NodeType.VALUE) {
                    string? v = el.get_string();
                    if (v != null) candidates.add(v);
                }
            }
        }
        foreach (var c in candidates) {
            string lower = c.down();
            if (lower.contains("article") || lower == "blogposting" || lower == "report") return true;
        }
        return false;
    }

    // JSON-LD publishers sometimes wrap the Article object in an array, or
    // in a top-level "@graph" list alongside unrelated schema (Organization,
    // BreadcrumbList, etc.) - walk whichever shape shows up for the first
    // object whose @type matches.
    private static Json.Object? find_article_object_in_node(Json.Node? node) {
        if (node == null) return null;
        if (node.get_node_type() == Json.NodeType.OBJECT) {
            var obj = node.get_object();
            if (is_article_type(obj)) return obj;
            if (obj.has_member("@graph")) {
                var found = find_article_object_in_node(obj.get_member("@graph"));
                if (found != null) return found;
            }
            return null;
        } else if (node.get_node_type() == Json.NodeType.ARRAY) {
            foreach (var el in node.get_array().get_elements()) {
                var found = find_article_object_in_node(el);
                if (found != null) return found;
            }
        }
        return null;
    }

    private static string? json_ld_author_name(Json.Node? node) {
        if (node == null) return null;
        if (node.get_node_type() == Json.NodeType.VALUE) return node.get_string();
        if (node.get_node_type() == Json.NodeType.OBJECT) {
            var obj = node.get_object();
            if (obj.has_member("name")) return obj.get_string_member("name");
        } else if (node.get_node_type() == Json.NodeType.ARRAY) {
            var arr = node.get_array();
            if (arr.get_length() > 0) return json_ld_author_name(arr.get_element(0));
        }
        return null;
    }

    private static string? json_ld_image_url(Json.Node? node) {
        if (node == null) return null;
        if (node.get_node_type() == Json.NodeType.VALUE) return node.get_string();
        if (node.get_node_type() == Json.NodeType.OBJECT) {
            var obj = node.get_object();
            if (obj.has_member("url")) return obj.get_string_member("url");
        } else if (node.get_node_type() == Json.NodeType.ARRAY) {
            var arr = node.get_array();
            if (arr.get_length() > 0) return json_ld_image_url(arr.get_element(0));
        }
        return null;
    }

    private static bool try_extract_from_json_ld(string html, ExtractedArticle article) {
        foreach (var raw in find_json_ld_scripts(html)) {
            Json.Object? candidate = null;
            try {
                var parser = new Json.Parser();
                parser.load_from_data(raw);
                candidate = find_article_object_in_node(parser.get_root());
            } catch (GLib.Error e) {
                continue;
            }
            if (candidate == null || !candidate.has_member("articleBody")) continue;

            string body = (candidate.get_string_member("articleBody") ?? "").strip();
            if (body.length < 100) continue;

            // articleBody is meant to be plain text per schema.org, but in
            // practice plenty of CMS pipelines populate it from the same
            // rich-text field as the live page without decoding it first -
            // strip_html both decodes any leftover entities (&rsquo; etc)
            // and drops any literal markup some sites do leave in there.
            var paragraphs = Regex.split_simple("\r\n\r\n|\n\n|\r\n|\n", body);
            bool added_any = false;
            foreach (var p in paragraphs) {
                string trimmed = stripHtmlUtils.strip_html(p);
                if (trimmed.length >= 20) {
                    article.blocks.add(new ArticleBlock() { kind = ArticleBlockKind.TEXT, text = trimmed });
                    added_any = true;
                }
            }
            if (!added_any) continue;

            if (article.title.length == 0 && candidate.has_member("headline")) {
                string? headline = candidate.get_string_member("headline");
                if (headline != null && headline.length > 0) article.title = stripHtmlUtils.strip_html(headline);
            }
            if (article.author == null && candidate.has_member("author")) {
                string? author_name = json_ld_author_name(candidate.get_member("author"));
                article.author = author_name != null ? stripHtmlUtils.strip_html(author_name) : null;
            }
            if (article.published == null && candidate.has_member("datePublished")) {
                article.published = candidate.get_string_member("datePublished");
            }
            if (article.hero_image_url == null && candidate.has_member("image")) {
                article.hero_image_url = json_ld_image_url(candidate.get_member("image"));
            }
            return true;
        }
        return false;
    }

    // Cheap metadata-only pass over JSON-LD, run unconditionally (unlike
    // try_extract_from_json_ld above, which only replaces content when the
    // DOM extraction came up short) - some sites' body content extracts
    // fine from the DOM but never expose author/date via <meta> tags at
    // all, while still publishing them in schema.org JSON-LD.
    private static void backfill_author_and_date_from_json_ld(string html, ExtractedArticle article) {
        if (article.author != null && article.published != null) return;
        foreach (var raw in find_json_ld_scripts(html)) {
            Json.Object? candidate = null;
            try {
                var parser = new Json.Parser();
                parser.load_from_data(raw);
                candidate = find_article_object_in_node(parser.get_root());
            } catch (GLib.Error e) {
                continue;
            }
            if (candidate == null) continue;

            if (article.author == null && candidate.has_member("author")) {
                string? author_name = json_ld_author_name(candidate.get_member("author"));
                if (author_name != null) article.author = stripHtmlUtils.strip_html(author_name);
            }
            if (article.published == null && candidate.has_member("datePublished")) {
                string? published = candidate.get_string_member("datePublished");
                if (published != null) article.published = published;
            }
            if (article.author != null && article.published != null) return;
        }
    }

    // "5 minutes" -> 5; "Less than a minute" -> 1; 0 if unrecognized.
    private static int parse_minutes_text(string text) {
        string t = text.strip().down();
        int value = 0;
        int i = 0;
        while (i < t.length && t[i].isdigit()) {
            value = value * 10 + (t[i] - '0');
            i++;
        }
        if (value > 0) return value < 600 ? value : 0;
        return t.contains("minute") ? 1 : 0;
    }

    // JSON-LD timeRequired as an ISO 8601 duration ("PT5M", "PT1H10M"), rounded up to minutes.
    private static int json_ld_time_required_minutes(string html) {
        if (!html.contains("timeRequired")) return 0;
        foreach (var raw in find_json_ld_scripts(html)) {
            Json.Object? candidate = null;
            try {
                var parser = new Json.Parser();
                parser.load_from_data(raw);
                candidate = find_article_object_in_node(parser.get_root());
            } catch (GLib.Error e) {
                continue;
            }
            if (candidate == null || !candidate.has_member("timeRequired")) continue;
            var node = candidate.get_member("timeRequired");
            if (node.get_value_type() != typeof(string)) continue;
            int minutes = parse_iso_duration_minutes(node.get_string());
            if (minutes > 0) return minutes;
        }
        return 0;
    }

    private static int parse_iso_duration_minutes(string duration) {
        string d = duration.strip().up();
        int t_idx = d.index_of("T");
        if (!d.has_prefix("P") || t_idx < 0) return 0;
        int seconds = 0;
        int number = 0;
        for (int i = t_idx + 1; i < d.length; i++) {
            char c = d[i];
            if (c.isdigit()) {
                number = number * 10 + (c - '0');
                continue;
            }
            if (c == '.') {
                // Drop fractional digits ("PT4M30.5S").
                while (i + 1 < d.length && d[i + 1].isdigit()) i++;
                continue;
            }
            if (c == 'H') seconds += number * 3600;
            else if (c == 'M') seconds += number * 60;
            else if (c == 'S') seconds += number;
            else return 0;
            number = 0;
        }
        if (seconds <= 0 || seconds >= 600 * 60) return 0;
        return (seconds + 59) / 60;
    }

    // ---- Meta tag extraction (title/author/date/image/site name) ----

    private static void extract_meta(string html, ExtractedArticle article) {
        string lower = html.down();
        int pos = 0;
        string? title_fallback = null;
        // Yoast pairs twitter:labelN ("Est. reading time") with twitter:dataN ("5 minutes").
        var twitter_labels = new Gee.HashMap<string, string>();
        var twitter_data = new Gee.HashMap<string, string>();

        while ((pos = lower.index_of("<meta", pos)) >= 0) {
            int end = lower.index_of(">", pos);
            if (end < 0) break;
            string tag = html.substring(pos, end - pos + 1);

            string name_attr = stripHtmlUtils.extract_attr(tag, "name").down();
            string prop_attr = stripHtmlUtils.extract_attr(tag, "property").down();
            string content = stripHtmlUtils.extract_attr(tag, "content").strip();

            if (content.length > 0) {
                if (article.title.length == 0 && (prop_attr == "og:title" || name_attr == "twitter:title")) {
                    article.title = stripHtmlUtils.strip_html(content);
                }
                if (article.author == null && (name_attr == "author" || prop_attr == "article:author" || name_attr == "twitter:creator")) {
                    string a = stripHtmlUtils.strip_html(content);
                    if (a.has_prefix("http://") == false && a.has_prefix("https://") == false && a.length > 0) {
                        article.author = a.has_prefix("@") ? a.substring(1) : a;
                    }
                }
                if (article.published == null && (prop_attr == "article:published_time" || name_attr == "pubdate" || name_attr == "publish-date" || name_attr == "date" || name_attr == "datepublished")) {
                    article.published = content;
                }
                if (article.hero_image_url == null && (prop_attr == "og:image" || name_attr == "twitter:image" || name_attr == "twitter:image:src")) {
                    // Entity-decode like the other meta fields above - image
                    // resizer URLs (e.g. Daily Beast's Akamai resizer) carry
                    // query strings, and an un-decoded "&amp;" between params
                    // gets sent to the server literally and 400s.
                    article.hero_image_url = stripHtmlUtils.strip_html(content);
                }
                if (article.site_name == null && prop_attr == "og:site_name") {
                    article.site_name = stripHtmlUtils.strip_html(content);
                }
                if (name_attr.has_prefix("twitter:label")) twitter_labels.set(name_attr.substring(13), content.down());
                if (name_attr.has_prefix("twitter:data")) twitter_data.set(name_attr.substring(12), content);
            }

            pos = end + 1;
        }

        foreach (var entry in twitter_labels.entries) {
            if (!entry.value.contains("reading time") || !twitter_data.has_key(entry.key)) continue;
            article.reported_minutes = parse_minutes_text(twitter_data.get(entry.key));
            break;
        }

        if (article.title.length == 0) {
            int t1 = lower.index_of("<title");
            if (t1 >= 0) {
                int t1end = lower.index_of(">", t1);
                int t2 = lower.index_of("</title>", t1end);
                if (t1end > t1 && t2 > t1end) {
                    title_fallback = stripHtmlUtils.strip_html(html.substring(t1end + 1, t2 - (t1end + 1))).strip();
                }
            }
            if (title_fallback != null) article.title = title_fallback;
        }

        if (article.published == null) {
            int jpos = lower.index_of("\"datepublished\"");
            if (jpos >= 0) {
                // Only treat this as a JSON "datePublished":"..." pair if a
                // colon directly follows (past whitespace) - otherwise this
                // is an unrelated match (e.g. an HTML `name="datePublished"`
                // attribute) and index_of(":", jpos) would instead find the
                // first colon inside some later, unrelated attribute's value
                // (ISO date strings contain colons themselves), silently
                // capturing raw markup between two unrelated quotes as the
                // "date".
                int k = jpos + "\"datepublished\"".length;
                while (k < lower.length && (lower[k] == ' ' || lower[k] == '\t' || lower[k] == '\n' || lower[k] == '\r'))
                    k++;
                if (k < lower.length && lower[k] == ':') {
                    int qstart = lower.index_of("\"", k + 1);
                    if (qstart > k) {
                        int qend = lower.index_of("\"", qstart + 1);
                        if (qend > qstart && html.length >= qend) {
                            string val = html.substring(qstart + 1, qend - (qstart + 1)).strip();
                            if (val.length > 0) article.published = val;
                        }
                    }
                }
            }
        }
    }

    // ---- Per-site rules ----

    private const int MAX_PAGES = 10;

    private static int count_words(Gee.List<ArticleBlock> blocks) {
        int words = 0;
        foreach (var block in blocks) {
            if (block.kind == ArticleBlockKind.TEXT && block.text != null) words += ArticleReadingTimeCache.count_words(block.text);
        }
        return words;
    }

    private static Html.Doc* parse_document(string html, string url) {
        int opts = Html.ParserOption.RECOVER | Html.ParserOption.NOERROR | Html.ParserOption.NOWARNING | Html.ParserOption.NONET;
        return Html.Doc.read_memory(html.to_utf8(), (int) html.length, url, "UTF-8", opts);
    }

    // Fills in what guessing missed on sites with their own rules: a thin body, the byline,
    // and the other pages of an article split over several.
    private static void apply_site_rules(string html, string url, ExtractedArticle article, bool follow_pages) {
        var rules = SiteRules.for_page(url, html);
        if (rules == null) return;
        string page = rules.prepare_html(html);
        Html.Doc* doc = parse_document(page, url);
        if (doc == null) return;

        string? single_page = SiteRules.find_link(doc, rules.single_page_links, url);
        string? next_page = SiteRules.find_link(doc, rules.next_page_links, url);
        if (article.title.length == 0) article.title = SiteRules.first_text(doc, rules.title) ?? "";
        if (article.author == null) article.author = SiteRules.first_text(doc, rules.author);
        if (article.published == null) article.published = SiteRules.first_text(doc, rules.date);

        int guessed_words = count_words(article.blocks);
        if (guessed_words < THIN_WORDS) {
            var found = body_by_rules(rules, doc, url, article.hero_image_url);
            debug("ArticleExtractor: %s: site rules found %d words, guessing %d", url, count_words(found), guessed_words);
            if (count_words(found) > guessed_words * CLEARLY_MORE) article.blocks = found;
        }
        delete doc;
        if (follow_pages) add_other_pages(rules, url, single_page, next_page, article);
    }

    private static void add_other_pages(SiteRules rules, string url, string? single_page, string? first_next, ExtractedArticle article) {
        if (single_page != null && single_page != url) {
            string? html = fetch_html_sync(single_page);
            var whole = html != null ? parse_html(html, single_page) : null;
            if (whole != null && count_words(whole.blocks) > count_words(article.blocks)) {
                article.blocks = whole.blocks;
                return;
            }
        }

        var visited = new Gee.HashSet<string>();
        visited.add(url.split("#")[0]);
        string? next = first_next;
        while (next != null && visited.size < MAX_PAGES && visited.add(next.split("#")[0])) {
            string page_url = next;
            string? html = fetch_html_sync(page_url);
            if (html == null) return;
            append_new_blocks(article.blocks, parse_html(html, page_url).blocks);
            Html.Doc* doc = parse_document(rules.prepare_html(html), page_url);
            if (doc == null) return;
            next = SiteRules.find_link(doc, rules.next_page_links, page_url);
            delete doc;
        }
    }

    // Every page repeats things like the lead picture; keep only what's new.
    public static void append_new_blocks(Gee.List<ArticleBlock> blocks, Gee.List<ArticleBlock> more) {
        var seen = new Gee.HashSet<string>();
        foreach (var b in blocks) seen.add(b.text ?? b.video_url ?? b.image_url ?? "");
        foreach (var b in more) {
            if (seen.add(b.text ?? b.video_url ?? b.image_url ?? "")) blocks.add(b);
        }
    }

    private static Gee.ArrayList<ArticleBlock> body_by_rules(SiteRules rules, Xml.Doc* doc, string url, string? hero_image_url) {
        var blocks = new Gee.ArrayList<ArticleBlock>();
        var seen_videos = new Gee.HashSet<string>();
        rules.strip_clutter(doc);
        foreach (string xpath in rules.body) {
            Xml.Node* body = SiteRules.take_matches(doc, xpath);
            if (body == null) continue;
            for (Xml.Node* n = body->children; n != null; n = n->next) unmark_container(n);
            normalize_body(body, rules.lazy_image_attribute);
            extract_content_nodes(body->children, blocks, url, hero_image_url, seen_videos);
            delete body;
            if (blocks.size > 0) break;
        }
        return blocks;
    }

    private static bool is_content_tag(string tag) {
        switch (tag) {
            case "p": case "h2": case "h3": case "h4": case "blockquote": case "li": case "ul": case "ol":
            case "img": case "picture": case "figure": case "video": case "iframe":
                return true;
            default:
                return false;
        }
    }

    // A rule named this element, so its tag or class must not get it skipped as boilerplate.
    private static void unmark_container(Xml.Node* n) {
        if (n->type != Xml.ElementType.ELEMENT_NODE) return;
        n->unset_prop("class");
        n->unset_prop("id");
        if (!is_content_tag(n->name.down())) n->set_name("div");
    }

    private static bool is_inline_tag(string tag) {
        switch (tag) {
            case "a": case "abbr": case "b": case "br": case "cite": case "code": case "del": case "em": case "font":
            case "i": case "ins": case "mark": case "q": case "s": case "small": case "span": case "strong": case "sub":
            case "sup": case "time": case "u":
                return true;
            default:
                return false;
        }
    }

    private static bool is_inline(Xml.Node* n) {
        if (n->type != Xml.ElementType.ELEMENT_NODE) return true;
        if (!is_inline_tag(n->name.down())) return false;
        for (Xml.Node* c = n->children; c != null; c = c->next) {
            if (!is_inline(c)) return false;
        }
        return true;
    }

    private static bool is_blank_text(Xml.Node* n) {
        return n->type == Xml.ElementType.TEXT_NODE && (n->get_content() ?? "").strip().length == 0;
    }

    // Older sites separate paragraphs with <br><br> instead of <p>, and extract_content_nodes()
    // only takes <p>. This gives such text the <p> it lacks.
    private static void normalize_body(Xml.Node* container, string? lazy_attribute) {
        Xml.Node* paragraph = null;
        bool after_break = false;
        Xml.Node* next = null;
        for (Xml.Node* n = container->children; n != null; n = next) {
            next = n->next;
            string tag = n->type == Xml.ElementType.ELEMENT_NODE ? n->name.down() : "";
            if (tag == "" && n->type != Xml.ElementType.TEXT_NODE && n->type != Xml.ElementType.CDATA_SECTION_NODE
                && n->type != Xml.ElementType.ENTITY_REF_NODE) continue;

            if (tag == "br") {
                if (after_break) paragraph = null;
                after_break = true;
                // Keeps the words on both sides of a single break apart.
                if (paragraph != null) paragraph->add_content(" ");
                continue;
            }
            if (is_inline(n)) {
                if (is_blank_text(n) && (paragraph == null || after_break)) continue;
                if (paragraph == null) {
                    paragraph = n->doc->new_node(null, "p");
                    n->add_prev_sibling(paragraph);
                }
                after_break = false;
                n->unlink();
                paragraph->add_child(n);
                continue;
            }

            paragraph = null;
            after_break = false;
            if (tag == "img" && lazy_attribute != null) {
                string real = (n->get_prop(lazy_attribute) ?? "").strip();
                if (real.length > 0) n->set_prop("src", real);
            } else if ((tag == "a" && node_text(n).length == 0) || tag == "main" || tag == "center" || tag == "font") {
                // A linked picture, or a wrapper extract_content_nodes() doesn't look into.
                n->set_name("div");
                normalize_body(n, lazy_attribute);
            } else if (tag == "div" || tag == "section" || tag == "article" || tag == "span" || tag == "body") {
                normalize_body(n, lazy_attribute);
            } else if (tag == "figure" || tag == "picture" || tag == "p") {
                if (lazy_attribute != null) use_lazy_images(n, lazy_attribute);
            }
        }
    }

    private static void use_lazy_images(Xml.Node* node, string attribute) {
        for (Xml.Node* n = node->children; n != null; n = n->next) {
            if (n->type != Xml.ElementType.ELEMENT_NODE) continue;
            string real = n->name == "img" ? (n->get_prop(attribute) ?? "").strip() : "";
            if (real.length > 0) n->set_prop("src", real);
            use_lazy_images(n, attribute);
        }
    }

    // ---- DOM-based content extraction ----

    private static bool is_skip_tag(string tag) {
        switch (tag) {
            case "script": case "style": case "noscript": case "nav": case "footer":
            case "aside": case "form": case "svg": case "button":
            case "select": case "option": case "header": case "figcaption":
                return true;
            default:
                return false;
        }
    }

    // Only these hosts get their iframe kept as a playable video embed -
    // everything else (ads, social widgets, unknown trackers) is still
    // dropped, same as the old blanket iframe skip.
    private static bool is_video_embed_host(string src) {
        string lower = src.down();
        return lower.contains("youtube.com/embed") || lower.contains("youtube-nocookie.com/embed")
            || lower.contains("player.vimeo.com") || lower.contains("dailymotion.com/embed");
    }

    // Site chrome (logos/icons) is almost always SVG, and known ad/content-
    // recommendation widgets (Taboola/Outbrain/ex.co-style "related video"
    // strips) surface as ordinary <img> tags indistinguishable from real
    // photos by tag alone - filter both out by URL rather than by class
    // name, since publishers name their wrapper classes differently.
    // Author headshots/avatars follow the same pattern - a consistent URL
    // path segment (gravatar.com, "/avatar/", "/authors/") regardless of
    // the surrounding markup's own class names.
    private static bool is_non_content_image(string url) {
        string lower = url.down();
        if (lower.has_suffix(".svg") || lower.contains(".svg?")) return true;
        string[] bad_hosts = {
            "cdn.ex.co", "taboola.com", "outbrain.com", "doubleclick.net",
            "googlesyndication.com", "content.ad", "revcontent.com", "zergnet.com",
            "gravatar.com"
        };
        foreach (var h in bad_hosts) {
            if (lower.contains(h)) return true;
        }
        string[] bad_path_hints = {
            "/avatar/", "/avatars/", "avatar-", "/authors/", "/author/",
            "headshot", "/profile-pic", "profilepic",
            "placeholder", "/blank.gif", "/blank.png", "lqip", "1x1.png", "1x1.gif"
        };
        foreach (var h in bad_path_hints) {
            if (lower.contains(h)) return true;
        }
        return false;
    }

    // Sites that lazy-load images often render two <img> tags for one
    // photo: a stub shown only without JS/CSS (hidden once real styles or
    // scripts run) plus the real, srcset-bearing image. We don't run
    // CSS/JS in the fast extraction path, so both would otherwise show up
    // as separate pictures - catch the stub by its own markup instead.
    private static bool is_lazyload_stub(Xml.Node* n) {
        string cls = (n->get_prop("class") ?? "").down();
        string aria_label = (n->get_prop("aria-label") ?? "").down();
        string[] bad = { "hide-when-no-script", "no-script-only", "lazy-placeholder", "image-placeholder", "loading-placeholder", "skeleton" };
        foreach (var b in bad) {
            if (cls.index_of(b) >= 0) return true;
        }
        return aria_label == "image unavailable";
    }

    // Many CDNs serve the same photo at several sizes/formats via
    // otherwise-different URLs (a resize width in the path, a format
    // suffix like .webp, a different folder for a "branded" crop) but
    // still embed one stable identifier for the underlying asset - a UUID,
    // or failing that a long hex hash. Comparing that instead of the raw
    // URL catches the hero image reappearing as a differently-sized body
    // image, which an exact string match misses.
    private static string? extract_asset_identifier(string url) {
        try {
            var uuid_regex = new GLib.Regex("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}");
            GLib.MatchInfo mi;
            if (uuid_regex.match(url, 0, out mi)) return mi.fetch(0).down();

            var hash_regex = new GLib.Regex("[0-9a-fA-F]{16,}");
            if (hash_regex.match(url, 0, out mi)) return mi.fetch(0).down();
        } catch (GLib.RegexError e) {
            // fall through
        }

        // WordPress (and similar CMS) media URLs carry no UUID/hash at all -
        // just a stable /wp-content/uploads/.../filename.jpg path with the
        // resize/quality params (?w=1600 vs ?resize=1200,628), or a
        // "-WIDTHxHEIGHT" suffix inserted into the filename itself (e.g.
        // "photo.jpg" vs "photo-788x444.jpg"), as the only difference
        // between the hero image and its reappearance in the body.
        int query_start = url.index_of("?");
        string path = query_start >= 0 ? url.substring(0, query_start) : url;
        try {
            var wp_resize_regex = new GLib.Regex("-\\d+x\\d+(?=\\.[a-zA-Z]+$)");
            path = wp_resize_regex.replace(path, -1, 0, "");
        } catch (GLib.RegexError e) {
            // fall through
        }
        return path.down();
    }

    private static bool is_same_image_as_hero(string? resolved, string? hero_image_url) {
        if (resolved == null || hero_image_url == null) return false;
        if (resolved == hero_image_url) return true;
        string? id1 = extract_asset_identifier(resolved);
        string? id2 = extract_asset_identifier(hero_image_url);
        if (id1 != null && id2 != null && id1 == id2) return true;
        return same_photo_directory_with_size_variant_filenames(resolved, hero_image_url);
    }

    // Some photo CDNs (e.g. hdnux.com, used by Hearst papers like the SF
    // Chronicle) put a stable per-photo id in the URL's directory and only
    // the trailing filename - itself just a size token like "80x0.jpg" or
    // "rawImage.jpg" - differs between the hero image and the same photo
    // reappearing at a lower resolution in the body. extract_asset_identifier
    // alone misses this (no UUID/hash, and the filename itself differs), so
    // compare the parent directory too - but only when both filenames look
    // like pure size variants, so photos that happen to share a gallery
    // folder aren't wrongly treated as duplicates.
    private static bool same_photo_directory_with_size_variant_filenames(string a, string b) {
        string dir_a, file_a, dir_b, file_b;
        split_path_dir_and_file(a, out dir_a, out file_a);
        split_path_dir_and_file(b, out dir_b, out file_b);
        if (dir_a.length == 0 || dir_a != dir_b) return false;
        return looks_like_size_variant_filename(file_a) && looks_like_size_variant_filename(file_b);
    }

    private static void split_path_dir_and_file(string url, out string dir, out string file) {
        int query_start = url.index_of("?");
        string path = query_start >= 0 ? url.substring(0, query_start) : url;
        int last_slash = path.last_index_of("/");
        if (last_slash <= 0) {
            dir = "";
            file = path.down();
            return;
        }
        dir = path.substring(0, last_slash).down();
        file = path.substring(last_slash + 1).down();
    }

    private static bool looks_like_size_variant_filename(string file) {
        try {
            // e.g. "80x0.jpg", "1920x0.jpg", "1200x628.png", "rawimage.jpg",
            // "ratio3x2_1920.jpg" (hdnux's aspect-ratio-tagged variant naming).
            var regex = new GLib.Regex("^(rawimage|original|full|\\d+x\\d+|ratio\\d+x\\d+_\\d+)\\.[a-z]+$");
            return regex.match(file);
        } catch (GLib.RegexError e) {
            return false;
        }
    }

    // Author photos and icons are usually declared at a small, roughly
    // square size even when the CDN URL itself gives no hint - real
    // editorial photos are essentially never this small. Catches what the
    // URL/keyword checks above miss.
    private static bool is_icon_sized(Xml.Node* n) {
        int w = int.parse(n->get_prop("width") ?? "");
        int h = int.parse(n->get_prop("height") ?? "");
        if (w > 0 && h > 0) return w <= 120 && h <= 120;
        if (w > 0) return w <= 80;
        if (h > 0) return h <= 80;
        return false;
    }

    // Author bylines and card-style "related" strips give the image itself
    // (or its alt text) an obvious role hint even when the URL doesn't.
    private static bool has_avatar_hint(Xml.Node* n) {
        string cls = (n->get_prop("class") ?? "").down();
        string id = (n->get_prop("id") ?? "").down();
        string alt = (n->get_prop("alt") ?? "").down();
        string combined = cls + " " + id + " " + alt;
        string[] bad = { "avatar", "headshot", "author-photo", "author-image", "profile-pic", "byline-photo" };
        foreach (var b in bad) {
            if (combined.index_of(b) >= 0) return true;
        }
        return false;
    }

    // Publishers often link out to a video (youtube.com/watch, youtu.be,
    // /shorts/, vimeo.com/<id>) rather than truly embedding it - recognize
    // those and return the equivalent embeddable player URL so they still
    // render as a playable card instead of a plain text link.
    private static string? to_video_embed_url(string href) {
        string lower = href.down();
        try {
            if (lower.contains("youtube.com/watch")) {
                var regex = new GLib.Regex("[?&]v=([A-Za-z0-9_-]{6,})");
                GLib.MatchInfo mi;
                if (regex.match(href, 0, out mi)) return "https://www.youtube.com/embed/" + mi.fetch(1);
            } else if (lower.contains("youtu.be/")) {
                var regex = new GLib.Regex("youtu\\.be/([A-Za-z0-9_-]{6,})");
                GLib.MatchInfo mi;
                if (regex.match(href, 0, out mi)) return "https://www.youtube.com/embed/" + mi.fetch(1);
            } else if (lower.contains("youtube.com/shorts/")) {
                var regex = new GLib.Regex("shorts/([A-Za-z0-9_-]{6,})");
                GLib.MatchInfo mi;
                if (regex.match(href, 0, out mi)) return "https://www.youtube.com/embed/" + mi.fetch(1);
            } else if (lower.contains("vimeo.com/") && !lower.contains("player.vimeo.com")) {
                var regex = new GLib.Regex("vimeo\\.com/(?:video/)?(\\d+)");
                GLib.MatchInfo mi;
                if (regex.match(href, 0, out mi)) return "https://player.vimeo.com/video/" + mi.fetch(1);
            } else if (lower.contains("dailymotion.com/video/")) {
                var regex = new GLib.Regex("dailymotion\\.com/video/([A-Za-z0-9]+)");
                GLib.MatchInfo mi;
                if (regex.match(href, 0, out mi)) return "https://www.dailymotion.com/embed/video/" + mi.fetch(1);
            }
        } catch (GLib.RegexError e) {
            return null;
        }
        return null;
    }

    // Walks a node's subtree for <a href> links pointing at a known video
    // host, converting each to its embeddable player URL.
    private static void find_video_links(Xml.Node* node, Gee.ArrayList<string> found) {
        for (Xml.Node* n = node; n != null; n = n->next) {
            if (n->type != Xml.ElementType.ELEMENT_NODE) continue;
            if (n->name.down() == "a") {
                string href = (n->get_prop("href") ?? "").strip();
                string? embed_url = href.length > 0 ? to_video_embed_url(href) : null;
                if (embed_url != null) found.add(embed_url);
            }
            if (n->children != null) find_video_links(n->children, found);
        }
    }

    // Many publishers' in-house video players (Fox News, various JW
    // Player/Brightcove-style integrations) mark their widget root with a
    // "data-video-id" attribute regardless of vendor, but never expose a
    // real playable stream or iframe URL in the static HTML - only a
    // regular watch-page link and a thumbnail. Pulls the first of each
    // found in the widget's subtree so it can still be shown as a
    // "watch on site" card rather than a dead thumbnail.
    private static void find_first_link_and_image(Xml.Node* node, ref string? href, ref string? img_src) {
        for (Xml.Node* n = node; n != null && (href == null || img_src == null); n = n->next) {
            if (n->type != Xml.ElementType.ELEMENT_NODE) continue;
            string t = n->name.down();
            if (href == null && t == "a") {
                string h = (n->get_prop("href") ?? "").strip();
                if (h.length > 0) href = h;
            }
            if (img_src == null && t == "img") {
                string? s = extract_media_src(n);
                if (s != null) img_src = s;
            }
            if (n->children != null) find_first_link_and_image(n->children, ref href, ref img_src);
        }
    }

    private static string? resolve_url(string? raw, string base_url) {
        if (raw == null) return null;
        string trimmed = raw.strip();
        if (trimmed.length == 0) return null;
        try {
            return GLib.Uri.resolve_relative(base_url, trimmed, GLib.UriFlags.NONE);
        } catch (GLib.Error e) {
            return trimmed.has_prefix("http://") || trimmed.has_prefix("https://") ? trimmed : null;
        }
    }

    // Prefers the real src, falling back to common lazy-load attributes
    // many news sites use to defer body-image/iframe loading (including
    // "data-image-loader", seen on sites that swap in a blank data: URI
    // placeholder as the literal src until JS hydrates it), then the first
    // URL in a srcset. A data: URI is never a usable result - it's always
    // a placeholder, never the real asset - so it's skipped like an empty
    // attribute rather than returned.
    private static string? extract_media_src(Xml.Node* n) {
        string[] attrs = { "src", "data-src", "data-original", "data-lazy-src", "data-image-loader" };
        foreach (var a in attrs) {
            string v = (n->get_prop(a) ?? "").strip();
            if (v.length > 0 && !v.has_prefix("data:")) return v;
        }
        string srcset = (n->get_prop("srcset") ?? "").strip();
        if (srcset.length > 0) {
            // Pick the widest candidate, not the first - srcset is
            // typically ordered smallest-first, and taking the first one
            // blind grabs a thumbnail-sized image (e.g. an "80w" variant)
            // instead of anything close to the real photo.
            string? best_url = null;
            int best_width = -1;
            foreach (var candidate in srcset.split(",")) {
                string[] parts = candidate.strip().split(" ");
                if (parts.length == 0 || parts[0].length == 0 || parts[0].has_prefix("data:")) continue;
                int width = 0;
                if (parts.length > 1 && parts[1].has_suffix("w")) {
                    width = int.parse(parts[1].substring(0, parts[1].length - 1));
                }
                if (best_url == null || width > best_width) {
                    best_url = parts[0];
                    best_width = width;
                }
            }
            if (best_url != null) return best_url;
        }
        return null;
    }

    private static bool has_boilerplate_hint(Xml.Node* n) {
        // Page-level layout classes (e.g. WordPress's "no-sidebar") live on body.
        string tag = n->name.down();
        if (tag == "body" || tag == "html" || is_main_landmark(n)) return false;

        string cls = (n->get_prop("class") ?? "").down();
        string id = (n->get_prop("id") ?? "").down();
        string combined = cls + " " + id;
        string[] bad = {
            "nav", "menu", "sidebar", "footer", "comment", "share", "social",
            "related", "promo", "subscribe", "newsletter", "advert",
            "popup", "cookie", "breadcrumb", "tag-list", "byline-social"
        };
        bool hinted = false;
        foreach (var b in bad) {
            if (combined.index_of(b) >= 0) {
                hinted = true;
                break;
            }
        }
        // Token prefix only, so e.g. "is-ad-target" (an ad-slot marker on the body wrapper) doesn't match.
        if (!hinted) {
            foreach (var token in combined.split(" ")) {
                if (token.has_prefix("ad-")) {
                    hinted = true;
                    break;
                }
            }
        }
        // A layout wrapper around the page's main content isn't boilerplate, whatever
        // its class says: BBC's video stories sit in a "ContainerWithSidebarWrapper",
        // and skipping it skipped the whole article.
        return hinted && !contains_main_landmark(n);
    }

    // A short line around a <time>, like BBC's "Published 8 hours ago": the reader's
    // header already shows the date.
    private const int DATELINE_MAX_CHARS = 60;

    private static bool is_dateline(Xml.Node* n, string text) {
        return text.char_count() <= DATELINE_MAX_CHARS && contains_tag(n, "time");
    }

    private static bool contains_tag(Xml.Node* node, string tag) {
        for (Xml.Node* c = node->children; c != null; c = c->next) {
            if (c->type != Xml.ElementType.ELEMENT_NODE) continue;
            if (c->name.down() == tag || contains_tag(c, tag)) return true;
        }
        return false;
    }

    private static bool is_main_landmark(Xml.Node* n) {
        return n->name.down() == "main" || (n->get_prop("role") ?? "").down() == "main";
    }

    private static bool contains_main_landmark(Xml.Node* node) {
        for (Xml.Node* c = node->children; c != null; c = c->next) {
            if (c->type != Xml.ElementType.ELEMENT_NODE) continue;
            if (is_main_landmark(c) || contains_main_landmark(c)) return true;
        }
        return false;
    }

    private static string node_text(Xml.Node* n) {
        string? c = n->get_content();
        return c != null ? stripHtmlUtils.strip_html(c) : "";
    }

    private static int sum_link_text(Xml.Node* node) {
        int sum = 0;
        for (Xml.Node* n = node->children; n != null; n = n->next) {
            if (n->type != Xml.ElementType.ELEMENT_NODE) continue;
            if (n->name.down() == "a") {
                sum += node_text(n).length;
            } else if (n->children != null) {
                sum += sum_link_text(n);
            }
        }
        return sum;
    }

    private static double link_density(Xml.Node* n) {
        string total = node_text(n);
        if (total.length == 0) return 0.0;
        return (double) sum_link_text(n) / (double) total.length;
    }

    // Scores every element that has a real <p> child, keyed by that
    // element's DOM path, so the container with the most substantial,
    // least link-heavy paragraphs (the actual article body) wins over
    // nav/sidebar/related-links blocks that also happen to contain text.
    private static void score_pass(Xml.Node* node, Gee.HashMap<string, double?> scores) {
        for (Xml.Node* n = node; n != null; n = n->next) {
            if (n->type != Xml.ElementType.ELEMENT_NODE) continue;
            string tag = n->name.down();
            if (is_skip_tag(tag)) continue;
            if (has_boilerplate_hint(n)) continue;

            if (tag == "p") {
                string text = node_text(n);
                if (text.length >= 25 && link_density(n) < 0.5 && n->parent != null) {
                    double add = text.length + 40;
                    // Credit the parent and a couple of ancestor levels above
                    // it (with diminishing weight) rather than just the
                    // immediate parent - sites that wrap every paragraph in
                    // its own container (e.g. BBC's one-<div>-per-<p>
                    // markup) would otherwise split each paragraph's score
                    // across a different single-paragraph "container" and
                    // never let the real, shared article body win.
                    Xml.Node* ancestor = n->parent;
                    double weight = 1.0;
                    int levels = 0;
                    while (ancestor != null && levels < 8) {
                        string path = ancestor->get_path();
                        double current = scores.has_key(path) ? scores.get(path) : 0.0;
                        scores.set(path, current + add * weight);
                        ancestor = ancestor->parent;
                        weight *= 0.75;
                        levels++;
                    }
                }
            }

            if (n->children != null) score_pass(n->children, scores);
        }
    }

    // Some sites split the body into sibling blocks with a picture or video between
    // them (BBC: one rich-text block per stretch of text). Scoring favors the biggest
    // block alone, so when another block nearly as strong sits close by, this takes
    // the container they share - never more than a few levels up, and never body.
    private const double SPLIT_BODY_MIN_SHARE = 0.3;
    private const int SPLIT_BODY_MAX_LEVELS_UP = 5;

    private static string widen_to_split_body(Gee.HashMap<string, double?> scores, string best_path, double best_score) {
        string[] best = best_path.split("/");
        string widest = best_path;
        int widest_depth = best.length;
        foreach (var entry in scores.entries) {
            if (entry.value < best_score * SPLIT_BODY_MIN_SHARE) continue;
            string other = entry.key;
            // Its own ancestors and descendants are the same block.
            if (other == best_path || best_path.has_prefix(other + "/") || other.has_prefix(best_path + "/")) continue;
            string[] parts = other.split("/");
            int shared = 0;
            while (shared < best.length && shared < parts.length && best[shared] == parts[shared]) shared++;
            // "", "html", "body": a shared container needs at least one level below body.
            if (shared <= 3 || best.length - shared > SPLIT_BODY_MAX_LEVELS_UP) continue;
            if (shared < widest_depth) {
                widest_depth = shared;
                widest = string.joinv("/", best[0:shared]);
            }
        }
        return widest;
    }

    private static Xml.Node* find_node_by_path(Xml.Node* node, string path) {
        for (Xml.Node* n = node; n != null; n = n->next) {
            if (n->type != Xml.ElementType.ELEMENT_NODE) continue;
            if (n->get_path() == path) return n;
            if (n->children != null) {
                Xml.Node* found = find_node_by_path(n->children, path);
                if (found != null) return found;
            }
        }
        return null;
    }

    // Looks only for img/video/iframe within a text-tag's own subtree (a
    // paragraph that wraps just an image rather than sitting beside one) -
    // recurses through the same container tags extract_content_nodes does,
    // but never matches p/h2/h3/h4/blockquote/li itself, so a paragraph
    // nested inside another text tag can't produce a second TEXT block.
    private static void find_nested_media(Xml.Node* node, Gee.ArrayList<ArticleBlock> blocks, string base_url, string? hero_image_url, Gee.HashSet<string> seen_video_urls) {
        for (Xml.Node* n = node; n != null; n = n->next) {
            if (n->type != Xml.ElementType.ELEMENT_NODE) continue;
            string tag = n->name.down();
            if (is_skip_tag(tag)) continue;
            if (has_boilerplate_hint(n)) continue;

            if (tag == "img") {
                if (is_icon_sized(n)) continue;
                if (has_avatar_hint(n)) continue;
                if (is_lazyload_stub(n)) continue;
                string? raw_src = extract_media_src(n);
                if (raw_src != null && is_non_content_image(raw_src)) continue;
                string? resolved = resolve_url(raw_src, base_url);
                if (resolved != null && !is_same_image_as_hero(resolved, hero_image_url)) {
                    blocks.add(new ArticleBlock() { kind = ArticleBlockKind.IMAGE, image_url = resolved });
                }
            } else if (tag == "video") {
                string? raw_src = extract_media_src(n);
                if (raw_src == null) {
                    for (Xml.Node* c = n->children; c != null; c = c->next) {
                        if (c->type == Xml.ElementType.ELEMENT_NODE && c->name.down() == "source") {
                            raw_src = extract_media_src(c);
                            if (raw_src != null) break;
                        }
                    }
                }
                string? resolved = resolve_url(raw_src, base_url);
                if (resolved != null) {
                    string? poster = resolve_url(n->get_prop("poster"), base_url);
                    blocks.add(new ArticleBlock() { kind = ArticleBlockKind.VIDEO_FILE, video_url = resolved, image_url = poster });
                }
            } else if (tag == "iframe") {
                string? resolved = resolve_url(extract_media_src(n), base_url);
                if (resolved != null && is_video_embed_host(resolved) && seen_video_urls.add(resolved)) {
                    blocks.add(new ArticleBlock() { kind = ArticleBlockKind.VIDEO_EMBED, video_url = resolved });
                }
            } else if (tag == "div" || tag == "section" || tag == "article" || tag == "ul" || tag == "ol" || tag == "span" || tag == "figure" || tag == "picture") {
                if (n->children != null) find_nested_media(n->children, blocks, base_url, hero_image_url, seen_video_urls);
            }
        }
    }

    // Walks the winning container in document order, pulling paragraph-like
    // text and inline media out (in document order, so images/video land
    // between the paragraphs they originally sat between) and recursing
    // into plain wrapper elements (div/section/etc) so content nested a
    // level or two deep is still picked up.
    private static void extract_content_nodes(Xml.Node* node, Gee.ArrayList<ArticleBlock> blocks, string base_url, string? hero_image_url, Gee.HashSet<string> seen_video_urls) {
        for (Xml.Node* n = node; n != null; n = n->next) {
            if (n->type != Xml.ElementType.ELEMENT_NODE) continue;
            string tag = n->name.down();
            if (is_skip_tag(tag)) continue;
            if (has_boilerplate_hint(n)) continue;

            // Checked ahead of the tag dispatch below since the widget
            // marker can land on any element (usually a div) - once found,
            // the whole subtree is just player chrome, so it's handled here
            // instead of falling through to the generic container recursion.
            if (n->get_prop("data-video-id") != null) {
                string? href = null;
                string? img_src = null;
                find_first_link_and_image(n->children, ref href, ref img_src);
                string? resolved_href = resolve_url(href, base_url);
                string? resolved_img = resolve_url(img_src, base_url);
                if (resolved_href != null && seen_video_urls.add(resolved_href)) {
                    blocks.add(new ArticleBlock() { kind = ArticleBlockKind.VIDEO_LINK, video_url = resolved_href, image_url = resolved_img });
                }
                continue;
            }

            if (tag == "p" || tag == "h2" || tag == "h3" || tag == "h4" || tag == "blockquote" || tag == "li") {
                string text = node_text(n);
                if (text.length >= 20 && link_density(n) < 0.6 && !is_dateline(n, text)) {
                    blocks.add(new ArticleBlock() { kind = ArticleBlockKind.TEXT, text = text });
                }

                // A publisher may link out to a video instead of truly
                // embedding it - surface those as playable cards too.
                var video_links = new Gee.ArrayList<string>();
                find_video_links(n, video_links);
                foreach (var embed_url in video_links) {
                    if (seen_video_urls.add(embed_url)) {
                        blocks.add(new ArticleBlock() { kind = ArticleBlockKind.VIDEO_EMBED, video_url = embed_url });
                    }
                }

                // Some CMSs wrap a standalone image in a <p> (e.g. a
                // <figure><p><picture><img></picture></p></figure> pattern
                // seen from Tom's Guide's Readability output) rather than
                // ever placing <img>/<picture>/<video> as a direct sibling
                // of real text - node_text() above only sees the (empty)
                // text of such a paragraph. find_nested_media (unlike a
                // full extract_content_nodes recursion) only ever looks for
                // media, never text, so a <li><p>...</p></li>-style nested
                // paragraph can't get counted as a second TEXT block here.
                if (n->children != null) find_nested_media(n->children, blocks, base_url, hero_image_url, seen_video_urls);
            } else if (tag == "img") {
                // Tracking pixels, icons, and author headshots all declare
                // a small size up front - skip them rather than showing a
                // blank sliver or a tiny avatar blown up to article width.
                if (is_icon_sized(n)) continue;
                if (has_avatar_hint(n)) continue;
                if (is_lazyload_stub(n)) continue;

                string? raw_src = extract_media_src(n);
                if (raw_src != null && is_non_content_image(raw_src)) continue;

                string? resolved = resolve_url(raw_src, base_url);
                if (resolved != null && !is_same_image_as_hero(resolved, hero_image_url)) {
                    blocks.add(new ArticleBlock() { kind = ArticleBlockKind.IMAGE, image_url = resolved });
                }
            } else if (tag == "video") {
                string? raw_src = extract_media_src(n);
                if (raw_src == null) {
                    for (Xml.Node* c = n->children; c != null; c = c->next) {
                        if (c->type == Xml.ElementType.ELEMENT_NODE && c->name.down() == "source") {
                            raw_src = extract_media_src(c);
                            if (raw_src != null) break;
                        }
                    }
                }
                string? resolved = resolve_url(raw_src, base_url);
                if (resolved != null) {
                    string? poster = resolve_url(n->get_prop("poster"), base_url);
                    blocks.add(new ArticleBlock() { kind = ArticleBlockKind.VIDEO_FILE, video_url = resolved, image_url = poster });
                }
            } else if (tag == "iframe") {
                string? resolved = resolve_url(extract_media_src(n), base_url);
                if (resolved != null && is_video_embed_host(resolved) && seen_video_urls.add(resolved)) {
                    blocks.add(new ArticleBlock() { kind = ArticleBlockKind.VIDEO_EMBED, video_url = resolved });
                }
            } else if (tag == "div" || tag == "section" || tag == "article" || tag == "ul" || tag == "ol" || tag == "span" || tag == "body" || tag == "figure" || tag == "picture") {
                // "body" only ever shows up here when walking a
                // Readability-cleaned fragment (build_article_from_readability
                // passes the parsed doc's root children, i.e. <head>/<body>,
                // rather than an already-narrowed container) - harmless for
                // the normal DOM-density path, which never hands this
                // function anything above the container it already picked.
                if (n->children != null) extract_content_nodes(n->children, blocks, base_url, hero_image_url, seen_video_urls);
            }
        }
    }
}
