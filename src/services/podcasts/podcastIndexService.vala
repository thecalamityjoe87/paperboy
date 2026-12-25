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

/**
 * Calls paperboyBackend's podcast endpoints (the same backend
 * PaperboyFetcher already calls for Top Ten/Front Page - see
 * src/services/fetchers/paperboyFetcher.vala's BASE_URL), never
 * api.podcastindex.org directly: PodcastIndex's API key/secret and its
 * request-auth hashing live entirely server-side, so this client never
 * sees or sends either.
 *
 * Backend contract (confirmed):
 *   GET /podcasts/search?q=<term>                 - not cached, hits PodcastIndex every call
 *   GET /podcasts/trending?cat=<category>&max=<n>  - cat optional (omit for all categories),
 *                                                     max optional (default 40, max 1000),
 *                                                     cached 15 min per (category, max)
 *   GET /podcasts/categories                       - valid category names for the picker/discovery
 *                                                     rows; cached 24h. Use this instead of a
 *                                                     hardcoded category list.
 *   GET /podcasts/{feed_id}/episodes?max=<n>       - a show's episodes, most recent first; feed_id
 *                                                     is the "id" from a search/trending result,
 *                                                     max optional (default 20, max 1000), cached
 *                                                     30 min per (feed_id, max). Each item's
 *                                                     enclosureUrl is a direct, playable audio URL -
 *                                                     hand it straight to PodcastPlaybackManager.
 *                                                     Playback streams from the podcast's own host,
 *                                                     not through paperboyBackend.
 *   GET /podcasts/byitunesid?id=<itunes_id>        - resolves an Apple Podcasts numeric id (e.g.
 *                                                     scraped from a site's own "Subscribe on Apple
 *                                                     Podcasts" link - see FeedUpdateManager's
 *                                                     podcast-feed discovery) to the podcast's real
 *                                                     feed url, via PodcastIndex's own already-built
 *                                                     database (not a live Apple API call). Response
 *                                                     is a single "feed" object, not an array; cached
 *                                                     24h per id on the backend.
 * All five return the PodcastIndex response body verbatim (minus auth
 * fields) with normal status codes: 200 success, 503 podcast feature not
 * configured on the backend, 502 PodcastIndex unreachable, other 4xx/5xx
 * passed through from PodcastIndex.
 */
namespace Paperboy {

    public class PodcastIndexService : GLib.Object {
        private const string BASE_URL = "https://paperboybackend.onrender.com";
        // All of them, as far as PodcastIndex goes (1000 is its own maximum): an episode
        // stays new until it's played, so a shorter list would lose track of some.
        // The backend may return fewer.
        public const int ALL_EPISODES = 1000;
        private const string PATH_SEARCH = "/podcasts/search";
        private const string PATH_TRENDING = "/podcasts/trending";
        private const string PATH_CATEGORIES = "/podcasts/categories";
        private const string PATH_BY_ITUNES_ID = "/podcasts/byitunesid";
        private const int DEFAULT_EPISODES_MAX = 20;

        // How long an answer is used again before asking for a new one. The backend
        // keeps episodes this long itself.
        private const int64 EPISODES_MAX_AGE = 30 * 60;
        private const int64 TRENDING_MAX_AGE = 6 * 60 * 60;
        private const int64 CATEGORIES_MAX_AGE = 24 * 60 * 60;

        private static PodcastIndexService? instance = null;
        private PodcastRequestQueue requests = new PodcastRequestQueue();

        public static PodcastIndexService get_instance() {
            if (instance == null) {
                instance = new PodcastIndexService();
            }
            return instance;
        }

        // `fresh` is false when the request failed. The list is then the last one
        // saved, or empty if there's none.
        public delegate void ShowListCallback(Gee.ArrayList<Paperboy.PodcastShow> shows, bool fresh);
        public delegate void CategoryListCallback(Gee.ArrayList<string> categories, bool fresh);
        public delegate void EpisodeListCallback(Gee.ArrayList<Paperboy.PodcastEpisode> episodes, bool fresh);
        public delegate void ShowCallback(Paperboy.PodcastShow? show);

