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
     * DailyBriefPicker - chooses which scores, index quotes and podcast episodes
     * the Daily Brief shows. TopStoriesService picks the stories.
     */
    public class DailyBriefPicker : GLib.Object {
        public const int MAX_GAMES = 4;
        public const int MAX_EPISODES = 2;
        // From the start of the game, so about a day after it ended.
        private const int64 GAME_MAX_AGE_SECONDS = 27 * 60 * 60;
        private const int64 EPISODE_MAX_AGE_SECONDS = 24 * 60 * 60;
        // S&P 500, Nasdaq, Dow.
        private const string[] INDEX_SYMBOLS = { "SPY", "QQQ", "DIA" };

        private delegate string GroupFunc<G>(G item);

        // The latest results: overtime first, then the closest, and one from each
        // league before a second from any. Leagues of the reader's own country lead.
        public static Gee.ArrayList<GameScore> pick_games(Gee.List<GameScore> games, int64 now, int max = MAX_GAMES) {
            var ranks = new Gee.HashMap<string, int>();
            var keys = SportsScoresService.league_keys();
            for (int i = 0; i < keys.size; i++) {
                ranks[keys[i]] = SportsScoresService.is_home_league(keys[i]) ? i : i + keys.size;
            }

            var finished = new Gee.ArrayList<GameScore>();
            var seen = new Gee.HashSet<string>();
            foreach (var game in games) {
                if (is_recent_result(game, now) && seen.add(game.league + "|" + game.game_id)) finished.add(game);
            }
            finished.sort((a, b) => {
                bool a_overtime = went_to_overtime(a.status_detail), b_overtime = went_to_overtime(b.status_detail);
                if (a_overtime != b_overtime) return a_overtime ? -1 : 1;
                int a_rank = ranks.has_key(a.league) ? ranks[a.league] : int.MAX;
                int b_rank = ranks.has_key(b.league) ? ranks[b.league] : int.MAX;
                if (a_rank != b_rank) return a_rank < b_rank ? -1 : 1;
                int a_margin = score_margin(a), b_margin = score_margin(b);
                if (a_margin != b_margin) return a_margin < b_margin ? -1 : 1;
                return b.start_time.compare(a.start_time);
            });
            return spread<GameScore>(finished, (game) => { return game.league; }, max);
        }

        private static bool is_recent_result(GameScore game, int64 now) {
            if (game.status != GameStatus.FINAL || game.no_result || game.start_time == null) return false;
            // Golf and racing have a leaderboard instead of two sides.
            if (game.field != null || game.home_team.length == 0 || game.away_team.length == 0) return false;
            if (game.home_score.length == 0 || game.away_score.length == 0) return false;
            int64 age = now - game.start_time.to_unix();
            return age >= 0 && age <= GAME_MAX_AGE_SECONDS;
        }

        // ESPN's detail for a finished game, e.g. "Final/2OT", "Final/SO", "Final/11"
        // (extra innings; "Final/7" is a shortened game), "AET" or "FT-Pens".
        public static bool went_to_overtime(string status_detail) {
            string detail = status_detail.strip().up();
            if (detail == "AET" || detail == "FT-PENS") return true;
            if (!detail.has_prefix("FINAL/")) return false;
            string extra = detail.substring("FINAL/".length).strip();
            return extra.has_suffix("OT") || extra == "SO" || int.parse(extra) > 9;
        }

        // Scores that aren't plain numbers, e.g. a fight's "W", count as the least close.
        private static int score_margin(GameScore game) {
            int home = 0, away = 0;
            if (!int.try_parse(game.home_score, out home) || !int.try_parse(game.away_score, out away)) return int.MAX;
            return (home - away).abs();
        }

        public static Gee.ArrayList<MarketIndexQuote> pick_quotes(Gee.List<MarketIndexQuote> quotes) {
            var picks = new Gee.ArrayList<MarketIndexQuote>();
            foreach (string symbol in INDEX_SYMBOLS) {
                foreach (var quote in quotes) if (quote.symbol == symbol && quote.price > 0) picks.add(quote);
            }
            return picks;
        }

        // The last day's episodes, newest first, and one from each show before a second from any.
        public static Gee.ArrayList<PodcastEpisode> pick_episodes(Gee.List<PodcastEpisode> episodes, int64 now, int max = MAX_EPISODES) {
            var recent = new Gee.ArrayList<PodcastEpisode>();
            foreach (var episode in episodes) {
                int64 age = now - published_at(episode);
                if (age >= 0 && age <= EPISODE_MAX_AGE_SECONDS) recent.add(episode);
            }
            recent.sort((a, b) => {
                int64 a_time = published_at(a), b_time = published_at(b);
                return a_time == b_time ? 0 : (a_time > b_time ? -1 : 1);
            });
            return spread<PodcastEpisode>(recent, (episode) => { return episode.feed_id.to_string(); }, max);
        }

        private static int64 published_at(PodcastEpisode episode) {
            var date = DateUtils.parse_published_datetime(episode.published);
            return date != null ? date.to_unix() : 0;
        }

        // Up to `max` items: the first of each group in their order, then the second of each, and so on.
        private static Gee.ArrayList<G> spread<G>(Gee.List<G> items, GroupFunc<G> group_of, int max) {
            var picks = new Gee.ArrayList<G>();
            var left = new Gee.ArrayList<G>();
            left.add_all(items);
            while (left.size > 0) {
                var used = new Gee.HashSet<string>();
                var skipped = new Gee.ArrayList<G>();
                foreach (var item in left) {
                    if (!used.add(group_of(item))) {
                        skipped.add(item);
                        continue;
                    }
                    if (picks.size >= max) return picks;
                    picks.add(item);
                }
                left = skipped;
            }
            return picks;
        }
    }
}
