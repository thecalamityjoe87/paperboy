/* Tests for the Daily Brief: reading Google News' top stories feed, picking the
 * day's stories from it, and choosing the article each one leads with. */

using Paperboy;

const int64 NOW = 1797811200; // Mon, 21 Dec 2026 00:00:00 GMT

string fixture(string name) {
    string path = GLib.Path.build_filename(GLib.Environment.get_variable("PAPERBOY_TEST_FIXTURES"), "feeds", name);
    string body;
    try {
        GLib.FileUtils.get_contents(path, out body);
    } catch (GLib.FileError e) {
        error("fixture %s: %s", path, e.message);
    }
    return body;
}

string outlets(TopStory story) {
    string[] names = {};
    foreach (var article in story.articles) names += article.outlet;
    return string.joinv(",", names);
}

string titles(Gee.List<TopStory> stories) {
    string[] names = {};
    foreach (var story in stories) names += story.lead.title;
    return string.joinv("|", names);
}

TopStory story(string title, string published = "Sun, 20 Dec 2026 20:00:00 GMT", int n_outlets = 3) {
    var articles = new Gee.ArrayList<StoryArticle>();
    for (int i = 0; i < n_outlets; i++) articles.add(new StoryArticle(title, "https://a.example/%d".printf(i), "Outlet %d".printf(i)));
    articles[0].published = published;
    return new TopStory(articles);
}

Gee.ArrayList<TopStory> list(TopStory[] stories) {
    var all = new Gee.ArrayList<TopStory>();
    foreach (var s in stories) all.add(s);
    return all;
}

// --- Reading the feed ---------------------------------------------------

void test_parse_coverage() {
    var stories = TopStoriesService.parse(fixture("topstories.xml"));
    assert_cmpint(stories.size, GLib.CompareOperator.EQ, 4);
    var first = stories[0];
    // Without the outlet's name, which the feed adds to the title.
    assert_cmpstr(first.lead.title, GLib.CompareOperator.EQ, "Harbor bridge reopens - at last");
    assert_cmpstr(first.lead.url, GLib.CompareOperator.EQ, "https://news.google.com/rss/articles/AAA?oc=5");
    assert_cmpstr(first.lead.published, GLib.CompareOperator.EQ, "Sun, 20 Dec 2026 21:08:29 GMT");
    // One per outlet, though The Daily Example is listed twice.
    assert_cmpstr(outlets(first), GLib.CompareOperator.EQ, "The Daily Example,City Post,ABC News");
    assert_cmpstr(first.articles[1].title, GLib.CompareOperator.EQ, "Drivers & cyclists return to the bridge");
    assert_cmpstr(first.articles[1].url, GLib.CompareOperator.EQ, "https://news.google.com/rss/articles/BBB?oc=5");
    assert_null(first.articles[1].published);
}

void test_parse_single_outlet() {
    var stories = TopStoriesService.parse(fixture("topstories.xml"));
    assert_cmpstr(outlets(stories[1]), GLib.CompareOperator.EQ, "City Post");
}

// Links with no outlet named are left out.
void test_parse_other_languages() {
    var stories = TopStoriesService.parse(fixture("topstories.xml"));
    assert_cmpstr(stories[2].lead.title, GLib.CompareOperator.EQ, "橋が再開");
    assert_cmpstr(outlets(stories[2]), GLib.CompareOperator.EQ, "例新聞,見本ニュース,テスト放送");
    assert_cmpstr(stories[3].lead.title, GLib.CompareOperator.EQ, "Brücke wieder geöffnet");
    assert_cmpstr(outlets(stories[3]), GLib.CompareOperator.EQ, "Beispiel.de");
}

void test_parse_unusable() {
    assert_cmpint(TopStoriesService.parse("not xml").size, GLib.CompareOperator.EQ, 0);
    assert_cmpint(TopStoriesService.parse("").size, GLib.CompareOperator.EQ, 0);
    assert_cmpint(TopStoriesService.parse("<rss><channel><item><title>No link</title></item></channel></rss>").size, GLib.CompareOperator.EQ, 0);
}

// --- Picking ------------------------------------------------------------

void test_pick_from_feed() {
    var picks = TopStoriesService.pick(TopStoriesService.parse(fixture("topstories.xml")), NOW);
    assert_cmpstr(titles(picks), GLib.CompareOperator.EQ, "Harbor bridge reopens - at last|橋が再開");
}

void test_pick_limits() {
    var stories = list({ story("One"), story("Two", "Sun, 20 Dec 2026 20:00:00 GMT", 2), story("Three"), story("Four"), story("Five"), story("Six"), story("Seven") });
    assert_cmpstr(titles(TopStoriesService.pick(stories, NOW)), GLib.CompareOperator.EQ, "One|Three|Four|Five|Six");
    assert_cmpstr(titles(TopStoriesService.pick(stories, NOW, 2)), GLib.CompareOperator.EQ, "One|Three");
}

