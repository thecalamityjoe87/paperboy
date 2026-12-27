/*
 * Copyright (C) 2026  Isaac Joseph <calamityjoe87@gmail.com>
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

public class DiscoveredFeed : GLib.Object {
    // Can get better once the site's name is known (FeedDiscoveryService.complete_title).
    public string title { get; set; }
    public string feed_title;
    public bool needs_site_name;
    public string url;
    public string website;
    public string? site_url;
    public string description;
    // The site's own logo, or its favicon. Also what the feed gets when followed.
    public string logo_url;
    public int followers;
    public int articles_per_week;
    // Unix time of the newest article, 0 if unknown.
    public int64 last_updated;

    private const int64 INACTIVE_AFTER_SECONDS = 90 * 24 * 60 * 60;

    public bool is_inactive(int64 now) {
        return last_updated > 0 && now - last_updated > INACTIVE_AFTER_SECONDS;
    }
}

public class FeedPreviewArticle : GLib.Object {
    public string title = "";
    // As the feed has it, null when it gives no date.
    public string? published;
}

/**
 * What a look at the feed itself shows: its newest articles, and what it says
 * it's about, which is empty when it doesn't say.
 */
public class FeedPreview : GLib.Object {
    public Gee.ArrayList<FeedPreviewArticle> articles = new Gee.ArrayList<FeedPreviewArticle>();
    public string description = "";
}

/**
 * Finds feeds to follow through Feedly's public search, which needs no account, or
 * in Paperboy's own list (FeedCatalog) when that doesn't answer. A query is free
 * text, a site's address, or "#topic".
 */
public class FeedDiscoveryService : GLib.Object {
    private const string SEARCH_URL = "https://cloud.feedly.com/v3/search/feeds";
    private const int MAX_PREVIEW_ARTICLES = 5;
    private const uint TOO_MANY_REQUESTS = 429;
    // How long to leave the search alone after it says it's getting too many requests.
    private const int64 BUSY_PAUSE_SECONDS = 60;

