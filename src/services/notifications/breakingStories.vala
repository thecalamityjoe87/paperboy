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
     * BreakingStories - finds the story several outlets have just reported.
     *
     * Headlines count as the same story when they share enough distinctive words,
     * so it only works on English ones. Wording varies between outlets, so this
     * misses some stories; that's better than alerting about unrelated ones.
     */
    public class BreakingStories : GLib.Object {
        public const int MIN_OUTLETS = 3;
        public const int64 WINDOW_SECONDS = 80 * 60;
        private const int MIN_SHARED_WORDS = 3;

        private const string STOP_WORDS = " a about after against all amid an and are as at back be been before being but by can "
            + "could day did do for from get gets had has have he her him his how if in into is it its just latest live may "
            + "more most new news not now of off on one or our out over people said say says she should some than that the "
            + "their them then there these they this to today top two under up update updates us video was watch we week "
            + "were what when where which who why will with would year years you your ";

        private class Report {
            public ArticleItem article;
            public Gee.HashSet<string> words;
        }

        /**
         * The articles about the most widely reported recent story, in the order given,
         * or an empty list. Skips stories matching any of the `announced` headlines.
         */
        public static Gee.ArrayList<ArticleItem> find(Gee.List<ArticleItem> articles, Gee.Collection<string> announced, int64 now) {
            var recent = new Gee.ArrayList<Report>();
            foreach (var article in articles) {
                var published = DateUtils.parse_published_datetime(article.published);
                if (published == null) continue;
                int64 age = now - published.to_unix();
                if (age < 0 || age >= WINDOW_SECONDS) continue;
                recent.add(new Report() { article = article, words = distinctive_words(article.title) });
            }
            var known = new Gee.ArrayList<Gee.HashSet<string>>();
            foreach (string title in announced) known.add(distinctive_words(title));

            var best = new Gee.ArrayList<ArticleItem>();
            int best_outlets = MIN_OUTLETS - 1;
            foreach (var candidate in recent) {
                var story = new Gee.ArrayList<ArticleItem>();
                var outlets = new Gee.HashSet<string>();
                bool is_known = false;
                foreach (var report in recent) {
                    if (!is_same_story(candidate.words, report.words)) continue;
                    story.add(report.article);
                    outlets.add(report.article.source_name);
                    foreach (var words in known) is_known = is_known || is_same_story(words, report.words);
                }
                if (is_known || outlets.size <= best_outlets) continue;
                best = story;
                best_outlets = outlets.size;
            }
            return best;
        }

        public static bool matches(string a, string b) {
            return is_same_story(distinctive_words(a), distinctive_words(b));
        }

        // At least three words in common, making up 40% of the shorter headline.
        private static bool is_same_story(Gee.HashSet<string> a, Gee.HashSet<string> b) {
            int shared = 0;
            foreach (string word in a) if (b.contains(word)) shared++;
            return shared >= MIN_SHARED_WORDS && shared * 5 >= int.min(a.size, b.size) * 2;
        }

        private static Gee.HashSet<string> distinctive_words(string title) {
            var words = new Gee.HashSet<string>();
            var word = new GLib.StringBuilder();
            bool in_suffix = false; // past an apostrophe, e.g. the "s" in "Maduro's"
            unichar c;
            int i = 0;
            string text = title.down();
            while (text.get_next_char(ref i, out c)) {
                if (c.isalnum()) {
                    if (!in_suffix) word.append_unichar(c);
                } else if ((c == '\'' || c == '’') && word.len > 0) {
                    in_suffix = true;
                } else {
                    add_word(words, word.str);
                    word.truncate();
                    in_suffix = false;
                }
            }
            add_word(words, word.str);
            return words;
        }

        private static void add_word(Gee.HashSet<string> words, string raw) {
            string word = raw;
            int length = word.char_count();
            // Plurals, so "strike" matches "strikes".
            if (length > 4 && word.has_suffix("s") && !word.has_suffix("ss")) {
                word = word.substring(0, word.length - 1);
                length--;
            }
            if (length > 2 && !STOP_WORDS.contains(" " + word + " ")) words.add(word);
        }
    }
}
