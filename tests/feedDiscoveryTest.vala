/* Tests for FeedDiscoveryService: reading search results and matching feed addresses. */

Json.Node json(string text) {
    try {
        return Json.from_string(text);
    } catch (GLib.Error e) {
        error("%s", e.message);
    }
}

void test_parse_results() {
    var feeds = FeedDiscoveryService.parse_results(json("""{"results": [
        {"feedId": "feed/http://www.example.com/rss/", "title": " Example ", "website": "https://www.example.com/news",
         "description": "All <b>the</b> news", "subscribers": 1234, "velocity": 6.6, "lastUpdated": 1000000,
         "visualUrl": "https://img.example/i.png"},
        {"feedId": "feed/https://example.com/rss", "title": "Same feed again"},
        {"feedId": "feed/https://bare.example/atom.xml", "title": null, "velocity": null},
        {"feedId": "feed/file:///etc/passwd", "title": "Not on the web"},
        {"feedId": "feed/https://feeds.bbci.co.uk/news/rss.xml", "title": "Built in", "website": "https://www.bbc.co.uk/news"},
        {"title": "No address"}, 5
    ]}"""));
    assert_cmpint(feeds.size, GLib.CompareOperator.EQ, 2);
    var feed = feeds[0];
    assert_cmpstr(feed.url, GLib.CompareOperator.EQ, "http://www.example.com/rss/");
    assert_cmpstr(feed.title, GLib.CompareOperator.EQ, "Example");
    assert_cmpstr(feed.website, GLib.CompareOperator.EQ, "example.com");
    assert_cmpstr(feed.description, GLib.CompareOperator.EQ, "All the news");
    assert_cmpstr(feed.site_url, GLib.CompareOperator.EQ, "https://www.example.com/news");
    assert_cmpstr(feed.logo_url, GLib.CompareOperator.EQ, "https://img.example/i.png");
    assert_cmpint(feed.followers, GLib.CompareOperator.EQ, 1234);
    assert_cmpint(feed.articles_per_week, GLib.CompareOperator.EQ, 7);
    assert_true(feed.is_inactive(1000 + 91 * 86400));
    assert_false(feed.is_inactive(1000 + 89 * 86400));
    // Falls back to the site's name, and an unknown date isn't "inactive".
    assert_cmpstr(feeds[1].title, GLib.CompareOperator.EQ, "bare.example");
    assert_false(feeds[1].is_inactive(int64.MAX));
    assert_true(feeds[1].logo_url.contains("bare.example"));
}

void test_parse_bad_answers() {
    assert_null(FeedDiscoveryService.parse_results(null));
    assert_null(FeedDiscoveryService.parse_results(json("[]")));
    assert_null(FeedDiscoveryService.parse_results(json("""{"errorMessage": "no"}""")));
    assert_cmpint(FeedDiscoveryService.parse_results(json("""{"results": []}""")).size, GLib.CompareOperator.EQ, 0);
}

string? wait_for_answer(string url, out bool busy) {
    var loop = new GLib.MainLoop();
    string? got = null;
    bool was_busy = false;
    FeedDiscoveryService.fetch_answer(url, null, (answer, too_many) => {
        got = answer;
        was_busy = too_many;
        loop.quit();
    });
    loop.run();
    busy = was_busy;
    return got;
}

