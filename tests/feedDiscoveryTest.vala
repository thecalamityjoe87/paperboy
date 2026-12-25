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

void test_feed_key() {
    string key = FeedDiscoveryService.feed_key("https://example.com/Feed");
    foreach (string same in new string[] { "http://example.com/Feed", "https://www.example.com/Feed/", "HTTP://example.com/Feed" }) {
        assert_cmpstr(FeedDiscoveryService.feed_key(same), GLib.CompareOperator.EQ, key);
    }
    assert_true(FeedDiscoveryService.feed_key("https://example.com/other") != key);
}

void test_headlines() {
    var rss = FeedDiscoveryService.parse_headlines("<rss version=\"2.0\"><channel><title>Site</title><link>https://a.example</link><item><title><![CDATA[One & <b>only</b>]]></title><link>https://a.example/1</link></item><item><title>Two</title><link>https://a.example/2</link></item></channel></rss>");
    assert_cmpint(rss.size, GLib.CompareOperator.EQ, 2);
    assert_cmpstr(rss[0], GLib.CompareOperator.EQ, "One & only");
    var atom = FeedDiscoveryService.parse_headlines("<feed xmlns=\"http://www.w3.org/2005/Atom\"><title>Site</title><entry><title>First</title><link href=\"https://a.example/1\"/></entry></feed>");
    assert_cmpint(atom.size, GLib.CompareOperator.EQ, 1);
    assert_cmpstr(atom[0], GLib.CompareOperator.EQ, "First");
    assert_null(FeedDiscoveryService.parse_headlines("<html><body>Gone</body></html>"));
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
    GLib.Test.add_func("/feed-discovery/feed-key", test_feed_key);
    GLib.Test.add_func("/feed-discovery/headlines", test_headlines);
    GLib.Test.add_func("/feed-discovery/site-url", test_site_url);
    GLib.Test.add_func("/feed-discovery/short-count", test_short_count);
    GLib.Test.add_func("/feed-discovery/titles", test_titles);
    GLib.Test.add_func("/feed-discovery/site-names", test_site_names);
    return GLib.Test.run();
}
