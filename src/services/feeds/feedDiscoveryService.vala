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

/**
 * Finds feeds to follow through Feedly's public search, which needs no account.
 * A query is free text, a site's address, or "#topic".
 */
public class FeedDiscoveryService : GLib.Object {
    private const string SEARCH_URL = "https://cloud.feedly.com/v3/search/feeds";
    private const int MAX_HEADLINES = 5;

    // Languages the search knows.
    public const string[] LANGUAGES = { "en", "de", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt", "ru", "zh" };

    // `feeds` is null when the search failed. Both callbacks run on the main loop.
    public delegate void SearchCallback(Gee.ArrayList<DiscoveredFeed>? feeds);
    // `headlines` is null when the address isn't a working feed.
    public delegate void HeadlinesCallback(Gee.ArrayList<string>? headlines);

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

    public static void search(string query, string language, int count, GLib.Cancellable cancellable, owned SearchCallback callback) {
        string url = search_url(query, language, count);
        Paperboy.HttpClientUtils.get_default().fetch_json_with(url, cancellable, (response, parser, root) => {
            if (!cancellable.is_cancelled()) callback(parse_results(root));
        });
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
            if (feed != null && seen.add(feed_key(feed.url))) feeds.add(feed);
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

    public static void load_headlines(string url, owned HeadlinesCallback callback) {
        var options = new Paperboy.HttpClientUtils.RequestOptions().with_browser_headers();
        Paperboy.HttpClientUtils.get_default().fetch_async(url, options, (response) => {
            callback(response.is_success() && response.body != null ? parse_headlines(response.get_body_string()) : null);
        });
    }

    public static Gee.ArrayList<string>? parse_headlines(string xml) {
        string? error = null;
        if (!RssValidatorUtils.is_valid_rss(xml, out error)) return null;
        Xml.Doc* doc = RssValidatorUtils.parse_feed_xml(xml);
        if (doc == null) return null;
        var headlines = new Gee.ArrayList<string>();
        collect_headlines(doc->get_root_element(), headlines);
        delete doc;
        return headlines;
    }

    // Items sit in <channel> in RSS 2.0, and under the root in RSS 1.0 and Atom.
    private static void collect_headlines(Xml.Node* parent, Gee.ArrayList<string> headlines) {
        if (parent == null) return;
        for (Xml.Node* n = parent->children; n != null && headlines.size < MAX_HEADLINES; n = n->next) {
            if (n->type != Xml.ElementType.ELEMENT_NODE) continue;
            if (n->name == "channel") collect_headlines(n, headlines);
            if (n->name != "item" && n->name != "entry") continue;
            for (Xml.Node* t = n->children; t != null; t = t->next) {
                if (t->type != Xml.ElementType.ELEMENT_NODE || t->name != "title") continue;
                string title = stripHtmlUtils.strip_html(t->get_content()).strip();
                if (title.length > 0) headlines.add(title);
                break;
            }
        }
    }
}
