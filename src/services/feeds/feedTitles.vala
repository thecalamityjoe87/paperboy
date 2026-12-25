/*
 * Copyright (C) 2026  Isaac Joseph <calamityjoe87@gmail.com>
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


/**
 * Gives feeds names that say whose they are. Many are only titled "News" or "Politics",
 * or have the site's name after a long tagline; these become "HuffPost – Politics".
 */
public class FeedTitles : GLib.Object {
    private const int MAX_SUBJECT_LENGTH = 32;
    // A page's name is near its top, and pages can be megabytes.
    private const int MAX_PAGE_LENGTH = 200000;

    // Words that say what a feed is about, but not whose it is.
    private const string[] SUBJECT_WORDS = {
        "news", "latest", "top", "stories", "story", "headlines", "breaking", "home", "page", "homepage", "front", "main", "all",
        "articles", "archives", "feed", "feeds", "rss", "blog", "today", "world", "us", "uk", "usa", "national", "international",
        "local", "politics", "political", "policy", "opinion", "commentary", "analysis", "business", "economy", "economics",
        "finance", "financial", "industry", "markets", "money", "companies", "tech", "technology", "gadgets", "science", "sci",
        "health", "healthcare", "wellness", "wellbeing", "diseases", "treatment", "environment", "climate", "sports", "sport",
        "football", "soccer", "basketball", "baseball", "hockey", "tennis", "nfl", "nba", "nhl", "mlb", "scores", "standings",
        "rumors", "stats", "schedule", "schedules", "fantasy", "games", "highlights", "photos", "video", "videos", "events",
        "reviews", "entertainment", "celebrity", "arts", "art", "culture", "movies", "music", "tv", "lifestyle", "life", "style",
        "fashion", "food", "travel", "and", "the", "of", "in", "for", "from",
        "nachrichten", "aktuell", "politik", "wirtschaft", "wissenschaft", "kultur", "gesundheit", "unternehmen", "und",
        "noticias", "actualidad", "política", "economía", "ciencia", "deportes", "salud", "cultura", "y",
        "actualités", "actualité", "politique", "économie", "sciences", "santé", "et",
        "notizie", "politica", "economia", "scienza", "salute", "e", "notícias", "esportes", "ciência", "saúde",
        "nieuws", "politiek", "economie", "wetenschap", "gezondheid", "en", "wiadomości", "polityka", "gospodarka", "nauka", "i",
        "новости", "политика", "экономика", "наука", "спорт", "ニュース", "뉴스", "新闻"
    };
    // Subjects that add nothing to the site's name.
    private const string[] EMPTY_SUBJECTS = {
        "news", "latest news", "latest", "top stories", "all news", "home", "home page", "homepage", "front page", "rss", "feed", "news archives"
    };

    public delegate void NameCallback(string? name);
    private class Waiting : GLib.Object {
        public NameCallback callback;
        public Waiting(owned NameCallback callback) { this.callback = (owned) callback; }
    }

    // By host. Main thread only. A site without a name to find has "".
    private static Gee.HashMap<string, string>? known_names = null;
    private static Gee.HashMap<string, Gee.ArrayList<Waiting>>? waiting = null;

    // `site_name` is the site's own, if known. `needs_name` is set when the title only makes
    // sense with one; the result then has a name guessed from the host.
    public static string readable(string title, string host, string about, string? site_name, out bool needs_name) {
        needs_name = false;
        string[] parts = split_title(title);
        int site_part = -1;
        for (int i = 0; i < parts.length && site_part < 0; i++) {
            if (names_site(parts[i], host) && !is_subject(parts[i])) site_part = i;
        }

        if (site_part >= 0) {
            if (parts.length == 1) return title;
            string site = parts[site_part];
            if (site.char_count() > MAX_SUBJECT_LENGTH) site = find_name(site, host) ?? site;
            return join(tidy_site(site), parts[site_part == 0 ? 1 : 0]);
        }

        if (parts.length == 0 || !is_subject(parts[0])) return title;
        if (same_letters(title, host_word(host))) return title;
        // Something else in the title names the source, e.g. "Health News | Mail Online".
        for (int i = 1; i < parts.length; i++) {
            if (!is_subject(parts[i]) && parts[i].char_count() <= MAX_SUBJECT_LENGTH) return join(parts[i], parts[0]);
        }
        string? name = site_name ?? find_name(about, host);
        needs_name = name == null;
        return join(name ?? UrlUtils.prettify_host(host_word(host)), parts[0]);
    }

