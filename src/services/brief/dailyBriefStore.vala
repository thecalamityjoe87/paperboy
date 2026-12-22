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
     * DailyBriefStore - keeps the latest Daily Brief on disk, so it's the same all
     * day and there offline. Each new one replaces the last.
     */
    public class DailyBriefStore : GLib.Object {
        // Raise when older files can no longer be read; they're then ignored.
        private const int64 VERSION = 1;

        private static string path() {
            return GLib.Path.build_filename(GLib.Environment.get_user_data_dir(), "paperboy", "daily_brief.json");
        }

        // Null if there's none yet, or it can't be read.
        public static DailyBrief? load() {
            string json;
            try {
                GLib.FileUtils.get_contents(path(), out json);
            } catch (GLib.FileError e) {
                if (!(e is GLib.FileError.NOENT)) warning("DailyBriefStore: couldn't load the brief: %s", e.message);
                return null;
            }
            return from_json(json);
        }

        public static void save(DailyBrief brief) {
            GLib.DirUtils.create_with_parents(GLib.Path.get_dirname(path()), 0755);
            try {
                GLib.FileUtils.set_contents(path(), to_json(brief));
            } catch (GLib.FileError e) {
                warning("DailyBriefStore: couldn't save the brief: %s", e.message);
            }
        }

        // ---- Writing ----

        public static string to_json(DailyBrief brief) {
            var b = new Json.Builder();
            b.begin_object();
            add_int(b, "version", VERSION);
            add_int(b, "built_at", brief.built_at);
            add_string(b, "edition", brief.edition);

            b.set_member_name("stories").begin_array();
            foreach (var story in brief.stories) {
                b.begin_object();
                add_int(b, "lead", story.articles.index_of(story.lead));
                b.set_member_name("articles").begin_array();
                foreach (var article in story.articles) write_article(b, article);
                b.end_array().end_object();
            }
            b.end_array();

            b.set_member_name("quotes").begin_array();
            foreach (var quote in brief.quotes) write_quote(b, quote);
            b.end_array();

            b.set_member_name("games").begin_array();
            foreach (var game in brief.games) write_game(b, game);
            b.end_array();

            b.set_member_name("episodes").begin_array();
            foreach (var episode in brief.episodes) write_episode(b, episode);
            b.end_array();
            b.end_object();

            var generator = new Json.Generator();
            generator.set_root(b.get_root());
            return generator.to_data(null);
        }

        private static void write_article(Json.Builder b, StoryArticle article) {
            b.begin_object();
            add_string(b, "title", article.title);
            add_string(b, "url", article.url);
            add_string(b, "outlet", article.outlet);
            add_string(b, "published", article.published);
            add_string(b, "summary", article.summary);
            add_string(b, "image_url", article.image_url);
            b.end_object();
        }

        private static void write_quote(Json.Builder b, MarketIndexQuote quote) {
            b.begin_object();
            add_string(b, "symbol", quote.symbol);
            add_string(b, "display_name", quote.display_name);
            add_double(b, "price", quote.price);
            add_double(b, "change", quote.change);
            add_double(b, "change_percent", quote.change_percent);
            add_string(b, "last_updated", quote.last_updated);
            b.end_object();
        }

        // Only finished games between two sides are picked, so there's no status or field to keep.
        private static void write_game(Json.Builder b, GameScore game) {
            b.begin_object();
            add_string(b, "league", game.league);
            add_string(b, "league_display_name", game.league_display_name);
            add_string(b, "game_id", game.game_id);
            add_string(b, "home_team", game.home_team);
            add_string(b, "away_team", game.away_team);
            add_string(b, "home_team_abbr", game.home_team_abbr);
            add_string(b, "away_team_abbr", game.away_team_abbr);
            add_string(b, "home_score", game.home_score);
            add_string(b, "away_score", game.away_score);
            add_string(b, "home_logo_url", game.home_logo_url);
            add_string(b, "away_logo_url", game.away_logo_url);
            add_string(b, "home_team_id", game.home_team_id);
            add_string(b, "away_team_id", game.away_team_id);
            add_string(b, "status_detail", game.status_detail);
            if (game.start_time != null) add_int(b, "start_time", game.start_time.to_unix());
            add_string(b, "espn_link", game.espn_link);
            add_string(b, "event_name", game.event_name);
            add_string(b, "round_name", game.round_name);
            b.end_object();
        }

        private static void write_episode(Json.Builder b, PodcastEpisode episode) {
            b.begin_object();
            add_int(b, "episode_id", episode.episode_id);
            add_int(b, "feed_id", episode.feed_id);
            add_string(b, "title", episode.title);
            add_string(b, "description", episode.description);
            add_string(b, "audio_url", episode.audio_url);
            add_int(b, "duration_seconds", episode.duration_seconds);
            add_string(b, "published", episode.published);
            add_string(b, "image_url", episode.image_url);
            add_string(b, "show_title", episode.show_title);
            b.end_object();
        }

        private static void add_string(Json.Builder b, string name, string? value) {
            if (value != null) b.set_member_name(name).add_string_value(value);
        }

        private static void add_int(Json.Builder b, string name, int64 value) {
            b.set_member_name(name).add_int_value(value);
        }

        private static void add_double(Json.Builder b, string name, double value) {
            b.set_member_name(name).add_double_value(value);
        }

        // ---- Reading ----

        // Null if it isn't a brief this version can read.
        public static DailyBrief? from_json(string json) {
            var parser = new Json.Parser();
            try {
                parser.load_from_data(json);
            } catch (GLib.Error e) {
                warning("DailyBriefStore: couldn't read the brief: %s", e.message);
                return null;
            }
            var root = parser.get_root();
            if (root == null || root.get_node_type() != Json.NodeType.OBJECT) return null;
            var o = root.get_object();
            if (o.get_int_member_with_default("version", 0) != VERSION) return null;

            var stories = new Gee.ArrayList<TopStory>();
            foreach (var story_o in objects(o, "stories")) {
                var articles = new Gee.ArrayList<StoryArticle>();
                foreach (var article_o in objects(story_o, "articles")) articles.add(read_article(article_o));
                if (articles.size == 0) continue;
                var story = new TopStory(articles);
                int lead = (int) story_o.get_int_member_with_default("lead", 0);
                if (lead > 0 && lead < articles.size) story.lead = articles[lead];
                stories.add(story);
            }
            if (stories.size == 0) return null;

            var brief = new DailyBrief(o.get_int_member_with_default("built_at", 0), text(o, "edition"), stories);
            foreach (var quote_o in objects(o, "quotes")) brief.quotes.add(read_quote(quote_o));
            foreach (var game_o in objects(o, "games")) brief.games.add(read_game(game_o));
            foreach (var episode_o in objects(o, "episodes")) brief.episodes.add(read_episode(episode_o));
            return brief;
        }

        private static StoryArticle read_article(Json.Object o) {
            var article = new StoryArticle(text(o, "title"), text(o, "url"), text(o, "outlet"));
            article.published = text_or_null(o, "published");
            article.summary = text_or_null(o, "summary");
            article.image_url = text_or_null(o, "image_url");
            return article;
        }

        private static MarketIndexQuote read_quote(Json.Object o) {
            var quote = new MarketIndexQuote(text(o, "symbol"), text(o, "display_name"));
            quote.price = o.get_double_member_with_default("price", 0);
            quote.change = o.get_double_member_with_default("change", 0);
            quote.change_percent = o.get_double_member_with_default("change_percent", 0);
            quote.last_updated = text_or_null(o, "last_updated");
            return quote;
        }

        private static GameScore read_game(Json.Object o) {
            var game = new GameScore(text(o, "league"), text(o, "league_display_name"), text(o, "game_id"));
            game.home_team = text(o, "home_team");
            game.away_team = text(o, "away_team");
            game.home_team_abbr = text(o, "home_team_abbr");
            game.away_team_abbr = text(o, "away_team_abbr");
            game.home_score = text(o, "home_score");
            game.away_score = text(o, "away_score");
            game.home_logo_url = text_or_null(o, "home_logo_url");
            game.away_logo_url = text_or_null(o, "away_logo_url");
            game.home_team_id = text_or_null(o, "home_team_id");
            game.away_team_id = text_or_null(o, "away_team_id");
            game.status = GameStatus.FINAL;
            game.status_detail = text(o, "status_detail");
            int64 start_time = o.get_int_member_with_default("start_time", 0);
            if (start_time > 0) game.start_time = new GLib.DateTime.from_unix_utc(start_time);
            game.espn_link = text(o, "espn_link");
            game.event_name = text(o, "event_name");
            game.round_name = text(o, "round_name");
            return game;
        }

        private static PodcastEpisode read_episode(Json.Object o) {
            var episode = new PodcastEpisode();
            episode.episode_id = o.get_int_member_with_default("episode_id", 0);
            episode.feed_id = o.get_int_member_with_default("feed_id", 0);
            episode.title = text(o, "title");
            episode.description = text_or_null(o, "description");
            episode.audio_url = text(o, "audio_url");
            episode.duration_seconds = o.get_int_member_with_default("duration_seconds", 0);
            episode.published = text_or_null(o, "published");
            episode.image_url = text_or_null(o, "image_url");
            episode.show_title = text(o, "show_title");
            return episode;
        }

        private static string text(Json.Object o, string name) {
            return text_or_null(o, name) ?? "";
        }

        private static string? text_or_null(Json.Object o, string name) {
            return o.has_member(name) ? o.get_string_member(name) : null;
        }

        private static Gee.ArrayList<Json.Object> objects(Json.Object o, string name) {
            var found = new Gee.ArrayList<Json.Object>();
            var node = o.get_member(name);
            if (node == null || node.get_node_type() != Json.NodeType.ARRAY) return found;
            foreach (var element in node.get_array().get_elements()) {
                if (element.get_node_type() == Json.NodeType.OBJECT) found.add(element.get_object());
            }
            return found;
        }
    }
}
