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

namespace Managers {

    /**
     * BreakingNewsWatcher - collects the built-in outlets' latest stories for breaking
     * news notifications (see NotificationManager and Paperboy.BreakingStories).
     *
     * Reads their public RSS feeds directly, including The Guardian's, so this
     * never goes through the Paperboy backend.
     */
    public class BreakingNewsWatcher : GLib.Object {
        private const uint TICK_SECONDS = 60;
        private const int64 CHECK_INTERVAL_SECONDS = 15 * 60;

        private struct Feed {
            public NewsSource source;
            public string url;
        }

        // General news only. The order decides whose article a notification opens
        // when several have the story, so free-to-read outlets come first.
        private const Feed[] FEEDS = {
            { NewsSource.BBC, "https://feeds.bbci.co.uk/news/rss.xml" },
            { NewsSource.BBC, "https://feeds.bbci.co.uk/news/world/rss.xml" },
            { NewsSource.NPR, "https://feeds.npr.org/1001/rss.xml" },
            { NewsSource.ABC_NEWS, "https://abcnews.go.com/abcnews/topstories" },
            { NewsSource.ABC_NEWS, "https://abcnews.go.com/abcnews/internationalheadlines" },
            { NewsSource.GUARDIAN, "https://www.theguardian.com/us-news/rss" },
            { NewsSource.GUARDIAN, "https://www.theguardian.com/world/rss" },
            { NewsSource.PBS, "https://www.pbs.org/newshour/feeds/rss/headlines" },
            { NewsSource.FOX, "https://moxie.foxnews.com/google-publisher/latest.xml" },
            { NewsSource.NEW_YORK_TIMES, "https://rss.nytimes.com/services/xml/rss/nyt/HomePage.xml" },
            { NewsSource.NEW_YORK_TIMES, "https://rss.nytimes.com/services/xml/rss/nyt/US.xml" },
            { NewsSource.NEW_YORK_TIMES, "https://rss.nytimes.com/services/xml/rss/nyt/World.xml" },
            { NewsSource.WALL_STREET_JOURNAL, "https://feeds.content.dowjones.io/public/rss/RSSWorldNews" },
            { NewsSource.WALL_STREET_JOURNAL, "https://feeds.content.dowjones.io/public/rss/RSSUSnews" },
            { NewsSource.BLOOMBERG, "https://feeds.bloomberg.com/politics/news.rss" }
        };

        private weak NewsWindow window;
        private uint tick_id = 0;
        private int64 last_check_at = 0;
        private bool checking = false;

        // Grouped by outlet, in FEEDS order.
        public signal void articles_checked(Gee.List<ArticleItem> articles);

        public BreakingNewsWatcher(NewsWindow window) {
            this.window = window;
        }

        ~BreakingNewsWatcher() {
            stop();
        }

        public void start() {
            if (tick_id != 0) return;
            tick_id = GLib.Timeout.add_seconds(TICK_SECONDS, () => {
                tick();
                return GLib.Source.CONTINUE;
            });
        }

        public void stop() {
            if (tick_id == 0) return;
            GLib.Source.remove(tick_id);
            tick_id = 0;
        }

        private void tick() {
            int64 now = GLib.get_real_time() / 1000000;
            if (checking || now - last_check_at < CHECK_INTERVAL_SECONDS) return;
            var prefs = window.prefs;
            if (!prefs.notifications_enabled || !prefs.notifications_breaking) return;
            if (window.feed_updater != null && window.feed_updater.is_paused()) return;
            if (!GLib.NetworkMonitor.get_default().get_network_available()) return;
            last_check_at = now;
            checking = true;

            new GLib.Thread<void*>("breaking-news", () => {
                var articles = new Gee.ArrayList<ArticleItem>();
                foreach (unowned Feed feed in FEEDS) {
                    string? body = fetch(feed.url);
                    if (body != null) articles.add_all(parse(body, BuiltinSources.short_name(feed.source)));
                }
                GLib.Idle.add(() => {
                    checking = false;
                    if (articles.size > 0) articles_checked(articles);
                    return GLib.Source.REMOVE;
                });
                return null;
            });
        }

        // Runs on the "breaking-news" thread.
        private static string? fetch(string url) {
            string? etag, last_modified;
            Paperboy.FeedHttpCache.get_validators(url, out etag, out last_modified);
            var options = new Paperboy.HttpClientUtils.RequestOptions();
            options.headers = new Gee.HashMap<string, string>();
            if (etag != null) options.headers["If-None-Match"] = etag;
            if (last_modified != null) options.headers["If-Modified-Since"] = last_modified;

            var response = Paperboy.HttpClientUtils.get_default().fetch_sync(url, options);
            if (response.status_code == Soup.Status.NOT_MODIFIED) return Paperboy.FeedHttpCache.load_body(url);
            if (!response.is_success() || response.body == null) {
                debug("BreakingNewsWatcher: HTTP %u for %s", response.status_code, url);
                return null;
            }
            string body = response.get_body_string();
            Paperboy.FeedHttpCache.store(url, body, response.get_header("etag"), response.get_header("last-modified"));
            return body;
        }

        // Just what matching stories needs; skips items missing a title, address or date.
        public static Gee.ArrayList<ArticleItem> parse(string body, string source_name) {
            var articles = new Gee.ArrayList<ArticleItem>();
            Xml.Doc* doc = Xml.Parser.read_memory(body, body.length, null, null,
                Xml.ParserOption.NOERROR | Xml.ParserOption.NOWARNING | Xml.ParserOption.NONET | Xml.ParserOption.RECOVER);
            if (doc == null) return articles;

            Xml.Node* root = doc->get_root_element();
            for (Xml.Node* channel = root != null ? root->children : null; channel != null; channel = channel->next) {
                if (channel->name != "channel") continue;
                for (Xml.Node* item = channel->children; item != null; item = item->next) {
                    if (item->name != "item") continue;
                    string title = "", url = "", published = "";
                    for (Xml.Node* child = item->children; child != null; child = child->next) {
                        // Prefixed ones are something else, e.g. media:title.
                        if (child->ns != null) continue;
                        if (child->name == "title") title = child->get_content().strip();
                        else if (child->name == "link") url = child->get_content().strip();
                        else if (child->name == "pubDate") published = child->get_content().strip();
                    }
                    if (title.length == 0 || published.length == 0 || !UrlUtils.is_http_url(url)) continue;
                    articles.add(new ArticleItem(title, url, null, "frontpage", source_name, published));
                }
            }
            delete doc;
            return articles;
        }
    }
}
