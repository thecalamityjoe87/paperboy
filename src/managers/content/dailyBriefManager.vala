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
     * DailyBriefManager - builds the Daily Brief once a day, at the hour set in
     * preferences or the next time Paperboy is running and online after it.
     */
    public class DailyBriefManager : GLib.Object {
        private const uint TICK_SECONDS = 60;
        private const int64 RETRY_SECONDS = 15 * 60;

        private weak NewsWindow window;
        private uint tick_id = 0;
        private int64 last_failed_at = 0;
        private int64 last_filled_at = 0;
        private bool filling = false;

        // The latest one, from an earlier day until today's is ready. Null before the first.
        public Paperboy.DailyBrief? brief { get; private set; }
        public bool building { get; private set; default = false; }

        // Whether it worked or not; `brief` keeps the previous one if it didn't.
        public signal void build_finished(bool ok);
        // Sections of `brief` that were empty have something in them now.
        public signal void gaps_filled();
        // For the sidebar's dot.
        public signal void unseen_changed();

        public DailyBriefManager(NewsWindow window) {
            this.window = window;
            brief = Paperboy.DailyBriefStore.load();
            window.prefs.daily_brief_changed.connect(on_settings_changed);
            Paperboy.PodcastSubscriptionStore.get_instance().subscription_added.connect(on_podcast_added);
        }

        // Its episodes can fill an empty section right away.
        private void on_podcast_added() {
            last_filled_at = 0;
        }

        // Nothing counts as unseen while it's off.
        private void on_settings_changed() {
            unseen_changed();
        }

        ~DailyBriefManager() {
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

        // The user asked to see the brief, so this works with manual updates too, and
        // doesn't wait to try again after a failure.
        public void build_if_due() {
            if (!window.prefs.daily_brief_enabled || building || !needs_build() || !is_online()) return;
            build.begin();
        }

        // Sections can be empty because they couldn't be loaded, or a first show has been
        // followed since. Often there's just nothing new, so not each time the page opens.
        public void fill_gaps_if_any() {
            if (!window.prefs.daily_brief_enabled || building || filling || needs_build() || !is_online()) return;
            if (GLib.get_real_time() / 1000000 - last_filled_at < RETRY_SECONDS) return;
            var subscriptions = Paperboy.PodcastSubscriptionStore.get_instance().get_all_subscriptions();
            if (Paperboy.DailyBriefBuilder.has_gaps(brief, subscriptions.size > 0)) fill_gaps.begin(subscriptions);
        }

        private async void fill_gaps(Gee.List<Paperboy.PodcastSubscription> subscriptions) {
            filling = true;
            last_filled_at = GLib.get_real_time() / 1000000;
            var current = brief;
            bool filled = yield Paperboy.DailyBriefBuilder.fill_gaps(current, subscriptions, window.session);
            filling = false;
            // A new one can have been built meanwhile.
            if (!filled || current != brief) return;
            Paperboy.DailyBriefStore.save(current);
            gaps_filled();
        }

        private void tick() {
            var updater = window.feed_updater;
            if (updater == null || updater.is_paused() || is_manual()) return;
            if (GLib.get_real_time() / 1000000 - last_failed_at < RETRY_SECONDS) return;
            build_if_due();
        }

        private static bool is_online() {
            return GLib.NetworkMonitor.get_default().get_network_available();
        }

        public bool is_manual() {
            return window.feed_updater != null && window.feed_updater.get_update_interval_seconds() < 0;
        }

        public bool has_unseen() {
            return window.prefs.daily_brief_enabled && brief != null && brief.built_at != window.prefs.daily_brief_seen;
        }

        public void mark_seen() {
            if (!has_unseen()) return;
            window.prefs.daily_brief_seen = brief.built_at;
            unseen_changed();
        }

        public bool needs_build() {
            return brief == null || brief.edition != GoogleNewsUtils.ceid()
                || is_due(new GLib.DateTime.now_local(), window.prefs.daily_brief_hour, brief.built_at);
        }

        // Whether the hour has come around since the last brief was built.
        public static bool is_due(GLib.DateTime now, int hour, int64 built_at) {
            // Built while the clock was wrong.
            if (built_at > now.to_unix()) return true;
            var latest = at_hour(now, hour);
            if (latest.compare(now) > 0) latest = at_hour(now.add_days(-1), hour);
            return built_at < latest.to_unix();
        }

        // The next time a brief is due after `now`.
        public static GLib.DateTime next_hour(GLib.DateTime now, int hour) {
            var next = at_hour(now, hour);
            return next.compare(now) > 0 ? next : at_hour(now.add_days(1), hour);
        }

        private static GLib.DateTime at_hour(GLib.DateTime day, int hour) {
            return new GLib.DateTime(day.get_timezone(), day.get_year(), day.get_month(), day.get_day_of_month(), hour, 0, 0);
        }

        private async void build() {
            building = true;
            var subscriptions = Paperboy.PodcastSubscriptionStore.get_instance().get_all_subscriptions();
            var built = yield Paperboy.DailyBriefBuilder.build(subscriptions, window.session);
            building = false;
            if (built != null) {
                last_failed_at = 0;
                brief = built;
                Paperboy.DailyBriefStore.save(built);
            } else {
                last_failed_at = GLib.get_real_time() / 1000000;
                debug("DailyBriefManager: couldn't build the brief, will try again");
            }
            build_finished(built != null);
            if (built != null) unseen_changed();
        }
    }
}