void test_pick_recent_only() {
    var stories = list({ story("Edge", "Sun, 20 Dec 2026 00:00:00 GMT"), story("Old", "Sat, 19 Dec 2026 23:59:59 GMT"), story("Undated", "") });
    assert_cmpstr(titles(TopStoriesService.pick(stories, NOW)), GLib.CompareOperator.EQ, "Edge");
}

void test_pick_skips_repeats() {
    var stories = list({ story("Harbor bridge reopens after storm"), story("Storm damage: harbor bridge reopens"), story("Council passes budget") });
    assert_cmpstr(titles(TopStoriesService.pick(stories, NOW)), GLib.CompareOperator.EQ, "Harbor bridge reopens after storm|Council passes budget");
}

// --- Leading article ----------------------------------------------------

void test_roundups_tried_last() {
    var bridge = story("Harbor bridge reopens");
    bridge.articles[0].title = "Bridge reopens, and a record snowfall: Weekend Rundown";
    string order = "";
    foreach (var article in TopStoriesService.lead_candidates(bridge)) order += article.outlet + ",";
    assert_cmpstr(order, GLib.CompareOperator.EQ, "Outlet 1,Outlet 2,Outlet 0,");
}

StoryArticle read_article(string html, string? published = null) {
    var article = new StoryArticle("Title", "https://a.example/1", "A");
    article.published = published;
    TopStoriesService.read_page(article, html);
    return article;
}

void test_read_page() {
    var article = read_article("""<meta property="og:description" content="What happened"><meta property="og:image" content="https://a.example/p.jpg?w=1&amp;h=2">
        <meta property="article:published_time" content="2026-12-20T10:00:00Z">""");
    assert_cmpstr(article.summary, GLib.CompareOperator.EQ, "What happened");
    assert_cmpstr(article.image_url, GLib.CompareOperator.EQ, "https://a.example/p.jpg?w=1&h=2");
    assert_cmpstr(article.published, GLib.CompareOperator.EQ, "2026-12-20T10:00:00Z");
    assert_cmpstr(read_article("""<meta property="article:published_time" content="2026-12-20T10:00:00Z">""", "From the feed").published,
        GLib.CompareOperator.EQ, "From the feed");
}

void test_read_page_without_details() {
    var article = read_article("<p>Accept cookies?</p>");
    assert_null(article.summary);
    assert_null(article.image_url);
    assert_null(article.published);
    assert_null(read_article("""<meta name="description" content="Title">""").summary);
}

void test_can_lead() {
    string summary = """<meta name="description" content="What happened">""";
    assert_true(TopStoriesService.can_lead(read_article(summary, "Sun, 20 Dec 2026 20:00:00 GMT"), NOW));
    assert_true(TopStoriesService.can_lead(read_article(summary), NOW));
    assert_false(TopStoriesService.can_lead(read_article(summary, "Tue, 15 Dec 2026 20:00:00 GMT"), NOW));
    assert_false(TopStoriesService.can_lead(read_article("", "Sun, 20 Dec 2026 20:00:00 GMT"), NOW));
}

void test_unreadable_date_ignored() {
    assert_null(read_article("""<meta property="article:published_time" content="domingo">""").published);
}

void test_stand_in_images() {
    assert_null(read_article("""<meta property="og:image" content="https://a.example/images/ogp_default.png">""").image_url);
    assert_nonnull(read_article("""<meta property="og:image" content="https://a.example/default/bridge.jpg?fallback=default">""").image_url);
}

int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/brief/parse/coverage", test_parse_coverage);
    GLib.Test.add_func("/brief/parse/single-outlet", test_parse_single_outlet);
    GLib.Test.add_func("/brief/parse/other-languages", test_parse_other_languages);
    GLib.Test.add_func("/brief/parse/unusable", test_parse_unusable);
    GLib.Test.add_func("/brief/pick/from-feed", test_pick_from_feed);
    GLib.Test.add_func("/brief/pick/limits", test_pick_limits);
    GLib.Test.add_func("/brief/pick/recent-only", test_pick_recent_only);
    GLib.Test.add_func("/brief/pick/repeats", test_pick_skips_repeats);
    GLib.Test.add_func("/brief/lead/roundups", test_roundups_tried_last);
    GLib.Test.add_func("/brief/lead/read-page", test_read_page);
    GLib.Test.add_func("/brief/lead/no-details", test_read_page_without_details);
    GLib.Test.add_func("/brief/lead/can-lead", test_can_lead);
    GLib.Test.add_func("/brief/lead/unreadable-date", test_unreadable_date_ignored);
    GLib.Test.add_func("/brief/lead/stand-in-images", test_stand_in_images);
    return GLib.Test.run();
}
