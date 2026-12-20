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
using Soup;
using Tools;

public class GuardianFetcher : BaseFetcher {
    public GuardianFetcher(FetchSink sink) {
        base(sink);
    }

    public override void fetch(string category, string search_query, Soup.Session session) {
        var client = Paperboy.HttpClientUtils.get_default();
        // Proxied through paperboyBackend so the Guardian API key stays server-side.
        string base_url = "https://paperboybackend.onrender.com/guardian/search?";
        string url;
        switch (category) {
            case "us":
                url = base_url + "section=us-news";
                break;
            case "technology":
                url = base_url + "section=technology";
                break;
            case "business":
                url = base_url + "section=business";
                break;
            case "science":
                url = base_url + "section=science";
                break;
            case "sports":
                url = base_url + "section=sport";
                break;
            case "health":
                url = base_url + "tag=society/health";
                break;
            case "politics":
                url = base_url + "section=politics";
                break;
            case "entertainment":
                url = base_url + "section=culture";
                break;
            case "lifestyle":
                url = base_url + "section=lifeandstyle";
                break;
            case "general":
                url = base_url + "section=world";
                break;
            default:
            // No feed for this category - fetching a fallback feed here would
            // show its articles mislabeled under this category
                return;
        }

        client.fetch_json_with(url, cancellable, (response, parser, root) => {
            if (!response.is_success() || root == null) {
                warning("Guardian API HTTP error: %u", response.status_code);
                return;
            }

            var data = root.get_object();
            if (!data.has_member("response")) {
                return;
            }
            var response_obj = data.get_object_member("response");
            if (!response_obj.has_member("results")) {
                return;
            }
            var results = response_obj.get_array_member("results");

            string category_name = FetcherUtils.category_display_name(category);
            Idle.add(() => {
                set_label(@"$(category_name) — The Guardian");
                uint len = results.get_length();
                for (uint i = 0; i < len; i++) {
                    var article = results.get_element(i).get_object();
                    var title = article.has_member("webTitle") ? article.get_string_member("webTitle") : "No title";
                    var article_url = article.has_member("webUrl") ? article.get_string_member("webUrl") : "";
                    string? published = article.has_member("webPublicationDate") ? article.get_string_member("webPublicationDate") : null;
                    string? thumbnail = null;
                    if (article.has_member("fields")) {
                        var fields = article.get_object_member("fields");
                        if (fields.has_member("thumbnail")) {
                            thumbnail = fields.get_string_member("thumbnail");
                        }
                    }
                    add_item(title, article_url, thumbnail, category, "The Guardian", published);
                }
                fetch_guardian_article_images(results, session, category);
                return false;
            });
        });
    }

    // The same section's public feed, for background checks: they don't need the
    // API's thumbnails, so they stay off the backend. Null if there's no such section.
    public static string? public_feed_url(string category) {
        string section;
        switch (category) {
            case "general": section = "world"; break;
            case "us": section = "us-news"; break;
            case "health": section = "society/health"; break;
            case "sports": section = "sport"; break;
            case "entertainment": section = "culture"; break;
            case "lifestyle": section = "lifeandstyle"; break;
            case "technology":
            case "business":
            case "science":
            case "politics": section = category; break;
            default: return null;
        }
        return "https://www.theguardian.com/%s/rss".printf(section);
    }

    public override string get_source_name() {
        return "The Guardian";
    }

    private void fetch_guardian_article_images(
        Json.Array results,
        Soup.Session session,
        string current_category
    ) {
        int count = 0;
        uint len = results.get_length();
        for (uint i = 0; i < len && count < 6; i++) {
            var article = results.get_element(i).get_object();
            if (article.has_member("webUrl")) {
                string url = article.get_string_member("webUrl");
                Tools.ImageProcessor.fetch_open_graph_image(url, session, sink, current_category, "The Guardian");
                count++;
            }
        }
    }
}
