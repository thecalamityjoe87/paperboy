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
     * TrayManager - shows the tray icon while background mode is on, and keeps its
     * menu current: the latest unread headlines, podcast controls, and ways to
     * open the Daily Brief, and to refresh, open and quit Paperboy. The icon has a dot while there's a
     * notification sent since the window was last in use.
     */
    public class TrayManager : GLib.Object {
        private const string ICON_NAME = "io.github.thecalamityjoe87.Paperboy-tray-symbolic";
        private const string UNSEEN_ICON_NAME = "io.github.thecalamityjoe87.Paperboy-tray-unseen-symbolic";
        private const int MAX_HEADLINES = 5;
        private const int MAX_CANDIDATES = 1500;
        private const int MAX_LABEL_CHARS = 70;
        private const uint UPDATE_DELAY_SECONDS = 2;

        private weak NewsWindow window;
        private weak GLib.Application app;
        private Paperboy.TrayIcon? icon = null;
        private uint update_id = 0;
        private bool has_unseen = false;

        public delegate bool UrlTest(string url);

        public TrayManager(NewsWindow window, GLib.Application app) {
            this.window = window;
            this.app = app;
            window.prefs.run_in_background_changed.connect(sync_visibility);
            window.prefs.daily_brief_changed.connect(queue_update);
            Paperboy.RssSourceStore.get_instance().items_loaded.connect(queue_update);
            if (window.article_state_store != null) window.article_state_store.viewed_status_changed.connect(queue_update);
            window.podcast_playback.playback_state_changed.connect(queue_update);
            window.podcast_playback.episode_changed.connect(queue_update);
            if (window.notification_manager != null) window.notification_manager.notification_sent.connect(on_notification_sent);
            window.notify["is-active"].connect(on_window_active_changed);
            sync_visibility();
        }

        ~TrayManager() {
            hide();
        }

        public void hide() {
            if (update_id != 0) GLib.Source.remove(update_id);
            update_id = 0;
            if (icon != null) icon.hide();
            icon = null;
        }

        private void sync_visibility() {
            if (!window.prefs.run_in_background) {
                hide();
                return;
            }
            if (icon != null) return;
            icon = new Paperboy.TrayIcon(has_unseen ? UNSEEN_ICON_NAME : ICON_NAME, icon_folder());
            if (Gtk.Widget.get_default_direction() == Gtk.TextDirection.RTL) icon.menu.use_right_to_left();
            icon.menu.opening.connect(update_menu);
            icon.item.activated.connect(open_window);
            update_menu();
            icon.show();
        }

        private void on_notification_sent() {
            set_unseen(true);
        }

        private void on_window_active_changed() {
            if (window != null && window.is_active) set_unseen(false);
        }

        private void set_unseen(bool unseen) {
            has_unseen = unseen;
            if (icon != null) icon.item.change_icon(unseen ? UNSEEN_ICON_NAME : ICON_NAME);
        }

        // The folder holding the icon itself, not the theme folder above it: Ubuntu's tray
        // searches nothing but this path, and only looks in subfolders if there's an
        // index.theme, which ours don't have. A Flatpak's own files aren't visible outside
        // it, but its icons are exported to the system's theme.
        private static string icon_folder() {
            if (Paperboy.BackgroundPortal.is_sandboxed()) return "";
            string icon_file = "icons/hicolor/scalable/actions/" + ICON_NAME + ".svg";
            string? file = DataPathsUtils.find_data_file(icon_file);
            if (file == null) {
                // The AppImage only has it in its icon theme folder.
                foreach (string dir in DataPathsUtils.get_system_data_dirs()) {
                    string path = GLib.Path.build_filename(dir, icon_file);
                    if (GLib.FileUtils.test(path, GLib.FileTest.EXISTS)) {
                        file = path;
                        break;
                    }
                }
            }
            return file != null ? GLib.File.new_for_path(GLib.Path.get_dirname(file)).get_path() ?? "" : "";
        }

        private void queue_update() {
            if (icon == null || update_id != 0) return;
            update_id = GLib.Timeout.add_seconds(UPDATE_DELAY_SECONDS, () => {
                update_id = 0;
                update_menu();
                return GLib.Source.REMOVE;
            });
        }

        // ---- Menu ----

        private void update_menu() {
            if (icon == null || window == null) return;
            var items = new Gee.ArrayList<Paperboy.TrayMenuItem>();
            add_headlines(items);

            var episode = window.podcast_playback.get_current_episode();
            if (episode != null) {
                bool playing = window.podcast_playback.is_playing();
                items.add(new Paperboy.TrayMenuItem(playing ? _("Pause podcast") : _("Resume podcast"), "podcast", () => {
                    if (window != null) window.podcast_playback.toggle_play_pause();
                }));
            }
            if (window.prefs.daily_brief_enabled) {
                items.add(new Paperboy.TrayMenuItem(_("Today's brief"), "brief", () => {
                    use_activation_token();
                    if (app != null) app.activate_action("open-category", new GLib.Variant.string(DailyBriefPage.CATEGORY_ID));
                }));
            }
            items.add(new Paperboy.TrayMenuItem(_("Refresh news"), "refresh", () => {
                if (window != null) window.refresh_quietly();
            }));
            items.add(new Paperboy.TrayMenuItem(_("Open Paperboy"), "open", () => { open_window(); }));
            items.add(new Paperboy.TrayMenuItem(_("Quit"), "quit", () => {
                if (app != null) app.activate_action("quit", null);
            }));
            icon.menu.set_items(items);
        }

        // From My Feed, or the Front Page if that's off or still empty.
        private void add_headlines(Gee.ArrayList<Paperboy.TrayMenuItem> items) {
            var store = window.article_state_store;
            if (store == null) return;
            var cached = Paperboy.RssArticleCache.get_instance().get_all_cached_articles(MAX_CANDIDATES);
            string[] categories = window.prefs.personalized_feed_enabled ? new string[] { "myfeed", "frontpage" } : new string[] { "frontpage" };
            foreach (string category in categories) {
                var urls = store.get_articles_for_category(category);
                if (urls == null || urls.size == 0) continue;
                var headlines = pick_headlines(cached, urls, (url) => { return store.is_viewed(url); }, MAX_HEADLINES);
                if (headlines.size == 0) continue;

                items.add(new Paperboy.TrayMenuItem(category == "myfeed" ? _("My Feed") : _("Front Page")));
                foreach (var article in headlines) items.add(headline_item(article));
                items.add(new Paperboy.TrayMenuItem.divider());
                return;
            }
        }

        private Paperboy.TrayMenuItem headline_item(Paperboy.RssArticleCache.CachedArticle article) {
            var target = new GLib.Variant("(sssss)", article.url, article.title, article.source_name ?? "",
                article.published_date ?? "", article.category_id ?? "");
            return new Paperboy.TrayMenuItem(headline_label(article.title, article.source_name), article.url, () => {
                use_activation_token();
                if (app != null) app.activate_action("open-article", target);
            });
        }

        // The newest unread articles among `wanted` (normalized URLs), one per story title.
        public static Gee.ArrayList<Paperboy.RssArticleCache.CachedArticle?> pick_headlines(
                Gee.List<Paperboy.RssArticleCache.CachedArticle?> cached, Gee.Set<string> wanted, UrlTest is_viewed, int max) {
            var published = new Gee.HashMap<string, int64?>();
            var titles = new Gee.HashSet<string>();
            var picks = new Gee.ArrayList<Paperboy.RssArticleCache.CachedArticle?>();
            foreach (var article in cached) {
                string url = UrlUtils.normalize_article_url(article.url);
                if (!wanted.contains(url) || is_viewed(url) || !titles.add(article.title)) continue;
                var dt = DateUtils.parse_published_datetime(article.published_date);
                published.set(article.url, dt != null ? dt.to_unix() : 0);
                picks.add(article);
            }
            picks.sort((a, b) => {
                int64 x = published.get(a.url), y = published.get(b.url);
                return x == y ? 0 : (x > y ? -1 : 1);
            });
            while (picks.size > max) picks.remove_at(picks.size - 1);
            return picks;
        }

        // "Title · Source", shortening only the title.
        public static string headline_label(string title, string? source) {
            string suffix = source != null && source.length > 0 ? " · " + source : "";
            int room = int.max(20, MAX_LABEL_CHARS - suffix.char_count());
            string shown = title;
            if (title.char_count() > room) shown = title.substring(0, title.index_of_nth_char(room - 1)).chomp() + "…";
            return shown + suffix;
        }

        // ---- Window ----

        private void open_window() {
            use_activation_token();
            if (window != null) window.present();
        }

        // Raises the window by itself on Wayland, so it's only for items that open it.
        private void use_activation_token() {
            string? token = icon != null ? icon.item.take_activation_token() : null;
            if (window != null && token != null) window.set_startup_id(token);
        }
    }
}
