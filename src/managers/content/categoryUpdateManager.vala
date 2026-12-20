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
     * CategoryUpdateManager - checks the followed categories for new articles, for
     * their sidebar dots, unread counts and notifications (see NotificationManager).
     *
     * One due category is checked per tick, from the enabled built-in outlets' feeds.
     * Pauses and slows down when FeedUpdateManager does, and follows the same interval.
     */
    public class CategoryUpdateManager : GLib.Object {
        private const uint TICK_SECONDS = 60;
        // The outlets answer separately, so wait this long after the last article.
        private const int64 SETTLE_SECONDS = 8;

        private class Batch {
            public Gee.ArrayList<ArticleItem> articles = new Gee.ArrayList<ArticleItem>();
            public int64 last_added_at = 0;
        }

        private weak NewsWindow window;
        private uint tick_id = 0;
        private Gee.HashMap<string, int64?> checked_at = new Gee.HashMap<string, int64?>();
        private Gee.HashSet<string> requested = new Gee.HashSet<string>();
        private Gee.HashMap<string, Batch> checks = new Gee.HashMap<string, Batch>();
        private Gee.HashMap<string, Batch> pages = new Gee.HashMap<string, Batch>();

        // A background check finished.
        public signal void articles_checked(string category, Gee.List<ArticleItem> articles);
        // The category's own page showed these.
        public signal void page_loaded(string category, Gee.List<ArticleItem> articles);

        public CategoryUpdateManager(NewsWindow window) {
            this.window = window;
        }

        ~CategoryUpdateManager() {
            stop();
        }

        public void start() {
            if (tick_id != 0) return;
            tick();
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

        // The user asked, so this works in manual mode too. Still one category per tick.
        public void check_all_soon() {
            requested.add_all(window.prefs.categories);
        }

        public static bool is_due(int64 last_checked_at, int64 interval, int64 now) {
            return interval >= 0 && now - last_checked_at >= interval;
        }

        private void tick() {
            var updater = window.feed_updater;
            if (updater == null || !GLib.NetworkMonitor.get_default().get_network_available()) return;
            var prefs = window.prefs;
            int64 now = GLib.get_real_time() / 1000000;
            int64 update_interval = updater.get_update_interval_seconds();
            bool paused = updater.is_paused();

            string? next = null;
            int64 oldest = int64.MAX;
            foreach (var category in prefs.categories) {
                int64 last = checked_at.has_key(category) ? (int64) checked_at[category] : 0;
                if (!requested.contains(category)) {
                    if (paused || update_interval < 0) continue;
                    bool notifying = prefs.notifications_enabled && prefs.notifications_categories
                        && prefs.category_notifications_enabled(category);
                    int64 interval = FeedUpdateManager.base_check_interval(update_interval, false, notifying, updater.is_constrained());
                    if (!is_due(last, interval, now)) continue;
                }
                if (last < oldest) {
                    next = category;
                    oldest = last;
                }
            }
            if (next == null) return;

            requested.remove(next);
            checked_at[next] = now;
            GLib.debug("Category check: %s", next);
            string category = next;
            UnreadFetchService.check_category(window, category, (item) => add_article(checks, category, item, false));
        }

        // Called for every article a page shows; only followed categories matter here.
        public void note_shown(ArticleItem item) {
            string? category = window.prefs.category;
            if (category == null || !window.prefs.categories.contains(category)) return;
            // A search shows only part of the category.
            if (window.get_current_search_query().length > 0) return;
            add_article(pages, category, item, true);
        }

        private void add_article(Gee.HashMap<string, Batch> batches, string category, ArticleItem item, bool is_page) {
            var batch = batches[category];
            bool is_first = batch == null;
            if (is_first) {
                batch = new Batch();
                batches[category] = batch;
            }
            batch.articles.add(item);
            batch.last_added_at = GLib.get_monotonic_time() / 1000000;
            if (!is_first) return;

            GLib.Timeout.add_seconds(2, () => {
                if (GLib.get_monotonic_time() / 1000000 - batch.last_added_at < SETTLE_SECONDS) return GLib.Source.CONTINUE;
                batches.unset(category);
                if (is_page) page_loaded(category, batch.articles);
                else articles_checked(category, batch.articles);
                return GLib.Source.REMOVE;
            });
        }
    }
}
