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

    // One outlet's article about a TopStory.
    public class StoryArticle : GLib.Object {
        public string title;
        public string url;
        public string outlet;
        // The feed only dates a story's first article. The rest come from the
        // article's own page; null until TopStoriesService.add_details() finds them.
        public string? published = null;
        public string? summary = null;
        public string? image_url = null;

        public StoryArticle(string title, string url, string outlet) {
            this.title = title;
            this.url = url;
            this.outlet = outlet;
        }
    }

    // A news story and the outlets covering it.
    public class TopStory : GLib.Object {
        // One per outlet, best first. Never empty.
        public Gee.ArrayList<StoryArticle> articles;
        // The one to show and open; the others are its "Also covered by".
        public StoryArticle lead;

        public TopStory(Gee.ArrayList<StoryArticle> articles) {
            this.articles = articles;
            this.lead = articles[0];
        }
    }
}