    // The name a site gives itself on its front page. `callback` runs on the main loop.
    public static void find_site_name(string site_url, owned NameCallback callback) {
        string host = UrlUtils.extract_host_from_url(site_url);
        if (known_names == null) {
            known_names = new Gee.HashMap<string, string>();
            waiting = new Gee.HashMap<string, Gee.ArrayList<Waiting>>();
        }
        string? known = known_names.get(host);
        if (known != null) {
            callback(known.length > 0 ? known : null);
            return;
        }
        var others = waiting.get(host);
        if (others != null) {
            others.add(new Waiting((owned) callback));
            return;
        }
        others = new Gee.ArrayList<Waiting>();
        others.add(new Waiting((owned) callback));
        waiting.set(host, others);

        var options = new Paperboy.HttpClientUtils.RequestOptions().with_browser_headers();
        Paperboy.HttpClientUtils.get_default().fetch_async(UrlUtils.extract_root_url(site_url) ?? site_url, options, (response) => {
            string? name = null;
            if (response.is_success() && response.body != null) name = name_from_page(response.get_body_string(), host);
            if (name != null) {
                finish(host, name);
                return;
            }
            // The site won't say, but what's written about its feeds might.
            string url = FeedDiscoveryService.search_url(host_word(host), "en", 10);
            Paperboy.HttpClientUtils.get_default().fetch_async(url, null, (found) => {
                finish(host, found.is_success() && found.body != null ? find_name(found.get_body_string(), host) : null);
            });
        });
    }

    private static void finish(string host, string? name) {
        known_names.set(host, name ?? "");
        Gee.ArrayList<Waiting> waited;
        waiting.unset(host, out waited);
        foreach (var one in waited) one.callback(name);
    }

    public static string? name_from_page(string html, string host) {
        string page = html.length > MAX_PAGE_LENGTH ? html.substring(0, MAX_PAGE_LENGTH).make_valid() : html;
        try {
            MatchInfo tag;
            if (new Regex("<meta[^>]+og:site_name[^>]*>", RegexCompileFlags.CASELESS).match(page, 0, out tag)) {
                string name = stripHtmlUtils.strip_html(stripHtmlUtils.extract_attr(tag.fetch(0), "content")).strip();
                // Some sites put a slogan here.
                if (name.length > 0 && name.char_count() <= MAX_SUBJECT_LENGTH && names_site(name, host)) return tidy_site(name);
            }
        } catch (RegexError e) {
            warning("FeedTitles: %s", e.message);
        }
        return find_name(page, host);
    }

    private static string join(string site, string subject) {
        string about = subject;
        if (about.char_count() > MAX_SUBJECT_LENGTH || about.split(",").length > 2) about = about.split(",")[0];
        about = about.replace("\"", "").strip();
        if (about.length == 0 || about.char_count() > MAX_SUBJECT_LENGTH || about.down() in EMPTY_SUBJECTS) return site;
        return "%s – %s".printf(site, about);
    }

    private static string[] split_title(string title) {
        string[] parts = {};
        foreach (string part in Regex.split_simple("\\s*[|–—»]\\s*|\\s+-\\s+", title)) {
            if (part.strip().length > 0) parts += part.strip();
        }
        // "Politics-News-Economic Times"
        if (parts.length == 1) {
            string[] dashed = Regex.split_simple("(?<=\\w)-(?=\\w)", title);
            if (dashed.length > 2) return dashed;
        }
        return parts;
    }