        // What to tell the user when a request failed and nothing was saved.
        public string failure_message() {
            return requests.is_busy()
                ? _("The podcast server is getting too many requests right now. Try again in a few minutes.")
                : _("Couldn't load podcasts. Check your connection and try again.");
        }

        public void search_podcasts(string term, owned ShowListCallback callback) {
            string url = "%s%s?q=%s".printf(BASE_URL, PATH_SEARCH, GLib.Uri.escape_string(term));
            fetch_show_list(url, 0, (owned) callback);
        }

        // Searches PodcastIndex by a followed site's own name (e.g.
        // "Wccftech") and returns the first result whose own "link" field
        // (the podcast's associated website, as PodcastIndex's crawler
        // already recorded it) matches site_domain - far more reliable than
        // scraping the site's homepage for a hint, since it works even when
        // the site never links its podcast from its homepage at all (see
        // FeedUpdateManager.maybe_check_for_podcast_feed()'s doc comment).
        // exclude_url filters out a result that's actually just the site's
        // own article feed re-indexed under a "podcast" medium by mistake -
        // never treat the followed feed itself as its own "discovery".
        public void find_podcast_by_site(string site_name, string site_domain, string exclude_url, owned ShowCallback callback) {
            find_podcasts_by_site(site_name, site_domain, exclude_url, (shows) => {
                callback(shows.size > 0 ? shows[0] : null);
            });
        }

        // Same matching rule as find_podcast_by_site() (a search result's
        // own "link" field, as PodcastIndex's crawler recorded it, must
        // match site_domain) but collects every match instead of stopping
        // at the first - a site can genuinely run several podcasts (e.g.
        // USA Today has ~7 in PodcastIndex), and the "Add podcast" picker
        // (see HeaderManager) needs the full list to let the user choose.
        public void find_podcasts_by_site(string site_name, string site_domain, string exclude_url, owned ShowListCallback callback) {
            string url = "%s%s?q=%s".printf(BASE_URL, PATH_SEARCH, GLib.Uri.escape_string(site_name));
            requests.ask(url, 0, false, (root, fresh) => {
                var matches = new Gee.ArrayList<Paperboy.PodcastShow>();
                if (root != null) {
                    try {
                        Json.Array? items = extract_array(root, "feeds", "podcasts");
                        if (items != null) {
                            uint len = items.get_length();
                            for (uint i = 0; i < len; i++) {
                                var obj = items.get_element(i).get_object();
                                if (obj == null) continue;

                                string? feed_url = json_get_string(obj, "url");
                                if (feed_url != null && feed_url == exclude_url) continue;

                                string? link = json_get_string(obj, "link");
                                if (link == null || link.length == 0) continue;
                                if (UrlUtils.extract_host_from_url(link) != site_domain) continue;

                                matches.add(parse_show(obj));
                            }
                        }
                    } catch (GLib.Error e) {
                        GLib.warning("PodcastIndexService: failed to parse site search results: %s", e.message);
                    }
                }

                callback(matches, fresh);
            });
        }

        // category: pass null (or empty) for all categories - matches the
        // backend's "cat is optional" contract.
        public void trending_podcasts(int max, string? category, owned ShowListCallback callback) {
            string url = "%s%s?max=%d".printf(BASE_URL, PATH_TRENDING, max);
            if (category != null && category.length > 0) {
                url += "&cat=%s".printf(GLib.Uri.escape_string(category));
            }
            fetch_show_list(url, TRENDING_MAX_AGE, (owned) callback);
        }

