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

namespace Paperboy {

    /**
     * DailyBriefBuilder - puts a Daily Brief together from the news, markets,
     * sports and podcast services. Call from the main thread.
     */
    public class DailyBriefBuilder : GLib.Object {
        // Enough to cover a day, even for an hourly show.
        private const int EPISODES_PER_SHOW = 24;

        // Null if the stories can't be loaded. Any other section that can't be is left empty.
        public static async DailyBrief? build(Gee.List<PodcastSubscription> subscriptions, Soup.Session session) {
            int64 now = GLib.get_real_time() / 1000000;
            string edition = GoogleNewsUtils.ceid();
            // All at once, so the brief takes as long as the slowest section, not all of them in turn.
            Gee.ArrayList<TopStory>? stories = null;
            var quotes = new Gee.ArrayList<MarketIndexQuote>();
            var games = new Gee.ArrayList<GameScore>();
            var episodes = new Gee.ArrayList<PodcastEpisode>();
            int pending = 4;
            load_stories.begin(GoogleNewsUtils.top_stories_url(), now, (obj, res) => {
                stories = load_stories.end(res);
                if (--pending == 0) build.callback();
            });
            load_quotes.begin((obj, res) => {
                quotes = load_quotes.end(res);
                if (--pending == 0) build.callback();
            });
            load_games.begin((obj, res) => {
                games = load_games.end(res);
                if (--pending == 0) build.callback();
            });
            load_episodes.begin(subscriptions, session, (obj, res) => {
                episodes = load_episodes.end(res);
                if (--pending == 0) build.callback();
            });
            yield;
            if (stories == null) return null;

            var brief = new DailyBrief(now, edition, stories);
            brief.quotes = DailyBriefPicker.pick_quotes(quotes);
            brief.games = DailyBriefPicker.pick_games(games, now);
            brief.episodes = DailyBriefPicker.pick_episodes(episodes, now);
            return brief;
        }

        // Whether a section is empty that might not have to be.
        public static bool has_gaps(DailyBrief brief, bool follows_podcasts) {
            return brief.quotes.size == 0 || brief.games.size == 0 || (brief.episodes.size == 0 && follows_podcasts);
        }

        // Loads the empty sections again and leaves the rest as it is. True if any has something in it now.
        public static async bool fill_gaps(DailyBrief brief, Gee.List<PodcastSubscription> subscriptions, Soup.Session session) {
            int64 now = GLib.get_real_time() / 1000000;
            bool filled = false;
            if (brief.quotes.size == 0) {
                brief.quotes = DailyBriefPicker.pick_quotes(yield load_quotes());
                filled = brief.quotes.size > 0;
            }
            if (brief.games.size == 0) {
                brief.games = DailyBriefPicker.pick_games(yield load_games(), now);
                filled = filled || brief.games.size > 0;
            }
            if (brief.episodes.size == 0) {
                brief.episodes = DailyBriefPicker.pick_episodes(yield load_episodes(subscriptions, session), now);
                filled = filled || brief.episodes.size > 0;
            }
            return filled;
        }

        private static async Gee.ArrayList<TopStory>? load_stories(string feed_url, int64 now) {
            Gee.ArrayList<TopStory>? picks = null;
            new GLib.Thread<void*>("daily-brief", () => {
                var stories = TopStoriesService.fetch_sync(feed_url);
                if (stories != null) picks = TopStoriesService.pick(stories, now);
                if (picks != null) add_details(picks, now);
                GLib.Idle.add(() => {
                    load_stories.callback();
                    return GLib.Source.REMOVE;
                });
                return null;
            });
            yield;
            return picks != null && picks.size > 0 ? picks : null;
        }

        // Each story's pages at the same time, since waiting for them is most of the build.
        // Blocking - call off the main thread.
        private static void add_details(Gee.List<TopStory> stories, int64 now) {
            GLib.Thread<void*>[] threads = {};
            foreach (var story in stories) {
                threads += new GLib.Thread<void*>("daily-brief-story", () => {
                    TopStoriesService.add_details(story, now);
                    return null;
                });
            }
            foreach (unowned GLib.Thread<void*> thread in threads) thread.join();
        }

        private static async Gee.ArrayList<MarketIndexQuote> load_quotes() {
            var all = new Gee.ArrayList<MarketIndexQuote>();
            MarketIndicesService.fetch_indices((quotes) => {
                if (quotes != null) all.add_all(quotes);
                load_quotes.callback();
            });
            yield;
            return all;
        }

        // General results, so the leagues that are on by default rather than the reader's own choice.
        private static async Gee.ArrayList<GameScore> load_games() {
            var all = new Gee.ArrayList<GameScore>();
            int pending = 0;
            foreach (string league in SportsScoresService.league_keys()) {
                if (!SportsScoresService.enabled_by_default(league)) continue;
                pending++;
                SportsScoresService.fetch_recent(league, (key, games) => {
                    if (games != null) all.add_all(games);
                    if (--pending == 0) load_games.callback();
                });
            }
            if (pending > 0) yield;
            return all;
        }

        // One show at a time, since there can be many.
        private static async Gee.ArrayList<PodcastEpisode> load_episodes(Gee.List<PodcastSubscription> subscriptions, Soup.Session session) {
            var all = new Gee.ArrayList<PodcastEpisode>();
            foreach (var show in subscriptions) {
                foreach (var episode in yield load_show(show, session)) {
                    // Missing from the episodes of shows added by their feed's address.
                    if (episode.feed_id == 0) episode.feed_id = show.feed_id;
                    if (episode.show_title.length == 0) episode.show_title = show.title;
                    if (episode.image_url == null) episode.image_url = show.image_url;
                    all.add(episode);
                }
            }
            return all;
        }

        private static async Gee.ArrayList<PodcastEpisode> load_show(PodcastSubscription show, Soup.Session session) {
            var found = new Gee.ArrayList<PodcastEpisode>();
            if (show.feed_id > 0) {
                PodcastIndexService.get_instance().episodes_for_feed(show.feed_id, EPISODES_PER_SHOW, (episodes) => {
                    found = episodes;
                    load_show.callback();
                });
            } else {
                PodcastFeedResolver.get_instance().fetch_episodes(show.feed_url, show.title, show.image_url, session, (episodes) => {
                    found = episodes;
                    load_show.callback();
                });
            }
            yield;
            return found;
        }
    }
}