    private static bool is_subject(string text) {
        foreach (string word in Regex.split_simple("[^\\p{L}\\p{N}]+", text.down())) {
            if (word.length > 0 && !(word in SUBJECT_WORDS) && !Regex.match_simple("^[0-9]+$", word)) return false;
        }
        return true;
    }

    // "WSJ.com" as "WSJ", and "Euronews RSS" as "Euronews".
    private static string tidy_site(string site) {
        string name = site.has_suffix(" RSS") ? site.substring(0, site.length - 4) : site;
        bool capitals = name != name.down();
        return capitals && name.down().has_suffix(".com") ? name.substring(0, name.length - 4) : name;
    }

    // "theguardian" for www.theguardian.com, "economictimes" for economictimes.indiatimes.com.
    private static string[] host_words(string host) {
        string[] words = {};
        string first = (host.has_prefix("www.") ? host.substring(4) : host).split(".")[0].down();
        if (first.length > 0 && !is_subject(first) && !(first in new string[] { "m", "edition", "rss", "feeds" })) words += first;
        try {
            string site = Soup.tld_get_base_domain(host).split(".")[0].down();
            if (!(site in words)) words += site;
        } catch (GLib.Error e) {
            // Not a public address; its first part has to do.
        }
        return words;
    }

    private static string host_word(string host) {
        string[] words = host_words(host);
        return words.length > 0 ? words[words.length - 1] : host;
    }

    private static string letters(string text) {
        try {
            return new Regex("[^\\p{L}\\p{N}]+").replace(text.down(), -1, 0, "");
        } catch (RegexError e) {
            return text.down();
        }
    }

    private static bool same_letters(string a, string b) {
        string first = letters(a);
        return first == letters(b) || first == "the" + letters(b);
    }

    // Whether `text` has the host's name in it, or the words behind its abbreviation:
    // "Los Angeles Times" for latimes.com.
    private static bool names_site(string text, string host) {
        string plain = letters(text);
        string initials = "";
        foreach (string word in Regex.split_simple("[^\\p{L}\\p{N}]+", text.down())) {
            if (word.length > 0) initials += word.get_char(0).to_string();
        }
        foreach (string word in host_words(host)) {
            if (word.length < 2) continue;
            if (plain.contains(word) || (plain.length > 3 && word.has_prefix(plain))) return true;
            if (initials.length > 1 && word.has_prefix(initials)) return true;
        }
        return false;
    }

    // How `text` writes the host's name, e.g. "Washington Post" for washingtonpost.com.
    // The spelling used most wins.
    private static string? find_name(string text, string host) {
        foreach (string word in host_words(host)) {
            var pattern = new StringBuilder("(?<![\\p{L}\\p{N}./@-])(?:The )?(?i:");
            unichar c;
            for (int i = 0; word.get_next_char(ref i, out c);) {
                if (pattern.str.has_suffix(")") || !pattern.str.has_suffix(":")) pattern.append("[ '’&-]?");
                pattern.append(Regex.escape_string(c.to_string()));
            }
            pattern.append(")(?![\\p{L}\\p{N}/@_-]|\\.[a-z])");

            var counts = new Gee.HashMap<string, int>();
            string? best = null;
            try {
                MatchInfo match;
                new Regex(pattern.str).match(text, 0, out match);
                while (match.matches()) {
                    string found = match.fetch(0);
                    if (found != found.down()) {
                        int count = (counts.has_key(found) ? counts.get(found) : 0) + 1;
                        counts.set(found, count);
                        if (best == null || count > counts.get(best)) best = found;
                    }
                    match.next();
                }
            } catch (RegexError e) {
                warning("FeedTitles: %s", e.message);
            }
            if (best != null) return best;
        }
        return null;
    }
}