        // Resolves an Apple Podcasts numeric id to the podcast's real feed
        // url - see FeedUpdateManager.maybe_check_for_podcast_feed(), which
        // scrapes that id off a followed site's own "Subscribe on Apple
        // Podcasts" link when the site doesn't advertise a podcast feed via
        // a plain <link rel="alternate"> tag.
        public void podcast_by_itunes_id(int64 itunes_id, owned ShowCallback callback) {
            string url = "%s%s?id=%lld".printf(BASE_URL, PATH_BY_ITUNES_ID, itunes_id);
            requests.ask(url, 0, false, (root, fresh) => {
                if (root == null) {
                    callback(null);
                    return;
                }

                Paperboy.PodcastShow? show = null;
                try {
                    if (root.get_node_type() == Json.NodeType.OBJECT) {
                        var obj = root.get_object();
                        if (obj.has_member("feed")) {
                            var feed_node = obj.get_member("feed");
                            if (feed_node != null && feed_node.get_node_type() == Json.NodeType.OBJECT) {
                                var feed_obj = feed_node.get_object();
                                // A "not found" result comes back as an empty
                                // feed object ({} - no id/url) rather than an
                                // HTTP error - a real match always has a url.
                                if (feed_obj.has_member("url") && json_get_string(feed_obj, "url") != null) {
                                    show = parse_show(feed_obj);
                                }
                            }
                        }
                    }
                } catch (GLib.Error e) {
                    GLib.warning("PodcastIndexService: failed to parse byitunesid response: %s", e.message);
                }

                callback(show);
            });
        }

        public void get_categories(owned CategoryListCallback callback) {
            string url = BASE_URL + PATH_CATEGORIES;
            requests.ask(url, CATEGORIES_MAX_AGE, false, (root, fresh) => {
                var categories = new Gee.ArrayList<string>();
                if (root == null) {
                    callback(categories, false);
                    return;
                }

                try {
                    Json.Array? items = extract_array(root, "categories", "feeds");
                    if (items != null) {
                        uint len = items.get_length();
                        for (uint i = 0; i < len; i++) {
                            var element = items.get_element(i);
                            // Category list entries may be plain strings or
                            // {id, name} objects depending on how the
                            // backend passes PodcastIndex's response through.
                            if (element.get_node_type() == Json.NodeType.VALUE) {
                                string? name = element.get_string();
                                if (name != null) categories.add(name);
                            } else if (element.get_node_type() == Json.NodeType.OBJECT) {
                                var obj = element.get_object();
                                string? name = json_get_string(obj, "name");
                                if (name != null) categories.add(name);
                            }
                        }
                    }
                } catch (GLib.Error e) {
                    GLib.warning("PodcastIndexService: failed to parse categories: %s", e.message);
                }

                callback(categories, fresh);
            });
        }

        private static string episodes_url(int64 feed_id, int max) {
            return "%s/podcasts/%lld/episodes?max=%d".printf(BASE_URL, feed_id, max > 0 ? max : DEFAULT_EPISODES_MAX);
        }

        // Whether episodes_for_feed() would answer without asking the backend.
        public bool has_recent_episodes(int64 feed_id) {
            return requests.has_fresh(episodes_url(feed_id, ALL_EPISODES), EPISODES_MAX_AGE);
        }

        public void episodes_for_feed(int64 feed_id, int max, owned EpisodeListCallback callback) {
            load_episodes(feed_id, max, false, (owned) callback);
        }

        // The last list that was saved, however old, without asking the backend.
        public void saved_episodes_for_feed(int64 feed_id, owned EpisodeListCallback callback) {
            load_episodes(feed_id, ALL_EPISODES, true, (owned) callback);
        }

        private void load_episodes(int64 feed_id, int max, bool saved_only, owned EpisodeListCallback callback) {
            string url = episodes_url(feed_id, max);
            requests.ask(url, EPISODES_MAX_AGE, saved_only, (root, fresh) => {
                var episodes = new Gee.ArrayList<Paperboy.PodcastEpisode>();
                if (root == null) {
                    callback(episodes, false);
                    return;
                }

                try {
                    Json.Array? items = extract_array(root, "items", "episodes");
                    if (items != null) {
                        uint len = items.get_length();
                        for (uint i = 0; i < len; i++) {
                            var obj = items.get_element(i).get_object();
                            if (obj != null) episodes.add(parse_episode(obj, feed_id));
                        }
                    }
                } catch (GLib.Error e) {
                    GLib.warning("PodcastIndexService: failed to parse episode list: %s", e.message);
                }

                callback(episodes, fresh);
            });
        }

