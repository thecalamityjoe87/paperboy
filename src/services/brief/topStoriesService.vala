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
     * TopStoriesService - the day's biggest stories, for the Daily Brief.
     *
     * Google News' top stories feed lists each story with the outlets covering it,
     * in every edition, so stories come already grouped and ranked. The feed has no
     * summaries or pictures; those come from the articles' own pages.
     */
    public class TopStoriesService : GLib.Object {
        public const int MAX_STORIES = 5;
        public const int MIN_OUTLETS = 3;
        public const int64 MAX_AGE_SECONDS = 24 * 60 * 60;
        // In the headlines of roundups and live blogs, which cover more than the one story.
        // English only; elsewhere they can still lead.
        private const string[] ROUNDUP_WORDS = { "rundown", "roundup", "newsletter", "podcast", "live updates", "as it happened" };

        // Blocking - call off the main thread. Null if the feed can't be loaded or read.
        public static Gee.ArrayList<TopStory>? fetch_sync(string feed_url) {
            var response = HttpClientUtils.get_default().fetch_sync(feed_url);
            if (!response.is_success()) {
                debug("TopStoriesService: HTTP %u", response.status_code);
                return null;
            }
            var stories = parse(response.get_body_string() ?? "");
            return stories.size > 0 ? stories : null;
        }

        // Every story in the feed, in its order.
        public static Gee.ArrayList<TopStory> parse(string body) {
            var stories = new Gee.ArrayList<TopStory>();
            Xml.Doc* doc = Xml.Parser.read_memory(body, body.length, null, null,
                Xml.ParserOption.NOERROR | Xml.ParserOption.NOWARNING | Xml.ParserOption.NONET | Xml.ParserOption.RECOVER);
            if (doc == null) return stories;

            Xml.Node* root = doc->get_root_element();
            for (Xml.Node* channel = root != null ? root->children : null; channel != null; channel = channel->next) {
                if (channel->name != "channel") continue;
                for (Xml.Node* item = channel->children; item != null; item = item->next) {
                    if (item->name != "item") continue;
                    var story = parse_item(item);
                    if (story != null) stories.add(story);
                }
            }
            delete doc;
            return stories;
        }

        private static TopStory? parse_item(Xml.Node* item) {
            string title = "", url = "", source = "", published = "", coverage = "";
            for (Xml.Node* child = item->children; child != null; child = child->next) {
                if (child->ns != null) continue;
                switch (child->name) {
                    case "title": title = child->get_content().strip(); break;
                    case "link": url = child->get_content().strip(); break;
                    case "source": source = child->get_content().strip(); break;
                    case "pubDate": published = child->get_content().strip(); break;
                    case "description": coverage = child->get_content(); break;
                }
            }
            if (title.length == 0 || source.length == 0 || !UrlUtils.is_http_url(url)) return null;

            string suffix = " - " + source;
            if (title.has_suffix(suffix)) title = title.substring(0, title.length - suffix.length).strip();
            var found = new Gee.ArrayList<StoryArticle>();
            var first = new StoryArticle(title, url, source);
            first.published = published;
            found.add(first);
            read_coverage(coverage, found);

            // The list repeats the first article, and an outlet can have several.
            var articles = new Gee.ArrayList<StoryArticle>();
            var outlets = new Gee.HashSet<string>();
            foreach (var article in found) {
                article.outlet = clean_outlet(article.outlet);
                if (article.outlet.length > 0 && outlets.add(article.outlet.casefold())) articles.add(article);
            }
            return articles.size > 0 ? new TopStory(articles) : null;
        }

        // The description is HTML: a link, then its outlet in a <font>, for each article.
        private static void read_coverage(string html, Gee.ArrayList<StoryArticle> found) {
            if (html.strip().length == 0) return;
            int opts = Html.ParserOption.RECOVER | Html.ParserOption.NOERROR | Html.ParserOption.NOWARNING | Html.ParserOption.NONET;
            Html.Doc* doc = Html.Doc.read_memory(html.to_utf8(), (int) html.length, "", "UTF-8", opts);
            if (doc == null) return;
            StoryArticle? pending = null;
            read_coverage_node(doc->get_root_element(), found, ref pending);
            delete doc;
        }

        private static void read_coverage_node(Xml.Node* node, Gee.ArrayList<StoryArticle> found, ref StoryArticle? pending) {
            for (Xml.Node* child = node != null ? node->children : null; child != null; child = child->next) {
                if (child->name == "a") {
                    string title = child->get_content().strip();
                    string url = child->get_prop("href") ?? "";
                    pending = title.length > 0 && UrlUtils.is_http_url(url) ? new StoryArticle(title, url, "") : null;
                } else if (child->name == "font") {
                    if (pending == null) continue;
                    pending.outlet = child->get_content().strip();
                    found.add(pending);
                    pending = null;
                } else {
                    read_coverage_node(child, found, ref pending);
                }
            }
        }

        // Some outlets go by their whole page title, e.g. "ABC News - Breaking News, Latest News and Videos".
        private static string clean_outlet(string name) {
            string cleaned = name;
            foreach (string separator in new string[] { " - ", " | " }) {
                int end = cleaned.index_of(separator);
                if (end > 0) cleaned = cleaned.substring(0, end);
            }
            return cleaned.strip();
        }

        // The first `max` recent stories that enough outlets have, skipping repeats.
        public static Gee.ArrayList<TopStory> pick(Gee.List<TopStory> stories, int64 now, int max = MAX_STORIES) {
            var picks = new Gee.ArrayList<TopStory>();
            foreach (var story in stories) {
                if (picks.size >= max) break;
                if (story.articles.size < MIN_OUTLETS || !is_recent(story.articles[0].published, now)) continue;
                bool is_repeat = false;
                foreach (var picked in picks) is_repeat = is_repeat || BreakingStories.matches(picked.lead.title, story.lead.title);
                if (!is_repeat) picks.add(story);
            }
            return picks;
        }

        private static bool is_recent(string? published, int64 now) {
            var date = DateUtils.parse_published_datetime(published);
            return date != null && now - date.to_unix() <= MAX_AGE_SECONDS;
        }

        // Finds the story's summary and picture, and leads with the first article that
        // can_lead(). Blocking - call off the main thread.
        public static void add_details(TopStory story, int64 now) {
            var candidates = lead_candidates(story);
            story.lead = candidates[0];
            foreach (var article in candidates) {
                load_page(article);
                if (!can_lead(article, now)) continue;
                story.lead = article;
                return;
            }
        }

        // Some outlets block the request for a summary, and older articles can be listed with a new story.
        public static bool can_lead(StoryArticle article, int64 now) {
            return article.summary != null && (article.published == null || is_recent(article.published, now));
        }

        // The story's articles in the order to try them, with roundups last.
        public static Gee.ArrayList<StoryArticle> lead_candidates(TopStory story) {
            var candidates = new Gee.ArrayList<StoryArticle>();
            var roundups = new Gee.ArrayList<StoryArticle>();
            foreach (var article in story.articles) (is_roundup(article.title) ? roundups : candidates).add(article);
            candidates.add_all(roundups);
            return candidates;
        }

        private static bool is_roundup(string title) {
            string lower = title.down();
            foreach (string word in ROUNDUP_WORDS) if (lower.contains(word)) return true;
            return false;
        }

        private static void load_page(StoryArticle article) {
            if (GoogleNewsUrlResolver.is_google_news_url(article.url)) {
                string? resolved = GoogleNewsUrlResolver.resolve_sync(article.url);
                // Google's own page would give its slogan and logo instead.
                if (resolved == null) return;
                article.url = resolved;
            }
            if (UrlUtils.blocks_background_fetches(article.url)) return;
            var options = new HttpClientUtils.RequestOptions().with_browser_headers();
            var response = HttpClientUtils.get_default().fetch_sync(article.url, options);
            if (response.is_success()) read_page(article, response.get_body_string() ?? "");
        }

        public static void read_page(StoryArticle article, string html) {
            string summary = stripHtmlUtils.page_description(html);
            if (summary.length > 0 && summary != article.title) article.summary = summary;
            string image_url = stripHtmlUtils.page_image(html);
            if (UrlUtils.is_http_url(image_url) && !is_stand_in_image(image_url)) article.image_url = image_url;
            if (article.published == null) {
                string published = ArticleSnippetService.extract_published_from_html(html);
                if (DateUtils.parse_published_datetime(published) != null) article.published = published;
            }
        }

        // The site's own image for articles without a picture, e.g. ".../ogp_default.png".
        private static bool is_stand_in_image(string url) {
            string path = url.split("?")[0];
            return path.substring(path.last_index_of("/") + 1).down().contains("default");
        }
    }
}
