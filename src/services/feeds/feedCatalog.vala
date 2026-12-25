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

/**
 * Paperboy's own list of feeds worth following, by topic (data/feeds/catalog.json).
 * The topics are all in English. Other languages have a short list of news sites
 * each. It comes with the app, so it's there at once and never refuses to answer.
 * tools/check_feed_catalog.py finds the ones that have stopped working.
 */
public class FeedCatalog : GLib.Object {
    private static FeedCatalog? instance = null;

    private Gee.HashMap<string, DiscoveredFeed> feeds = new Gee.HashMap<string, DiscoveredFeed>();
    // Feed addresses, best first.
    private Gee.HashMap<string, Gee.ArrayList<string>> topics = new Gee.HashMap<string, Gee.ArrayList<string>>();

    // The same by language code, for those other than English.
    private Gee.HashMap<string, Gee.ArrayList<string>> languages = new Gee.HashMap<string, Gee.ArrayList<string>>();

    public static FeedCatalog get_instance() {
        if (instance == null) {
            string? path = DataPathsUtils.find_data_file("feeds/catalog.json");
            if (path == null) warning("FeedCatalog: catalog.json is missing");
            instance = new FeedCatalog(path);
        }
        return instance;
    }

    public FeedCatalog(string? path) {
        if (path == null) return;
        try {
            var parser = new Json.Parser();
            parser.load_from_file(path);
            read(parser.get_root().get_object());
        } catch (GLib.Error e) {
            warning("FeedCatalog: %s", e.message);
        }
    }

    private void read(Json.Object root) {
        foreach (var node in root.get_array_member("feeds").get_elements()) {
            var obj = node.get_object();
            var feed = new DiscoveredFeed();
            feed.url = obj.get_string_member("feed");
            feed.title = feed.feed_title = obj.get_string_member("title");
            feed.site_url = obj.get_string_member("site");
            string host = UrlUtils.extract_host_from_url(feed.site_url);
            feed.website = host.has_prefix("www.") ? host.substring(4) : host;
            feed.description = obj.get_string_member("description");
            feed.logo_url = SourceMetadata.google_favicon_url(host);
            feed.articles_per_week = (int) Math.round(obj.get_double_member("articles_per_week"));
            feeds[feed.url] = feed;
        }
        read_lists(root.get_object_member("topics"), topics);
        read_lists(root.get_object_member("languages"), languages);
    }

    private static void read_lists(Json.Object obj, Gee.Map<string, Gee.ArrayList<string>> lists) {
        obj.foreach_member((o, name, node) => {
            var urls = new Gee.ArrayList<string>();
            foreach (var url in node.get_array().get_elements()) urls.add(url.get_string());
            lists[name] = urls;
        });
    }

    // The feeds for a "#topic", best first, or null if it isn't one of the list's.
    public Gee.ArrayList<DiscoveredFeed>? for_topic(string query, int count) {
        if (!query.has_prefix("#")) return null;
        var urls = topics[query.substring(1).strip().down()];
        return urls != null ? feeds_at(urls, count) : null;
    }

    // News sites in the first of `names` (as from GLib.Intl.get_language_names) that has
    // any. Null if English comes before that.
    public Gee.ArrayList<DiscoveredFeed>? for_language(string[] names, int count, out string code) {
        code = "en";
        foreach (string name in names) {
            string candidate = name.split_set("_.@")[0].down();
            if (candidate == "en") return null;
            if (!languages.has_key(candidate)) continue;
            code = candidate;
            return feeds_at(languages[candidate], count);
        }
        return null;
    }

    private Gee.ArrayList<DiscoveredFeed> feeds_at(Gee.List<string> urls, int count) {
        var found = new Gee.ArrayList<DiscoveredFeed>();
        foreach (string url in urls) {
            if (found.size == count) break;
            if (feeds.has_key(url)) found.add(feeds[url]);
        }
        return found;
    }

    // Feeds with every word of `query` in their name, address, description or
    // topics. The ones with it in their name come first.
    public Gee.ArrayList<DiscoveredFeed> search(string query, int count) {
        string words = FeedDiscoveryService.feed_key(query.strip());
        var found = new Gee.ArrayList<DiscoveredFeed>();
        var others = new Gee.ArrayList<DiscoveredFeed>();
        var seen = new Gee.HashSet<string>();
        var lists = new Gee.ArrayList<Gee.Map.Entry<string, Gee.ArrayList<string>>>();
        lists.add_all(topics.entries);
        lists.add_all(languages.entries);
        foreach (var topic in lists) {
            foreach (string url in topic.value) {
                var feed = feeds[url];
                if (feed == null || url in seen) continue;
                if (words.match_string(feed.title, true)) {
                    found.add(feed);
                    seen.add(url);
                } else if (words.match_string(string.join(" ", feed.title, feed.website, feed.description, topic.key), true)) {
                    others.add(feed);
                    seen.add(url);
                }
            }
        }
        found.add_all(others);
        while (found.size > count) found.remove_at(found.size - 1);
        return found;
    }
}