        private void fetch_show_list(string url, int64 max_age, owned ShowListCallback callback) {
            requests.ask(url, max_age, false, (root, fresh) => {
                var shows = new Gee.ArrayList<Paperboy.PodcastShow>();
                if (root == null) {
                    callback(shows, false);
                    return;
                }

                try {
                    Json.Array? items = extract_array(root, "feeds", "podcasts");
                    if (items != null) {
                        uint len = items.get_length();
                        for (uint i = 0; i < len; i++) {
                            var obj = items.get_element(i).get_object();
                            if (obj != null) shows.add(parse_show(obj));
                        }
                    }
                } catch (GLib.Error e) {
                    GLib.warning("PodcastIndexService: failed to parse show list: %s", e.message);
                }

                callback(shows, fresh);
            });
        }

        // Accepts either a bare top-level JSON array or an object with one
        // of the given member names holding the array - mirrors
        // PaperboyFetcher's own tolerant root-shape handling.
        private Json.Array? extract_array(Json.Node root, string primary_member, string fallback_member) {
            if (root.get_node_type() == Json.NodeType.ARRAY) {
                return root.get_array();
            }
            if (root.get_node_type() != Json.NodeType.OBJECT) return null;

            var obj = root.get_object();
            if (obj.has_member(primary_member)) return obj.get_array_member(primary_member);
            if (obj.has_member(fallback_member)) return obj.get_array_member(fallback_member);
            return null;
        }

        private string? json_get_string(Json.Object obj, string member) {
            if (!obj.has_member(member)) return null;
            var node = obj.get_member(member);
            if (node == null || node.get_node_type() != Json.NodeType.VALUE) return null;
            return node.get_string();
        }

        private Paperboy.PodcastShow parse_show(Json.Object obj) {
            var show = new Paperboy.PodcastShow();
            show.feed_id = obj.has_member("id") ? obj.get_int_member("id") : 0;
            show.title = json_get_string(obj, "title") ?? "";
            show.author = json_get_string(obj, "author");
            show.description = json_get_string(obj, "description");
            show.image_url = json_get_string(obj, "image") ?? json_get_string(obj, "artwork");
            show.feed_url = json_get_string(obj, "url") ?? "";
            show.category = json_get_string(obj, "category");
            // The backend passes PodcastIndex's own {"<id>": "<name>"} map
            // through as "categories" - fold it into one top-level group.
            if (show.category == null && obj.has_member("categories")) {
                var node = obj.get_member("categories");
                if (node != null && node.get_node_type() == Json.NodeType.OBJECT) {
                    show.category = PodcastCategoryUtils.from_podcastindex_json(node.get_object());
                }
            }
            show.episode_count = obj.has_member("episodeCount") ? (int) obj.get_int_member("episodeCount") : 0;
            show.language = json_get_string(obj, "language");
            return show;
        }

        private Paperboy.PodcastEpisode parse_episode(Json.Object obj, int64 feed_id) {
            var episode = new Paperboy.PodcastEpisode();
            episode.episode_id = obj.has_member("id") ? obj.get_int_member("id") : 0;
            episode.feed_id = feed_id;
            episode.title = json_get_string(obj, "title") ?? "";
            episode.description = json_get_string(obj, "description");
            episode.audio_url = json_get_string(obj, "enclosureUrl") ?? "";
            episode.duration_seconds = obj.has_member("duration") ? obj.get_int_member("duration") : 0;
            episode.published = obj.has_member("datePublished") ? obj.get_int_member("datePublished").to_string() : null;
            episode.image_url = json_get_string(obj, "image") ?? json_get_string(obj, "feedImage");
            return episode;
        }
    }
}
