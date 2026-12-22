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
     * NotificationManager - turns new feed and category articles, podcast episodes,
     * breaking news and the Daily Brief into desktop notifications.
     *
     * Everything that arrives is recorded as seen, whether or not it's announced, so
     * turning a feed on later (or leaving quiet hours) doesn't release a backlog.
     * Each feed or show has one notification, which newer arrivals replace. A category
     * gets one until it's opened, since the outlets together publish all the time.
     */
    public class NotificationManager : GLib.Object {
        public const int64 MAX_AGE_SECONDS = 24 * 60 * 60;
        private const int MAX_TITLES_IN_GROUP = 3;

        private const string BREAKING_SCOPE = "breaking";
        private const int BREAKING_MAX_PER_DAY = 3;

        private const string BRIEF_SCOPE = "daily-brief";
        private const uint BRIEF_RETRY_SECONDS = 60;

        // The notification portal rejects icons over 512px.
        private const int ICON_SIZE = 128;
        // Category glyphs on their circle; any larger and the Politics one is cut off.
        private const double GLYPH_SCALE = 0.7;

        public signal void notification_sent();

        private weak NewsWindow window;
        private weak GLib.Application app;
        private Paperboy.NotificationStore store;
        private Gee.HashSet<string> sent_scopes = new Gee.HashSet<string>();
        // Set while a brief waits for quiet hours to end.
        private uint waiting_brief_id = 0;

        public NotificationManager(NewsWindow window, GLib.Application app) {
            this.window = window;
            this.app = app;
            store = Paperboy.NotificationStore.get_instance();

            var rss_store = Paperboy.RssSourceStore.get_instance();
            rss_store.items_loaded.connect(on_feed_items_loaded);
            rss_store.source_removed.connect(on_source_removed);
            Paperboy.PodcastSubscriptionStore.get_instance().subscription_removed.connect(on_podcast_removed);
            var playback_state = Paperboy.PodcastPlaybackStateStore.get_instance();
            playback_state.show_opened.connect((feed_id, episodes) => { on_podcast_viewed(feed_id); });
            playback_state.show_played.connect(on_podcast_viewed);
            if (window.sidebar_manager != null) window.sidebar_manager.podcast_episodes_checked.connect(on_podcast_episodes_checked);
        }

        // ---- Setup ----

        // GNOME drops notifications from an app that has no launcher named after its ID, as
        // with most AppImages, and never reports it. The freedesktop service doesn't need one.
        // Call before the application starts.
        public static void choose_service(string app_id) {
            if (Paperboy.BackgroundPortal.is_sandboxed()) return; // always uses the portal
            string[] dirs = { GLib.Environment.get_user_data_dir() };
            foreach (string dir in DataPathsUtils.get_system_data_dirs()) dirs += dir;
            if (!has_launcher(app_id, dirs, GLib.Environment.get_variable("APPDIR"))) {
                GLib.Environment.set_variable("GNOTIFICATION_BACKEND", "freedesktop", false);
            }
        }

        // An AppImage adds its own files to the data dirs, but the desktop can't see a launcher there.
        public static bool has_launcher(string app_id, string[] data_dirs, string? appimage_dir) {
            foreach (string dir in data_dirs) {
                if (appimage_dir != null && appimage_dir.length > 0 && dir.has_prefix(appimage_dir)) continue;
                string path = GLib.Path.build_filename(dir, "applications", app_id + ".desktop");
                if (GLib.FileUtils.test(path, GLib.FileTest.EXISTS)) return true;
            }
            return false;
        }

        // ---- Rules ----

        // Generated feeds live in a local file that can move, so they go by the site's URL.
        public static string feed_key(Paperboy.RssSource source) {
            bool generated = source.url.has_prefix("file://") && source.original_url != null && source.original_url.length > 0;
            return generated ? source.original_url : source.url;
        }

        public static string feed_scope(Paperboy.RssSource source) {
            return "feed:" + feed_key(source);
        }

        // Undated items count as recent: being new to the store is all there is to go on.
        public static bool is_recent(string? published, int64 now) {
            var dt = DateUtils.parse_published_datetime(published);
            return dt == null || now - dt.to_unix() <= MAX_AGE_SECONDS;
        }

        // Start is inclusive and end exclusive, and the range can cross midnight.
        // The same hour for both means no quiet hours.
        public static bool in_quiet_hours(int hour, int start, int end) {
            if (start == end) return false;
            if (start < end) return hour >= start && hour < end;
            return hour >= start || hour < end;
        }

        private bool can_interrupt() {
            return window.prefs.notifications_enabled && !is_app_focused() && !is_quiet_now();
        }

        private bool is_quiet_now() {
            var prefs = window.prefs;
            int hour = new GLib.DateTime.now_local().get_hour();
            return prefs.notifications_quiet_hours
                && in_quiet_hours(hour, prefs.notifications_quiet_start, prefs.notifications_quiet_end);
        }

        // Any window counts, e.g. a fullscreen video.
        private bool is_app_focused() {
            foreach (var w in window.application.get_windows()) {
                if (w.is_active) return true;
            }
            return false;
        }

        // ---- RSS feeds ----

        private void on_feed_items_loaded(Paperboy.RssSource source, Gee.List<ArticleItem> items, bool in_feed_page) {
            if (window == null) return;
            string key = feed_key(source);
            string scope = feed_scope(source);
            if (is_app_focused() && window.prefs.category == "rssfeed:" + source.url) withdraw(scope);

            var by_id = new Gee.HashMap<string, ArticleItem>();
            var ids = new Gee.ArrayList<string>();
            foreach (var item in items) {
                if (item.url.length == 0) continue;
                string id = window.normalize_article_url(item.url);
                by_id.set(id, item);
                ids.add(id);
            }

            int64 now = GLib.get_real_time() / 1000000;
            var new_ids = store.record_new(scope, ids, now);
            // A background refresh doesn't add to the page, even with the feed open.
            if (in_feed_page) {
                store.clear_unopened(scope);
                // Still new to whoever has the page open.
                if (window.view_state != null) window.view_state.add_new_articles("rssfeed:" + source.url, new_ids);
            } else {
                store.add_unopened(scope, new_ids);
            }
            if (window.sidebar_manager != null) window.sidebar_manager.update_feed_new_dot(source);

            var fresh = new Gee.ArrayList<ArticleItem>();
            foreach (var id in new_ids) {
                var item = by_id.get(id);
                bool viewed = window.article_state_store != null && window.article_state_store.is_viewed(id);
                if (!viewed && is_recent(item.published, now)) fresh.add(item);
            }
            if (fresh.size == 0 || !can_interrupt()) return;
            if (!window.prefs.notifications_rss || !window.prefs.feed_notifications_enabled(key)) return;

            string name = source.get_display_name();
            var logo = window.sidebar_manager != null ? load_icon(window.sidebar_manager.get_icon_path_for_source(source), false) : null;
            if (fresh.size == 1) {
                var item = fresh[0];
                send(scope, item.title, name, logo, "open-article", new GLib.Variant("(sssss)",
                    item.url, item.title, item.source_name ?? "", item.published ?? "", item.category_id));
                return;
            }
            var titles = new Gee.ArrayList<string>();
            foreach (var item in fresh) titles.add(item.title);
            send_group(scope, new_from_heading(titles.size, name), titles, logo, "open-feed", new GLib.Variant.string(key));
        }

        private void on_source_removed(Paperboy.RssSource source) {
            string key = feed_key(source);
            withdraw("feed:" + key);
            store.forget_scope("feed:" + key);
            NewsPreferences.get_instance().set_feed_notifications_enabled(key, false);
        }

        // ---- Categories ----

        public static string category_scope(string category) {
            return "category:" + category;
        }

        // Each outlet's first articles are skipped separately (see NotificationStore.record_new()).
        public static string category_seed_scope(string category, string article_url) {
            var outlet = BuiltinSources.for_source(BuiltinSources.from_url(article_url));
            return category_scope(category) + ":" + (outlet != null ? outlet.id : "other");
        }

        public void watch_categories(CategoryUpdateManager updater) {
            updater.articles_checked.connect(on_category_checked);
            updater.page_loaded.connect(on_category_page_loaded);
        }

        // The ids of `articles` by seed scope, filling `by_id` on the way.
        private Gee.HashMap<string, Gee.ArrayList<string>> group_by_outlet(string category, Gee.List<ArticleItem> articles,
                Gee.HashMap<string, ArticleItem> by_id) {
            var groups = new Gee.HashMap<string, Gee.ArrayList<string>>();
            foreach (var article in articles) {
                if (article.url.length == 0) continue;
                string id = window.normalize_article_url(article.url);
                if (by_id.has_key(id)) continue;
                by_id.set(id, article);
                string seed_scope = category_seed_scope(category, article.url);
                if (!groups.has_key(seed_scope)) groups.set(seed_scope, new Gee.ArrayList<string>());
                groups.get(seed_scope).add(id);
            }
            return groups;
        }

        private void on_category_checked(string category, Gee.List<ArticleItem> articles) {
            if (window == null || !window.prefs.categories.contains(category)) return;
            string scope = category_scope(category);
            var sidebar = window.sidebar_manager;
            // Asked before adding to it: one notification is enough until the category is opened.
            bool already_notified = store.was_notified(scope) && sidebar != null && sidebar.category_has_new(category);

            int64 now = GLib.get_real_time() / 1000000;
            var by_id = new Gee.HashMap<string, ArticleItem>();
            var fresh_ids = new Gee.ArrayList<string>();
            foreach (var group in group_by_outlet(category, articles, by_id).entries) {
                foreach (var id in store.record_new(scope, group.value, now, group.key)) {
                    bool viewed = window.article_state_store != null && window.article_state_store.is_viewed(id);
                    if (!viewed && is_recent(by_id.get(id).published, now)) fresh_ids.add(id);
                }
            }
            store.add_unopened(scope, fresh_ids);
            if (sidebar != null) {
                sidebar.update_badge_for_category(category);
                sidebar.update_category_new_dot(category);
            }

            if (fresh_ids.size == 0 || already_notified || !can_interrupt()) return;
            if (!window.prefs.notifications_categories || !window.prefs.category_notifications_enabled(category)) return;

            string name = window.category_display_name_for(category);
            var icon = load_icon(CategoryIconsUtils.dark_icon_path(category), false, GLYPH_SCALE);
            if (fresh_ids.size == 1) {
                var article = by_id.get(fresh_ids[0]);
                send(scope, article.title, name, icon, "open-article", new GLib.Variant("(sssss)",
                    article.url, article.title, article.source_name ?? "", article.published ?? "", category));
            } else {
                var titles = new Gee.ArrayList<string>();
                foreach (var id in fresh_ids) titles.add(by_id.get(id).title);
                // TRANSLATORS: notification title; %s is a news category, e.g. "12 new in Technology"
                string heading = ngettext("%d new in %s", "%d new in %s", titles.size).printf(titles.size, name);
                send_group(scope, heading, titles, icon, "open-category", new GLib.Variant.string(category));
            }
            store.set_notified(scope);
        }

        // Everything on the page counts as seen, including what no check has come across yet.
        private void on_category_page_loaded(string category, Gee.List<ArticleItem> articles) {
            if (window == null) return;
            string scope = category_scope(category);
            withdraw(scope);
            int64 now = GLib.get_real_time() / 1000000;
            foreach (var group in group_by_outlet(category, articles, new Gee.HashMap<string, ArticleItem>()).entries) {
                // The page may have only some of an outlet's articles, so its first full check does the seeding.
                if (store.is_seeded(group.key)) store.record_new(scope, group.value, now, group.key);
            }
            store.clear_unopened(scope);
            if (window.sidebar_manager != null) window.sidebar_manager.update_category_new_dot(category);
        }

        // ---- Breaking news ----

        public void watch_breaking_news(BreakingNewsWatcher watcher) {
            watcher.articles_checked.connect(on_breaking_news_checked);
        }

        // A story held back here can still be announced by a later check, while it's recent.
        private void on_breaking_news_checked(Gee.List<ArticleItem> articles) {
            if (window == null || !window.prefs.notifications_breaking || !can_interrupt()) return;
            int64 now = GLib.get_real_time() / 1000000;
            var announced = store.get_breaking_alerts(now - 24 * 60 * 60, now);
            if (announced.size >= BREAKING_MAX_PER_DAY) return;

            var story = Paperboy.BreakingStories.find(articles, announced, now);
            if (story.size == 0) return;
            if (window.article_state_store != null) {
                foreach (var article in story) {
                    if (window.article_state_store.is_viewed(window.normalize_article_url(article.url))) return;
                }
            }

            // Every outlet counts as a report, but open one the user hasn't turned off if possible.
            var article = story[0];
            var enabled_sources = window.prefs.preferred_sources;
            foreach (var candidate in story) {
                if (SourceManager.is_from_disabled_builtin(candidate.url, enabled_sources)) continue;
                article = candidate;
                break;
            }
            // TRANSLATORS: shown under the headline; %s is the news outlet, e.g. "Breaking news from NPR"
            string body = _("Breaking news from %s").printf(article.source_name);
            var logo = load_icon(BuiltinSources.logo_path(BuiltinSources.from_name(article.source_name)), false);
            send(BREAKING_SCOPE, article.title, body, logo, "open-article", new GLib.Variant("(sssss)",
                article.url, article.title, article.source_name, article.published, article.category_id));
            store.add_breaking_alert(article.title, now);
        }

        // ---- Daily Brief ----

        public void watch_daily_brief(DailyBriefManager briefs) {
            briefs.build_finished.connect(on_brief_built);
            briefs.unseen_changed.connect(on_brief_unseen_changed);
        }

        // Unlike the rest, a brief that arrives in quiet hours is announced once they end.
        private void on_brief_built(bool ok) {
            if (!ok || announce_brief() || waiting_brief_id != 0) return;
            // Checked often rather than timed, since the computer may sleep or the hours change.
            waiting_brief_id = GLib.Timeout.add_seconds(BRIEF_RETRY_SECONDS, () => {
                if (!announce_brief()) return GLib.Source.CONTINUE;
                waiting_brief_id = 0;
                return GLib.Source.REMOVE;
            });
        }

        private void on_brief_unseen_changed() {
            if (window != null && !window.daily_brief.has_unseen()) withdraw(BRIEF_SCOPE);
        }

        // False if it has to wait. True once it's sent, or there's no need to.
        private bool announce_brief() {
            if (window == null) return true;
            var briefs = window.daily_brief;
            if (!window.prefs.notifications_enabled || !window.prefs.notifications_daily_brief || !briefs.has_unseen()) return true;
            if (is_quiet_now()) return false;
            // The sidebar's dot is in view.
            if (is_app_focused()) return true;

            var titles = new Gee.ArrayList<string>();
            foreach (var story in briefs.brief.stories) titles.add(story.lead.title);
            var icon = load_icon(CategoryIconsUtils.dark_icon_path(DailyBriefPage.CATEGORY_ID), false, GLYPH_SCALE);
            send_group(BRIEF_SCOPE, _("Your Daily Brief is ready"), titles, icon, "open-category",
                new GLib.Variant.string(DailyBriefPage.CATEGORY_ID));
            return true;
        }

        // ---- Podcasts ----

        private void on_podcast_episodes_checked(int64 feed_id, Gee.ArrayList<Paperboy.PodcastEpisode> episodes) {
            if (window == null) return;
            string scope = "podcast:" + feed_id.to_string();
            var by_id = new Gee.HashMap<string, Paperboy.PodcastEpisode>();
            var ids = new Gee.ArrayList<string>();
            foreach (var episode in episodes) {
                string id = episode.episode_id.to_string();
                by_id.set(id, episode);
                ids.add(id);
            }

            int64 now = GLib.get_real_time() / 1000000;
            var playback_state = Paperboy.PodcastPlaybackStateStore.get_instance();
            var titles = new Gee.ArrayList<string>();
            foreach (var id in store.record_new(scope, ids, now)) {
                var episode = by_id.get(id);
                if (!playback_state.is_episode_played(episode.episode_id) && is_recent(episode.published, now)) titles.add(episode.title);
            }
            if (titles.size == 0 || !can_interrupt()) return;
            if (!window.prefs.notifications_podcasts || !window.prefs.podcast_notifications_enabled(feed_id)) return;

            var show = find_subscription(feed_id);
            string name = show != null ? show.title : _("Podcasts");
            // The sidebar has already downloaded the cover.
            var cover = show != null && show.image_url != null ? load_icon(MetaCache.get_instance().get_cached_path(show.image_url), true) : null;
            var target = new GLib.Variant.int64(feed_id);
            if (titles.size == 1) send(scope, titles[0], name, cover, "open-podcast", target);
            else send_group(scope, new_from_heading(titles.size, name), titles, cover, "open-podcast", target);
        }

        private static Paperboy.PodcastSubscription? find_subscription(int64 feed_id) {
            foreach (var sub in Paperboy.PodcastSubscriptionStore.get_instance().get_all_subscriptions()) {
                if (sub.feed_id == feed_id) return sub;
            }
            return null;
        }

        private void on_podcast_viewed(int64 feed_id) {
            withdraw("podcast:" + feed_id.to_string());
        }

        private void on_podcast_removed(int64 feed_id) {
            string scope = "podcast:" + feed_id.to_string();
            withdraw(scope);
            store.forget_scope(scope);
            // Back to the default, in case it's subscribed to again.
            NewsPreferences.get_instance().set_podcast_notifications_enabled(feed_id, true);
        }

        // ---- Sending ----

        private static string new_from_heading(int count, string name) {
            // TRANSLATORS: notification title, e.g. "5 new from Ars Technica"
            return ngettext("%d new from %s", "%d new from %s", count).printf(count, name);
        }

        private void send_group(string scope, string heading, Gee.List<string> titles, GLib.Icon? icon, string action, GLib.Variant target) {
            string body = "";
            for (int i = 0; i < int.min(titles.size, MAX_TITLES_IN_GROUP); i++) {
                body += (i > 0 ? "\n" : "") + titles[i];
            }
            send(scope, heading, body, icon, action, target);
        }

        private void send(string scope, string title, string body, GLib.Icon? icon, string action, GLib.Variant target) {
            if (app == null) return;
            var notification = new GLib.Notification(title);
            notification.set_body(body);
            // GNOME shows a "missing" icon if there's none, not the app's.
            var shown_icon = icon ?? load_icon(DataPathsUtils.find_data_file("icons/128x128/paperboy.png"), true);
            if (shown_icon != null) notification.set_icon(shown_icon);
            notification.set_default_action_and_target_value("app." + action, target);
            app.send_notification(scope, notification);
            sent_scopes.add(scope);
            notification_sent();
        }

        // Shaped like the sidebar's icons, since the desktop shows the image as it is.
        private static GLib.Icon? load_icon(string? path, bool is_cover, double scale = 1.0) {
            if (path == null) return null;
            var image = PixbufUtils.load_sidebar_style(path, ICON_SIZE, is_cover, scale);
            if (image == null) return null;
            try {
                // A Flatpak's files can't be read outside it, so the image itself is sent.
                if (Paperboy.BackgroundPortal.is_sandboxed()) {
                    uint8[] png;
                    image.save_to_buffer(out png, "png");
                    return new GLib.BytesIcon(new GLib.Bytes(png));
                }
                string dir = GLib.Path.build_filename(GLib.Environment.get_user_cache_dir(), "paperboy", "notification_icons");
                GLib.DirUtils.create_with_parents(dir, 0755);
                string file = GLib.Path.build_filename(dir, GLib.Checksum.compute_for_string(GLib.ChecksumType.MD5, path) + ".png");
                image.save(file, "png");
                return new GLib.FileIcon(GLib.File.new_for_path(file));
            } catch (GLib.Error e) {
                debug("NotificationManager: can't save an icon for %s: %s", path, e.message);
                return null;
            }
        }

        private void withdraw(string scope) {
            if (app != null && sent_scopes.remove(scope)) app.withdraw_notification(scope);
        }

        // Called as the app closes: its actions go away with it, so a notification
        // left behind would do nothing when clicked.
        public void withdraw_all() {
            if (waiting_brief_id != 0) GLib.Source.remove(waiting_brief_id);
            waiting_brief_id = 0;
            if (app == null || sent_scopes.size == 0) return;
            foreach (var scope in sent_scopes) app.withdraw_notification(scope);
            sent_scopes.clear();
            try {
                var connection = app.get_dbus_connection();
                if (connection != null) connection.flush_sync();
            } catch (GLib.Error e) {
                debug("NotificationManager: flush failed: %s", e.message);
            }
        }
    }
}
