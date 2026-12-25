// Runs the latest articles from each built-in outlet, and from your own followed
// feeds, through reader view's extractor and reports how many come out readable.
// Only the plain fetch is tried: the WebKit fallback needs a display, so a
// "failed" article here may still be rescued in the app.
//
// usage: ninja -C build reader-probe && build/reader-probe [PER_FEED [PER_OWN_FEED]]
//        build/reader-probe --url ARTICLE_URL   (one article: its fetch and every block)
// Reading times go to the reading-time cache: point XDG_CACHE_HOME elsewhere to keep it out of yours.

const int THIN_WORDS = 150;
const int PARALLEL = 4;

struct ProbeFeed {
    public string outlet;
    public string url;
}

const ProbeFeed[] BUILTIN_FEEDS = {
    { "BBC News", "https://feeds.bbci.co.uk/news/rss.xml" },
    { "NPR", "https://feeds.npr.org/1001/rss.xml" },
    { "ABC News", "https://abcnews.go.com/abcnews/topstories" },
    { "The Guardian", "https://www.theguardian.com/world/rss" },
    { "PBS NewsHour", "https://www.pbs.org/newshour/feeds/rss/headlines" },
    { "Fox News", "https://moxie.foxnews.com/google-publisher/latest.xml" },
    { "NY Times", "https://rss.nytimes.com/services/xml/rss/nyt/HomePage.xml" },
    { "Wall Street Journal", "https://feeds.content.dowjones.io/public/rss/RSSWorldNews" },
    { "Bloomberg", "https://feeds.bloomberg.com/politics/news.rss" }
};

class ProbeResult : GLib.Object {
    public string group;
    public string outlet;
    public string url;
    public string status = "";
    public int words = 0;
    public int images = 0;
    public int videos = 0;
    public double seconds = 0;
}

int words_in(ExtractedArticle article) {
    int words = 0;
    foreach (var block in article.blocks) {
        if (block.kind == ArticleBlockKind.TEXT && block.text != null) words += ArticleReadingTimeCache.count_words(block.text);
    }
    return words;
}

void add_latest(Gee.ArrayList<ProbeResult> queue, string group, string outlet, string feed_url, int count) {
    var response = Paperboy.HttpClientUtils.get_default().fetch_sync(feed_url, new Paperboy.HttpClientUtils.RequestOptions());
    if (!response.is_success() || response.body == null) {
        print("  %-24s feed unavailable (HTTP %u)\n", outlet, response.status_code);
        return;
    }
    var items = Managers.BreakingNewsWatcher.parse(response.get_body_string(), outlet);
    if (items.size == 0) {
        print("  %-24s feed has no RSS items this probe can read\n", outlet);
        return;
    }
    for (int i = 0; i < items.size && i < count; i++) {
        var r = new ProbeResult();
        r.group = group;
        r.outlet = outlet;
        r.url = items[i].url;
        queue.add(r);
    }
}

// One article in detail: what the plain fetch got and every block extracted from it.
int probe_one(string url) {
    var options = new Paperboy.HttpClientUtils.RequestOptions().with_browser_headers().with_timeout(Paperboy.HttpClientUtils.TIMEOUT_SLOW);
    var response = Paperboy.HttpClientUtils.get_default().fetch_sync(url, options);
    string body = response.body != null ? (response.get_body_string() ?? "") : "";
    print("Fetch: HTTP %u, %d bytes\n", response.status_code, body.length);

    var loop = new GLib.MainLoop();
    ExtractedArticle? result = null;
    ArticleExtractorService.extract_async(url, false, (article) => { result = article; loop.quit(); });
    loop.run();
    print("Success: %s, title: %s, %d words, hero: %s\n", result.success.to_string(), result.title, words_in(result), result.hero_image_url ?? "(none)");
    foreach (var block in result.blocks) {
        string detail = block.kind == ArticleBlockKind.TEXT ? (block.text ?? "") : (block.video_url ?? block.image_url ?? "");
        if (detail.length > 100) detail = detail.substring(0, detail.index_of_nth_char(100)) + "…";
        print("  %-12s %s\n", block.kind.to_string().replace("ARTICLE_BLOCK_KIND_", ""), detail.replace("\n", " "));
    }
    return result.success ? 0 : 1;
}