// Against a server of its own, not the real search.
void test_saved_answers() {
    string saved_answer = "{\"results\": [{\"feedId\": \"feed/https://example.com/rss\"}]}";
    Paperboy.HttpClientUtils.ensure_initialized();
    int requests = 0;
    uint status = 200;
    var server = new Soup.Server("server-header", null);
    server.add_handler(null, (s, msg, path, query) => {
        requests++;
        msg.set_status(status, null);
        msg.set_response("application/json", Soup.MemoryUse.COPY, (status == 200 ? saved_answer : "{}").data);
    });
    try {
        server.listen_local(0, Soup.ServerListenOptions.IPV4_ONLY);
    } catch (GLib.Error e) {
        error("%s", e.message);
    }
    string address = server.get_uris().data.to_string();
    bool busy;

    // Asked once, then saved.
    assert_cmpstr(wait_for_answer(address + "a", out busy), GLib.CompareOperator.EQ, saved_answer);
    assert_cmpstr(wait_for_answer(address + "a", out busy), GLib.CompareOperator.EQ, saved_answer);
    assert_cmpint(requests, GLib.CompareOperator.EQ, 1);

    // After two days it's asked again, but the saved answer does if that fails.
    FeedDiscoveryService.answers().store(address + "old", saved_answer);
    try {
        GLib.File.new_for_path(FeedDiscoveryService.answers().path_for(address + "old")).set_attribute_uint64(
            GLib.FileAttribute.TIME_MODIFIED, GLib.get_real_time() / 1000000 - 2 * 86400, GLib.FileQueryInfoFlags.NONE);
    } catch (GLib.Error e) {
        error("%s", e.message);
    }
    status = 500;
    assert_cmpstr(wait_for_answer(address + "old", out busy), GLib.CompareOperator.EQ, saved_answer);
    assert_cmpint(requests, GLib.CompareOperator.EQ, 2);
    assert_null(wait_for_answer(address + "b", out busy));
    assert_false(busy);
    assert_cmpint(requests, GLib.CompareOperator.EQ, 3);

    // Told to slow down, it stops asking for a while.
    status = 429;
    assert_null(wait_for_answer(address + "c", out busy));
    assert_true(busy);
    assert_null(wait_for_answer(address + "d", out busy));
    assert_true(busy);
    assert_cmpint(requests, GLib.CompareOperator.EQ, 4);
    assert_cmpstr(wait_for_answer(address + "a", out busy), GLib.CompareOperator.EQ, saved_answer);
    assert_false(busy);

    // Meanwhile Paperboy's own list steps in, for what's in it. This has to come
    // after the refusal above, or it would ask the real search.
    check_search("phoronix", "en", FeedDiscoveryService.Origin.FALLBACK, true);
    check_search("#gaming", "en", FeedDiscoveryService.Origin.FALLBACK, true);
    check_search("#gaming", "de", FeedDiscoveryService.Origin.FALLBACK, true);
    check_search("no such feed anywhere", "en", FeedDiscoveryService.Origin.FEEDLY, false);
}

void check_search(string query, string language, FeedDiscoveryService.Origin expected, bool found) {
    var loop = new GLib.MainLoop();
    FeedDiscoveryService.search(query, language, 5, new GLib.Cancellable(), (feeds, busy, origin) => {
        assert_true(origin == expected);
        assert_true(found == (feeds != null));
        loop.quit();
    });
    loop.run();
}

FeedCatalog shipped_catalog() {
    return new FeedCatalog(GLib.Path.build_filename(GLib.Environment.get_variable("PAPERBOY_TEST_FIXTURES"), "..", "..", "data", "feeds", "catalog.json"));
}

// Every floating topic and every shelf has feeds in the list that comes with the app.
void test_catalog_topics() {
    var catalog = shipped_catalog();
    string[] topics = FloatingTopics.TOPICS;
    foreach (string shelf in new string[] { "news", "tech", "business", "finance", "science", "health", "sports", "entertainment", "politics", "lifestyle", "world" }) topics += shelf;
    foreach (string topic in topics) {
        var feeds = catalog.for_topic("#" + topic, 40);
        assert_nonnull(feeds);
        assert_cmpint(feeds.size, GLib.CompareOperator.GE, 10);
        var seen = new Gee.HashSet<string>();
        foreach (var feed in feeds) {
            assert_true(UrlUtils.is_http_url(feed.url) && UrlUtils.is_http_url(feed.site_url));
            assert_true(feed.title.length > 0 && feed.description.length > 0 && feed.website.contains("."));
            assert_true(seen.add(FeedDiscoveryService.feed_key(feed.url)));
            assert_true(BuiltinSources.from_url(feed.website) == NewsSource.UNKNOWN);
        }
    }
    assert_cmpint(catalog.for_topic("#Gaming", 5).size, GLib.CompareOperator.EQ, 5);
    assert_null(catalog.for_topic("gaming", 5));
    assert_null(catalog.for_topic("#sourdough", 5));
}

