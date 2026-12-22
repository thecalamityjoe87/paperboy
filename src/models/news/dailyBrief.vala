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

namespace Paperboy {

    // One day's brief, as shown and saved. Sections with nothing to show are empty.
    public class DailyBrief : GLib.Object {
        public int64 built_at; // Unix time
        public string edition; // the Google News edition it was built for, e.g. "US:en"
        // Never empty.
        public Gee.ArrayList<TopStory> stories;
        public Gee.ArrayList<MarketIndexQuote> quotes = new Gee.ArrayList<MarketIndexQuote>();
        public Gee.ArrayList<GameScore> games = new Gee.ArrayList<GameScore>();
        public Gee.ArrayList<PodcastEpisode> episodes = new Gee.ArrayList<PodcastEpisode>();

        public DailyBrief(int64 built_at, string edition, Gee.ArrayList<TopStory> stories) {
            this.built_at = built_at;
            this.edition = edition;
            this.stories = stories;
        }
    }
}