    // Languages the search knows.
    public const string[] LANGUAGES = { "en", "de", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt", "ru", "zh" };

    // Where a search's feeds are from. FALLBACK is Paperboy's list, because Feedly
    // didn't answer.
    public enum Origin { FEEDLY, FALLBACK }

    private const int64 FRESH_SECONDS = 24 * 60 * 60;
    private static int64 busy_until = 0;
    private static Paperboy.AnswerCache? saved_answers = null;

    public static Paperboy.AnswerCache answers() {
        if (saved_answers == null) saved_answers = new Paperboy.AnswerCache("feed_searches");
        return saved_answers;
    }

    // These callbacks run on the main loop. `feeds` and `answer` are null when the
    // search failed, with `busy` set if that's from too many requests.
    public delegate void SearchCallback(Gee.ArrayList<DiscoveredFeed>? feeds, bool busy, Origin origin);
    public delegate void AnswerCallback(string? answer, bool busy);
    // `preview` is null when the address isn't a working feed.
    public delegate void PreviewCallback(FeedPreview? preview);

    public static string default_language() {
        foreach (string name in GLib.Intl.get_language_names()) {
            string code = name.split_set("_.@")[0].down();
            if (code in LANGUAGES) return code;
        }
        return "en";
    }

    public static string search_url(string query, string language, int count) {
        return "%s?query=%s&count=%d&locale=%s".printf(SEARCH_URL, GLib.Uri.escape_string(query, null, false), count, language);
    }

    // Most feeds in Paperboy's list are English, but they beat an error in any language.
    public static void search(string query, string language, int count, GLib.Cancellable cancellable, owned SearchCallback callback) {
        fetch_answer(search_url(query, language, count), cancellable, (answer, busy) => {
            if (cancellable.is_cancelled()) return;
            var feeds = parse_answer(answer);
            if (feeds == null) {
                var catalog = FeedCatalog.get_instance();
                var matches = catalog.for_topic(query, count) ?? catalog.search(query, count);
                if (matches.size > 0) {
                    callback(matches, busy, Origin.FALLBACK);
                    return;
                }
            }
            callback(feeds, busy, Origin.FEEDLY);
        });
    }

    // The search's answer at `url`: a saved one from the last day, else a new one,
    // else an older saved one.
    public static void fetch_answer(string url, GLib.Cancellable? cancellable, owned AnswerCallback callback) {
        string? saved = answers().load(url);
        bool fresh = answers().is_fresh(url, FRESH_SECONDS);
        bool busy = GLib.get_monotonic_time() < busy_until;
        if (busy || (saved != null && fresh)) {
            // One at a time, so a dialog full of saved feeds still opens smoothly.
            GLib.Idle.add(() => {
                callback(saved, saved == null);
                return GLib.Source.REMOVE;
            });
            return;
        }

        var options = new Paperboy.HttpClientUtils.RequestOptions().with_json_headers().with_cancellable(cancellable);
        Paperboy.HttpClientUtils.get_default().fetch_async(url, options, (response) => {
            string? answer = response.is_success() ? response.get_body_string() : null;
            var feeds = parse_answer(answer);
            if (feeds != null) {
                if (feeds.size > 0) answers().store(url, answer);
                callback(answer, false);
                return;
            }
            bool refused = response.status_code == TOO_MANY_REQUESTS;
            if (refused) busy_until = GLib.get_monotonic_time() + BUSY_PAUSE_SECONDS * 1000000;
            callback(saved, refused && saved == null);
        });
    }

    private static Gee.ArrayList<DiscoveredFeed>? parse_answer(string? answer) {
        if (answer == null) return null;
        try {
            return parse_results(Json.from_string(answer));
        } catch (GLib.Error e) {
            warning("FeedDiscoveryService: %s", e.message);
            return null;
        }
    }

    public static Gee.ArrayList<DiscoveredFeed>? parse_results(Json.Node? root) {
        if (root == null || root.get_node_type() != Json.NodeType.OBJECT) return null;
        var results = root.get_object().get_member("results");
        if (results == null || results.get_node_type() != Json.NodeType.ARRAY) return null;

        var feeds = new Gee.ArrayList<DiscoveredFeed>();
        var seen = new Gee.HashSet<string>();
        foreach (var node in results.get_array().get_elements()) {
            if (node.get_node_type() != Json.NodeType.OBJECT) continue;
            var feed = parse_feed(node.get_object());
            // Built-in sources are already there to switch on, so they're nothing new.
            if (feed == null || BuiltinSources.from_url(feed.website) != NewsSource.UNKNOWN) continue;
            if (seen.add(feed_key(feed.url))) feeds.add(feed);
        }
        return feeds;
    }

    private static DiscoveredFeed? parse_feed(Json.Object obj) {
        string id = text(obj, "feedId");
        if (!id.has_prefix("feed/")) return null;
        string url = id.substring("feed/".length);
        if (!UrlUtils.is_http_url(url)) return null;

        var feed = new DiscoveredFeed();
        feed.url = url;
        string site = text(obj, "website");
        // Some have tracking parameters straight after the host.
        if (UrlUtils.is_http_url(site)) feed.site_url = site.split("?")[0];
        string host = UrlUtils.extract_host_from_url(feed.site_url ?? url);
        feed.website = host.has_prefix("www.") ? host.substring(4) : host;
        feed.description = stripHtmlUtils.strip_html(text(obj, "description")).strip();
        feed.feed_title = text(obj, "title");
        if (feed.feed_title.length == 0) feed.feed_title = feed.website;
        feed.title = FeedTitles.readable(feed.feed_title, host, feed.description, null, out feed.needs_site_name);
        string logo = text(obj, "visualUrl");
        feed.logo_url = UrlUtils.is_http_url(logo) ? logo : SourceMetadata.google_favicon_url(host);
        feed.followers = (int) number(obj, "subscribers");
        feed.articles_per_week = (int) Math.round(number(obj, "velocity"));
        feed.last_updated = (int64) (number(obj, "lastUpdated") / 1000);
        return feed;
    }

    private static string text(Json.Object obj, string name) {
        var node = obj.get_member(name);
        if (node == null || node.get_value_type() != typeof(string)) return "";
        return node.get_string().strip();
    }

    private static double number(Json.Object obj, string name) {
        var node = obj.get_member(name);
        if (node == null || node.get_node_type() != Json.NodeType.VALUE || node.get_value_type() == typeof(string)) return 0;
        return double.max(0, node.get_double());
    }

    public delegate void TitleCallback();

    // Looks up the site's name if the feed's title needs it. `callback` runs either way.
    public static void complete_title(DiscoveredFeed feed, owned TitleCallback callback) {
        if (!feed.needs_site_name || feed.site_url == null) {
            callback();
            return;
        }
        FeedTitles.find_site_name(feed.site_url, (name) => {
            if (name != null) {
                bool still_needed;
                feed.title = FeedTitles.readable(feed.feed_title, UrlUtils.extract_host_from_url(feed.site_url), feed.description, name, out still_needed);
            }
            feed.needs_site_name = false;
            callback();
        });
    }

    // The same feed is often listed under http and https, or with and without "www.".
    public static string feed_key(string url) {
        string key = url;
        foreach (string prefix in new string[] { "https://", "http://", "www." }) {
            if (key.down().has_prefix(prefix)) key = key.substring(prefix.length);
        }
        return key.has_suffix("/") ? key.substring(0, key.length - 1) : key;
    }

    public static Gee.HashSet<string> followed_keys() {
        var keys = new Gee.HashSet<string>();
        foreach (var source in Paperboy.RssSourceStore.get_instance().get_all_sources()) keys.add(feed_key(source.url));
        return keys;
    }

    // Followed feeds need different names, and plenty of feeds are just called "Politics".
    public static string unused_name(string name, string website) {
        foreach (var source in Paperboy.RssSourceStore.get_instance().get_all_sources()) {
            if (source.name.down() == name.down()) return "%s (%s)".printf(name, website);
        }
        return name;
    }

    public static void load_preview(string url, owned PreviewCallback callback) {
        var options = new Paperboy.HttpClientUtils.RequestOptions().with_browser_headers();
        Paperboy.HttpClientUtils.get_default().fetch_async(url, options, (response) => {
            callback(response.is_success() && response.body != null ? parse_preview(response.get_body_string()) : null);
        });
    }

    public static FeedPreview? parse_preview(string xml) {
        string? error = null;
        if (!RssValidatorUtils.is_valid_rss(xml, out error)) return null;
        Xml.Doc* doc = RssValidatorUtils.parse_feed_xml(xml);
        if (doc == null) return null;
        var preview = new FeedPreview();
        collect_preview(doc->get_root_element(), preview);
        delete doc;
        return preview;
    }

    // Items sit in <channel> in RSS 2.0, and under the root in RSS 1.0 and Atom.
    private static void collect_preview(Xml.Node* parent, FeedPreview preview) {
        if (parent == null) return;
        for (Xml.Node* n = parent->children; n != null && preview.articles.size < MAX_PREVIEW_ARTICLES; n = n->next) {
            if (n->type != Xml.ElementType.ELEMENT_NODE) continue;
            if (n->name == "channel") collect_preview(n, preview);
            // Atom calls it a subtitle.
            bool describes = parent->name == "channel" ? n->name == "description" : (parent->name == "feed" && n->name == "subtitle");
            if (describes && preview.description.length == 0) preview.description = stripHtmlUtils.strip_html(n->get_content()).strip();
            if (n->name != "item" && n->name != "entry") continue;
            var article = read_article(n);
            if (article.title.length > 0) preview.articles.add(article);
        }
    }

    private static FeedPreviewArticle read_article(Xml.Node* item) {
        var article = new FeedPreviewArticle();
        for (Xml.Node* n = item->children; n != null; n = n->next) {
            if (n->type != Xml.ElementType.ELEMENT_NODE) continue;
            if (n->name == "title" && article.title.length == 0) {
                article.title = stripHtmlUtils.strip_html(n->get_content()).strip();
            } else if (n->name == "pubDate" || n->name == "published" || n->name == "date") {
                article.published = n->get_content();
            } else if (n->name == "updated" && article.published == null) {
                article.published = n->get_content();
            }
        }
        return article;
    }
}