int main(string[] args) {
    GLib.Intl.setlocale(GLib.LocaleCategory.ALL, "");
    Paperboy.HttpClientUtils.ensure_initialized();
    if (args.length > 2 && args[1] == "--url") return probe_one(args[2]);
    int per_feed = args.length > 1 ? int.parse(args[1]) : 6;
    int per_own_feed = args.length > 2 ? int.parse(args[2]) : 3;

    var queue = new Gee.ArrayList<ProbeResult>();
    print("Reading feeds…\n");
    foreach (unowned ProbeFeed f in BUILTIN_FEEDS) add_latest(queue, "built-in", f.outlet, f.url, per_feed);
    foreach (var source in Paperboy.RssSourceStore.get_instance().get_all_sources()) {
        if (!UrlUtils.is_http_url(source.url)) continue;
        add_latest(queue, "yours", source.name, source.url, per_own_feed);
    }
    print("Extracting %d articles, %d at a time…\n\n", queue.size, PARALLEL);

    var loop = new GLib.MainLoop();
    int next = 0, running = 0;
    GLib.SourceFunc? start_more = null;
    start_more = () => {
        while (running < PARALLEL && next < queue.size) {
            var r = queue[next++];
            running++;
            int64 started = GLib.get_monotonic_time();
            ArticleExtractorService.extract_async(r.url, false, (article) => {
                r.seconds = (GLib.get_monotonic_time() - started) / 1000000.0;
                r.words = words_in(article);
                foreach (var block in article.blocks) {
                    if (block.kind == ArticleBlockKind.IMAGE) r.images++;
                    else if (block.kind != ArticleBlockKind.TEXT) r.videos++;
                }
                r.status = !article.success ? "FAILED" : (r.words < THIN_WORDS ? "THIN" : "OK");
                print("%-6s %5d words %4.1fs  %-22s %s\n", r.status, r.words, r.seconds, r.outlet, r.url);
                running--;
                if (next >= queue.size && running == 0) loop.quit();
                else start_more();
            });
        }
        return false;
    };
    if (queue.size == 0) return 1;
    start_more();
    loop.run();

    // Per-outlet summary, built-in outlets first.
    var outlets = new Gee.ArrayList<string>();
    foreach (var r in queue) if (!outlets.contains(r.outlet)) outlets.add(r.outlet);
    print("\n%-9s %-24s %4s %4s %6s %6s %9s\n", "", "Outlet", "OK", "Thin", "Failed", "Total", "Avg words");
    int ok_all = 0, thin_all = 0, failed_all = 0;
    foreach (string group in new string[] { "built-in", "yours" }) {
        foreach (string outlet in outlets) {
            int ok = 0, thin = 0, failed = 0, words = 0, total = 0;
            foreach (var r in queue) {
                if (r.outlet != outlet || r.group != group) continue;
                total++;
                if (r.status == "OK") { ok++; words += r.words; }
                else if (r.status == "THIN") thin++;
                else failed++;
            }
            if (total == 0) continue;
            ok_all += ok; thin_all += thin; failed_all += failed;
            print("%-9s %-24s %4d %4d %6d %6d %9s\n", group, outlet, ok, thin, failed, total, ok > 0 ? (words / ok).to_string() : "-");
        }
    }
    int all = ok_all + thin_all + failed_all;
    print("\nAll: %d OK (%.0f%%), %d thin (%.0f%%), %d failed (%.0f%%) of %d\n",
        ok_all, 100.0 * ok_all / all, thin_all, 100.0 * thin_all / all, failed_all, 100.0 * failed_all / all, all);
    return 0;
}