void test_catalog_languages() {
    var catalog = shipped_catalog();
    string code;
    foreach (string language in new string[] { "bn", "de", "es", "fa", "fr", "hi", "it", "ja", "pl", "pt", "ru", "uk", "ur" }) {
        var feeds = catalog.for_language({ language }, 40, out code);
        assert_cmpint(feeds.size, GLib.CompareOperator.GE, 2);
        assert_cmpstr(code, GLib.CompareOperator.EQ, language);
        foreach (var feed in feeds) assert_true(BuiltinSources.from_url(feed.website) == NewsSource.UNKNOWN);
    }
    assert_cmpint(catalog.for_language({ "pt_BR.UTF-8", "pt_BR", "pt", "C" }, 2, out code).size, GLib.CompareOperator.EQ, 2);
    assert_cmpstr(code, GLib.CompareOperator.EQ, "pt");
    // English readers already have the rest of the list.
    assert_null(catalog.for_language({ "en_US.UTF-8", "en", "de", "C" }, 5, out code));
    assert_null(catalog.for_language({ "C" }, 5, out code));
    assert_cmpstr(catalog.search("le monde", 5)[0].website, GLib.CompareOperator.EQ, "lemonde.fr");
}

void test_catalog_search() {
    var catalog = shipped_catalog();
    assert_cmpstr(catalog.search("ars tech", 40)[0].website, GLib.CompareOperator.EQ, "arstechnica.com");
    assert_cmpstr(catalog.search("https://www.phoronix.com/", 40)[0].title, GLib.CompareOperator.EQ, "Phoronix");
    assert_cmpstr(catalog.search("SOURDOUGH", 40)[0].title, GLib.CompareOperator.EQ, "The Perfect Loaf");
    assert_cmpint(catalog.search("wired", 3).size, GLib.CompareOperator.EQ, 3);
    assert_cmpint(catalog.search("no such feed anywhere", 40).size, GLib.CompareOperator.EQ, 0);
    // Without its file it's just empty.
    assert_cmpint(new FeedCatalog(null).search("news", 40).size, GLib.CompareOperator.EQ, 0);
}

void test_feed_key() {
    string key = FeedDiscoveryService.feed_key("https://example.com/Feed");
    foreach (string same in new string[] { "http://example.com/Feed", "https://www.example.com/Feed/", "HTTP://example.com/Feed" }) {
        assert_cmpstr(FeedDiscoveryService.feed_key(same), GLib.CompareOperator.EQ, key);
    }
    assert_true(FeedDiscoveryService.feed_key("https://example.com/other") != key);
}

void test_preview() {
    var rss = FeedDiscoveryService.parse_preview("<rss version=\"2.0\"><channel><title>Site</title><link>https://a.example</link><description>News &amp;amp; views</description><item><title><![CDATA[One & <b>only</b>]]></title><link>https://a.example/1</link><pubDate>Thu, 03 Sep 2026 07:55:42 -0400</pubDate></item><item><title>Two</title><link>https://a.example/2</link></item></channel></rss>");
    assert_cmpint(rss.articles.size, GLib.CompareOperator.EQ, 2);
    assert_cmpstr(rss.articles[0].title, GLib.CompareOperator.EQ, "One & only");
    assert_cmpstr(rss.description, GLib.CompareOperator.EQ, "News & views");
    assert_cmpstr(rss.articles[0].published, GLib.CompareOperator.EQ, "Thu, 03 Sep 2026 07:55:42 -0400");
    assert_null(rss.articles[1].published);
    var atom = FeedDiscoveryService.parse_preview("<feed xmlns=\"http://www.w3.org/2005/Atom\"><title>Site</title><subtitle>All about it</subtitle><entry><title>First</title><link href=\"https://a.example/1\"/><updated>2026-09-03T11:56:14Z</updated></entry></feed>");
    assert_cmpint(atom.articles.size, GLib.CompareOperator.EQ, 1);
    assert_cmpstr(atom.articles[0].title, GLib.CompareOperator.EQ, "First");
    assert_cmpstr(atom.description, GLib.CompareOperator.EQ, "All about it");
    assert_cmpstr(atom.articles[0].published, GLib.CompareOperator.EQ, "2026-09-03T11:56:14Z");
    assert_null(FeedDiscoveryService.parse_preview("<html><body>Gone</body></html>"));
}

void test_site_url() {
    assert_cmpstr(RssValidatorUtils.extract_site_url("<rss xmlns:atom=\"http://www.w3.org/2005/Atom\"><channel><atom:link rel=\"self\" href=\"https://feeds.example/x\"/><link> https://site.example/news </link><item><link>https://other.example/1</link></item></channel></rss>"),
        GLib.CompareOperator.EQ, "https://site.example/news");
    assert_cmpstr(RssValidatorUtils.extract_site_url("<feed xmlns=\"http://www.w3.org/2005/Atom\"><link rel=\"self\" href=\"https://feeds.example/x\"/><link href=\"https://site.example/\"/></feed>"),
        GLib.CompareOperator.EQ, "https://site.example/");
    assert_null(RssValidatorUtils.extract_site_url("<rss><channel><title>No link</title></channel></rss>"));
}

void test_short_count() {
    int[] counts = { 999, 1234, 9999, 245002, 999999, 1250000 };
    string[] texts = { "999", "1.2K", "10K", "245K", "1.0M", "1.2M" };
    for (int i = 0; i < counts.length; i++) assert_cmpstr(FeedCard.short_count(counts[i]), GLib.CompareOperator.EQ, texts[i]);
}

void check_title(string title, string host, string expected, string about = "", string? site_name = null) {
    bool needs_name;
    assert_cmpstr(FeedTitles.readable(title, host, about, site_name, out needs_name), GLib.CompareOperator.EQ, expected);
}

void test_titles() {
    // The site's name is somewhere in the title.
    check_title("Politics | Vox", "www.vox.com", "Vox – Politics");
    check_title("Technology - WSJ.com", "www.wsj.com", "WSJ – Technology");
    check_title("Science News | Latest Updates on Scientific Discoveries | The Hindu", "www.thehindu.com", "The Hindu – Science News");
    check_title("News | NME", "www.nme.com", "NME");
    check_title("Politics-News-Economic Times", "economictimes.indiatimes.com", "Economic Times – Politics");
    check_title("Lifestyle - South China Morning Post", "www.scmp.com", "South China Morning Post – Lifestyle");
    // Only a subject.
    check_title("News", "www.etonline.com", "Entertainment Tonight", "", "Entertainment Tonight");
    check_title("Business", "www.economist.com", "The Economist – Business", "Business from The Economist. You've seen the news.");
    check_title("Economy", "www.business-standard.com", "Business Standard – Economy", "", "Business Standard");
    // Fine as they are.
    foreach (string good in new string[] { "Hacker News", "New Scientist", "TechCrunch" }) check_title(good, "news.ycombinator.com", good);
    check_title("The Business of Fashion", "www.businessoffashion.com", "The Business of Fashion");
    check_title("Science-Based Medicine", "sciencebasedmedicine.org", "Science-Based Medicine");

    bool needs_name;
    FeedTitles.readable("News", "www.etonline.com", "", null, out needs_name);
    assert_true(needs_name);
}

void test_site_names() {
    assert_cmpstr(FeedTitles.name_from_page("<meta property=\"og:site_name\" content=\"Los Angeles Times\">", "www.latimes.com"), GLib.CompareOperator.EQ, "Los Angeles Times");
    // A slogan, so the name comes from the page's text.
    assert_cmpstr(FeedTitles.name_from_page("<meta property=\"og:site_name\" content=\"Solutions That Drive Care\"><title>Trends | HealthTech Magazine</title>", "healthtechmagazine.net"),
        GLib.CompareOperator.EQ, "HealthTech Magazine");
    assert_null(FeedTitles.name_from_page("<title>Just a moment...</title><a href=\"https://www.politico.com/\">", "www.politico.com"));
}

int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/feed-discovery/parse-results", test_parse_results);
    GLib.Test.add_func("/feed-discovery/bad-answers", test_parse_bad_answers);
    GLib.Test.add_func("/feed-discovery/saved-answers", test_saved_answers);
    GLib.Test.add_func("/feed-discovery/catalog-topics", test_catalog_topics);
    GLib.Test.add_func("/feed-discovery/catalog-languages", test_catalog_languages);
    GLib.Test.add_func("/feed-discovery/catalog-search", test_catalog_search);
    GLib.Test.add_func("/feed-discovery/feed-key", test_feed_key);
    GLib.Test.add_func("/feed-discovery/preview", test_preview);
    GLib.Test.add_func("/feed-discovery/site-url", test_site_url);
    GLib.Test.add_func("/feed-discovery/short-count", test_short_count);
    GLib.Test.add_func("/feed-discovery/titles", test_titles);
    GLib.Test.add_func("/feed-discovery/site-names", test_site_names);
    return GLib.Test.run();
}
