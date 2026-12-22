/* Tests for notifications: NotificationStore's "announce each item once"
 * bookkeeping, and NotificationManager's rules for what's recent, when quiet
 * hours apply, which key a feed goes by, and which stories count as breaking news. */

using Managers;
using Paperboy;

const int64 NOW = 1800000000;
const int64 DAY = 24 * 60 * 60;

Gee.ArrayList<string> ids(string joined) {
    var list = new Gee.ArrayList<string>();
    foreach (string s in joined.split(",")) list.add(s);
    return list;
}

string record(NotificationStore store, string scope, string joined, int64 now = NOW) {
    return string.joinv(",", store.record_new(scope, ids(joined), now).to_array());
}

void assert_new(NotificationStore store, string joined, string expected, int64 now = NOW) {
    assert_cmpstr(record(store, "feed:a", joined, now), GLib.CompareOperator.EQ, expected);
}

// --- NotificationStore --------------------------------------------------

void test_first_fetch_is_silent() {
    var store = new NotificationStore(":memory:");
    assert_new(store, "1,2,3", "");
    assert_new(store, "1,2,3", "");
}

void test_new_items_reported_once_in_order() {
    var store = new NotificationStore(":memory:");
    assert_new(store, "1,2", "");
    assert_new(store, "4,3,1,2", "4,3");
    assert_new(store, "4,3,1,2", "");
}

void test_duplicate_ids_reported_once() {
    var store = new NotificationStore(":memory:");
    assert_new(store, "1", "");
    assert_new(store, "2,2,1", "2");
}

// A failed or empty first fetch must not make the next full one look new.
void test_empty_fetch_does_not_seed() {
    var store = new NotificationStore(":memory:");
    assert_cmpint(store.record_new("feed:a", new Gee.ArrayList<string>(), NOW).size, GLib.CompareOperator.EQ, 0);
    assert_new(store, "1,2", "");
    assert_new(store, "3,1,2", "3");
}

void test_scopes_are_independent() {
    var store = new NotificationStore(":memory:");
    assert_new(store, "1", "");
    assert_cmpstr(record(store, "feed:b", "1,2"), GLib.CompareOperator.EQ, "");
    assert_new(store, "1,2", "2");
}

void test_item_dropping_out_briefly_is_not_new() {
    var store = new NotificationStore(":memory:");
    assert_new(store, "1,2", "");
    assert_new(store, "2", "", NOW + DAY);
    assert_new(store, "1,2", "", NOW + 2 * DAY);
}

// Even after months away, what's still in the feed isn't new.
void test_long_gap_keeps_items_still_in_feed() {
    var store = new NotificationStore(":memory:");
    assert_new(store, "1,2", "");
    assert_new(store, "3,1,2", "3", NOW + 200 * DAY);
    assert_new(store, "3,1,2", "", NOW + 201 * DAY);
}

void test_forget_scope_starts_over() {
    var store = new NotificationStore(":memory:");
    assert_new(store, "1", "");
    store.forget_scope("feed:a");
    assert_new(store, "1,2", "");
    assert_new(store, "1,2,3", "3");
}

string unopened(NotificationStore store, string scope = "feed:a") {
    var found = store.get_unopened(scope);
    found.sort();
    return string.joinv(",", found.to_array());
}

void test_unopened_until_cleared() {
    var store = new NotificationStore(":memory:");
    store.add_unopened("feed:a", store.record_new("feed:a", ids("1,2"), NOW));
    assert_cmpstr(unopened(store), GLib.CompareOperator.EQ, "");
    store.add_unopened("feed:a", store.record_new("feed:a", ids("3,1,2"), NOW));
    store.add_unopened("feed:a", store.record_new("feed:a", ids("4,3,1,2"), NOW));
    // A check that finds nothing new leaves the earlier ones alone.
    store.add_unopened("feed:a", store.record_new("feed:a", ids("4,3,1,2"), NOW));
    assert_cmpstr(unopened(store), GLib.CompareOperator.EQ, "3,4");
    assert_cmpstr(unopened(store, "feed:b"), GLib.CompareOperator.EQ, "");

    store.clear_unopened("feed:a");
    assert_cmpstr(unopened(store), GLib.CompareOperator.EQ, "");
    assert_new(store, "4,3,1,2", "");
}

void test_unopened_forgotten_with_item() {
    var store = new NotificationStore(":memory:");
    assert_new(store, "1", "");
    store.add_unopened("feed:a", store.record_new("feed:a", ids("2,1"), NOW));
    store.add_unopened("feed:a", store.record_new("feed:a", ids("3,1"), NOW + 61 * DAY));
    assert_cmpstr(unopened(store), GLib.CompareOperator.EQ, "3");
    store.forget_scope("feed:a");
    assert_cmpstr(unopened(store), GLib.CompareOperator.EQ, "");
}

// Several outlets feed one category, and each one's first articles aren't news.
void test_outlets_seeded_separately() {
    var store = new NotificationStore(":memory:");
    assert_cmpint(store.record_new("category:t", ids("1,2"), NOW, "category:t:bbc").size, GLib.CompareOperator.EQ, 0);
    assert_cmpint(store.record_new("category:t", ids("5,6"), NOW, "category:t:npr").size, GLib.CompareOperator.EQ, 0);
    assert_true(store.is_seeded("category:t:bbc"));
    assert_false(store.is_seeded("category:t:wsj"));
    assert_cmpint(store.record_new("category:t", ids("3,1"), NOW, "category:t:bbc").size, GLib.CompareOperator.EQ, 1);
    // Already seen through another outlet.
    assert_cmpint(store.record_new("category:t", ids("3,5"), NOW, "category:t:npr").size, GLib.CompareOperator.EQ, 0);
}

void test_notified_until_cleared() {
    var store = new NotificationStore(":memory:");
    assert_false(store.was_notified("category:t"));
    store.set_notified("category:t");
    store.set_notified("category:t");
    assert_true(store.was_notified("category:t"));
    assert_false(store.was_notified("category:u"));
    store.clear_unopened("category:t");
    assert_false(store.was_notified("category:t"));
}

void test_category_seed_scope() {
    assert_cmpstr(NotificationManager.category_seed_scope("us", "https://www.bbc.com/news/a"), GLib.CompareOperator.EQ, "category:us:bbc");
    assert_cmpstr(NotificationManager.category_seed_scope("us", "https://news.google.com/a"), GLib.CompareOperator.EQ, "category:us:other");
}

void test_category_due() {
    assert_true(CategoryUpdateManager.is_due(0, 900, NOW));
    assert_true(CategoryUpdateManager.is_due(NOW - 900, 900, NOW));
    assert_false(CategoryUpdateManager.is_due(NOW - 899, 900, NOW));
    assert_false(CategoryUpdateManager.is_due(0, -1, NOW)); // manual updates
}

void test_guardian_public_feeds() {
    foreach (string category in NewsPreferences.ALL_CATEGORIES) {
        assert_nonnull(GuardianFetcher.public_feed_url(category));
    }
    assert_null(GuardianFetcher.public_feed_url("frontpage"));
}

void test_remembers_across_reopen() {
    string dir;
    try {
        dir = GLib.DirUtils.make_tmp("paperboy-notify-XXXXXX");
    } catch (GLib.Error e) {
        assert_not_reached();
    }
    string path = GLib.Path.build_filename(dir, "n.db");
    var store = new NotificationStore(path);
    assert_new(store, "1", "");
    store = null;
    store = new NotificationStore(path);
    assert_new(store, "2,1", "2");
    store = null;
    GLib.FileUtils.remove(path);
    GLib.DirUtils.remove(dir);
}

// --- Rules --------------------------------------------------------------

void test_is_recent() {
    assert_true(NotificationManager.is_recent((NOW - 3600).to_string(), NOW));
    assert_true(NotificationManager.is_recent((NOW - DAY).to_string(), NOW));
    assert_false(NotificationManager.is_recent((NOW - DAY - 1).to_string(), NOW));
    assert_true(NotificationManager.is_recent((NOW + 3600).to_string(), NOW)); // clock skew
    assert_true(NotificationManager.is_recent(null, NOW));
    assert_true(NotificationManager.is_recent("not a date", NOW));
}

void test_quiet_hours_overnight() {
    assert_true(NotificationManager.in_quiet_hours(22, 22, 7));
    assert_true(NotificationManager.in_quiet_hours(0, 22, 7));
    assert_true(NotificationManager.in_quiet_hours(6, 22, 7));
    assert_false(NotificationManager.in_quiet_hours(7, 22, 7));
    assert_false(NotificationManager.in_quiet_hours(21, 22, 7));
}

void test_quiet_hours_same_day() {
    assert_true(NotificationManager.in_quiet_hours(9, 9, 17));
    assert_false(NotificationManager.in_quiet_hours(17, 9, 17));
    assert_false(NotificationManager.in_quiet_hours(8, 9, 17));
    assert_false(NotificationManager.in_quiet_hours(9, 9, 9));
}

void test_feed_key() {
    var source = new RssSource();
    source.url = "https://x.example/feed";
    assert_cmpstr(NotificationManager.feed_key(source), GLib.CompareOperator.EQ, "https://x.example/feed");
    source.url = "file:///tmp/x.xml";
    assert_cmpstr(NotificationManager.feed_key(source), GLib.CompareOperator.EQ, "file:///tmp/x.xml");
    source.original_url = "https://x.example";
    assert_cmpstr(NotificationManager.feed_key(source), GLib.CompareOperator.EQ, "https://x.example");
}

// --- Breaking news --------------------------------------------------------

ArticleItem report(string outlet, string title, int64 age = 600) {
    return new ArticleItem(title, "https://%s.example/a".printf(outlet), null, "frontpage", outlet, (NOW - age).to_string());
}

// Joins the outlets found to have the story.
string find_story(ArticleItem[] items, string[] announced = {}) {
    var list = new Gee.ArrayList<ArticleItem>();
    foreach (var item in items) list.add(item);
    var known = new Gee.ArrayList<string>.wrap(announced);
    string[] outlets = {};
    foreach (var item in BreakingStories.find(list, known, NOW)) outlets += item.source_name;
    return string.joinv(",", outlets);
}

const string BBC_TITLE = "US soldier found guilty of wire fraud in $400,000 bet on Maduro's removal";
const string PBS_TITLE = "U.S. soldier convicted of wire fraud in case involving bets on Maduro's ouster in Venezuela";
const string WSJ_TITLE = "Soldier Who Bet on Maduro Capture Convicted of Wire Fraud";

void test_breaking_same_story() {
    assert_true(BreakingStories.matches(BBC_TITLE, PBS_TITLE));
    assert_true(BreakingStories.matches(BBC_TITLE, WSJ_TITLE));
    assert_true(BreakingStories.matches("Nation’s banks hit by strikes", "Strike hits nation's bank"));
    assert_false(BreakingStories.matches(BBC_TITLE, "House Democratic Leader Jeffries unveils agenda for first 100 hours of new Congress"));
    // Only common words in common.
    assert_false(BreakingStories.matches("What we know about the new year", "What to know about the new year"));
    assert_false(BreakingStories.matches("", ""));
}

void test_breaking_needs_three_outlets() {
    assert_cmpstr(find_story({ report("bbc", BBC_TITLE), report("x", "Something else entirely happened"), report("pbs", PBS_TITLE), report("wsj", WSJ_TITLE) }),
        GLib.CompareOperator.EQ, "bbc,pbs,wsj");
    assert_cmpstr(find_story({ report("bbc", BBC_TITLE), report("pbs", PBS_TITLE) }), GLib.CompareOperator.EQ, "");
    // One outlet repeating itself doesn't count.
    assert_cmpstr(find_story({ report("bbc", BBC_TITLE), report("bbc", WSJ_TITLE), report("pbs", PBS_TITLE) }), GLib.CompareOperator.EQ, "");
    assert_cmpstr(find_story({}), GLib.CompareOperator.EQ, "");
}

void test_breaking_window() {
    int64 window = BreakingStories.WINDOW_SECONDS;
    assert_cmpstr(find_story({ report("bbc", BBC_TITLE, window - 1), report("pbs", PBS_TITLE), report("wsj", WSJ_TITLE) }), GLib.CompareOperator.EQ, "bbc,pbs,wsj");
    assert_cmpstr(find_story({ report("bbc", BBC_TITLE, window), report("pbs", PBS_TITLE), report("wsj", WSJ_TITLE) }), GLib.CompareOperator.EQ, "");
    assert_cmpstr(find_story({ report("bbc", BBC_TITLE, -60), report("pbs", PBS_TITLE), report("wsj", WSJ_TITLE) }), GLib.CompareOperator.EQ, "");
}

void test_breaking_not_announced_twice() {
    ArticleItem[] items = { report("bbc", BBC_TITLE), report("pbs", PBS_TITLE), report("wsj", WSJ_TITLE) };
    assert_cmpstr(find_story(items, { WSJ_TITLE }), GLib.CompareOperator.EQ, "");
    assert_cmpstr(find_story(items, { "Something else entirely happened" }), GLib.CompareOperator.EQ, "bbc,pbs,wsj");
}

void test_breaking_alert_log() {
    var store = new NotificationStore(":memory:");
    store.add_breaking_alert("One", NOW);
    store.add_breaking_alert("Two", NOW + 10);
    assert_cmpint(store.get_breaking_alerts(NOW - DAY, NOW + 10).size, GLib.CompareOperator.EQ, 2);
    assert_cmpint(store.get_breaking_alerts(NOW, NOW + 10).size, GLib.CompareOperator.EQ, 1);
    assert_cmpint(store.get_breaking_alerts(NOW - DAY, NOW).size, GLib.CompareOperator.EQ, 1);
}

void test_breaking_parse() {
    var items = BreakingNewsWatcher.parse("""<?xml version="1.0"?>
        <rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/" xmlns:atom="http://www.w3.org/2005/Atom"><channel>
        <title>Feed</title><atom:link href="https://a.example/feed"/>
        <item><title><![CDATA[ One & two ]]></title><media:title>Photo</media:title><link>https://a.example/1</link>
            <pubDate>Sat, 19 Dec 2026 12:05:11 -0500</pubDate></item>
        <item><title>No date</title><link>https://a.example/2</link></item>
        <item><title>No address</title><pubDate>Sat, 19 Dec 2026 12:05:11 GMT</pubDate></item>
        </channel></rss>""", "A");
    assert_cmpint(items.size, GLib.CompareOperator.EQ, 1);
    assert_cmpstr(items[0].title, GLib.CompareOperator.EQ, "One & two");
    assert_cmpstr(items[0].url, GLib.CompareOperator.EQ, "https://a.example/1");
    assert_cmpstr(items[0].source_name, GLib.CompareOperator.EQ, "A");
    assert_true(DateUtils.parse_published_datetime(items[0].published).to_unix() == 1797699911);
    assert_cmpint(BreakingNewsWatcher.parse("not xml", "A").size, GLib.CompareOperator.EQ, 0);
}

// --- Delivery -----------------------------------------------------------

void test_launcher_lookup() {
    try {
        string root = GLib.DirUtils.make_tmp("paperboy-launcher-XXXXXX");
        string apps = GLib.Path.build_filename(root, "usr", "share", "applications");
        GLib.DirUtils.create_with_parents(apps, 0755);
        string[] dirs = { "/nonexistent", GLib.Path.build_filename(root, "usr", "share") };
        assert_false(NotificationManager.has_launcher("a.b.App", dirs, null));

        string launcher = GLib.Path.build_filename(apps, "a.b.App.desktop");
        GLib.FileUtils.set_contents(launcher, "");
        assert_true(NotificationManager.has_launcher("a.b.App", dirs, null));
        assert_true(NotificationManager.has_launcher("a.b.App", dirs, "/tmp/.mount_other"));
        // The AppImage's own copy doesn't count
        assert_false(NotificationManager.has_launcher("a.b.App", dirs, root));

        GLib.FileUtils.remove(launcher);
        GLib.DirUtils.remove(apps);
        GLib.DirUtils.remove(GLib.Path.build_filename(root, "usr", "share"));
        GLib.DirUtils.remove(GLib.Path.build_filename(root, "usr"));
        GLib.DirUtils.remove(root);
    } catch (GLib.Error e) {
        assert_no_error(e);
    }
}

uint8 alpha_at(Gdk.Pixbuf image, int x, int y) {
    unowned uint8[] pixels = image.get_pixels_with_length();
    return pixels[y * image.rowstride + x * image.n_channels + 3];
}

void test_icon_shapes() {
    string path = GLib.Path.build_filename(GLib.Environment.get_tmp_dir(), "paperboy-wide-logo.png");
    try {
        var wide = new Gdk.Pixbuf(Gdk.Colorspace.RGB, false, 8, 1600, 900);
        wide.fill((uint32) 0xff0000ff);
        wide.save(path, "png");
    } catch (GLib.Error e) {
        assert_no_error(e);
    }
    var logo = PixbufUtils.load_sidebar_style(path, 128, false);
    var cover = PixbufUtils.load_sidebar_style(path, 128, true);
    GLib.FileUtils.remove(path);
    foreach (var image in new Gdk.Pixbuf[] { logo, cover }) {
        assert_cmpint(image.width, GLib.CompareOperator.EQ, 128);
        assert_cmpint(image.height, GLib.CompareOperator.EQ, 128);
        assert_cmpint(alpha_at(image, 0, 0), GLib.CompareOperator.EQ, 0);
        assert_cmpint(alpha_at(image, 64, 64), GLib.CompareOperator.EQ, 255);
    }
    // Outside a circle, but inside a rounded square
    assert_cmpint(alpha_at(logo, 10, 10), GLib.CompareOperator.EQ, 0);
    assert_cmpint(alpha_at(cover, 10, 10), GLib.CompareOperator.EQ, 255);
    assert_null(PixbufUtils.load_sidebar_style("/nonexistent.png", 128, false));
}

// GNOME shows a "missing" icon for a notification without one.
void test_category_icons() {
    var categories = new Gee.ArrayList<string>();
    foreach (string category in NewsPreferences.ALL_CATEGORIES) categories.add(category);
    categories.add(DailyBriefPage.CATEGORY_ID);
    foreach (string category in categories) {
        string? path = CategoryIconsUtils.dark_icon_path(category);
        assert_nonnull(path);
        var icon = PixbufUtils.load_sidebar_style(path, 128, false, 0.7);
        assert_nonnull(icon);
        assert_cmpint(alpha_at(icon, 0, 0), GLib.CompareOperator.EQ, 0);
        assert_cmpint(alpha_at(icon, 64, 4), GLib.CompareOperator.GT, 200);
    }
    assert_nonnull(DataPathsUtils.find_data_file("icons/128x128/paperboy.png"));
}

// Breaking news finds its logo through the outlet's short name
void test_breaking_outlets_resolve() {
    foreach (unowned BuiltinSource s in BuiltinSources.ALL) {
        assert_true(BuiltinSources.from_name(BuiltinSources.short_name(s.source)) == s.source);
    }
}


// ---- "New" labels on a feed's page ----

Gee.ArrayList<string> url_list(string[] urls) {
    var list = new Gee.ArrayList<string>();
    foreach (string url in urls) list.add(url);
    return list;
}

void test_feed_visit_labels_snapshot() {
    var visit = new FeedVisitNewArticles();
    visit.begin("rssfeed:https://a.example/feed", url_list({ "https://a.example/1", "https://a.example/2" }));
    assert_true(visit.is_new("rssfeed:https://a.example/feed", "https://a.example/1"));
    assert_false(visit.is_new("rssfeed:https://a.example/feed", "https://a.example/3"));
    // Not on another page, even with the same article.
    assert_false(visit.is_new("myfeed", "https://a.example/1"));
}

void test_feed_visit_adds_arrivals_for_same_feed_only() {
    var visit = new FeedVisitNewArticles();
    visit.begin("rssfeed:https://a.example/feed", url_list({}));
    assert_true(visit.add("rssfeed:https://a.example/feed", url_list({ "https://a.example/9" })));
    assert_true(visit.is_new("rssfeed:https://a.example/feed", "https://a.example/9"));
    assert_false(visit.add("rssfeed:https://b.example/feed", url_list({ "https://b.example/1" })));
    assert_false(visit.is_new("rssfeed:https://b.example/feed", "https://b.example/1"));
}

void test_feed_visit_lasts_one_visit() {
    var visit = new FeedVisitNewArticles();
    visit.begin("rssfeed:https://a.example/feed", url_list({ "https://a.example/1", "https://a.example/2" }));
    visit.forget("https://a.example/1");
    assert_false(visit.is_new("rssfeed:https://a.example/feed", "https://a.example/1"));
    assert_true(visit.is_new("rssfeed:https://a.example/feed", "https://a.example/2"));
    // Opening the feed again starts over.
    visit.begin("rssfeed:https://a.example/feed", url_list({}));
    assert_false(visit.is_new("rssfeed:https://a.example/feed", "https://a.example/2"));
}

int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/notifications/store/first-fetch-silent", test_first_fetch_is_silent);
    GLib.Test.add_func("/notifications/store/reported-once", test_new_items_reported_once_in_order);
    GLib.Test.add_func("/notifications/store/duplicates", test_duplicate_ids_reported_once);
    GLib.Test.add_func("/notifications/store/empty-fetch", test_empty_fetch_does_not_seed);
    GLib.Test.add_func("/notifications/store/scopes", test_scopes_are_independent);
    GLib.Test.add_func("/notifications/store/brief-dropout", test_item_dropping_out_briefly_is_not_new);
    GLib.Test.add_func("/notifications/store/long-gap", test_long_gap_keeps_items_still_in_feed);
    GLib.Test.add_func("/notifications/store/forget", test_forget_scope_starts_over);
    GLib.Test.add_func("/notifications/store/reopen", test_remembers_across_reopen);
    GLib.Test.add_func("/notifications/store/unopened", test_unopened_until_cleared);
    GLib.Test.add_func("/notifications/store/unopened-forgotten", test_unopened_forgotten_with_item);
    GLib.Test.add_func("/notifications/store/outlets-seeded", test_outlets_seeded_separately);
    GLib.Test.add_func("/notifications/store/notified", test_notified_until_cleared);
    GLib.Test.add_func("/notifications/categories/seed-scope", test_category_seed_scope);
    GLib.Test.add_func("/notifications/categories/due", test_category_due);
    GLib.Test.add_func("/notifications/categories/guardian-feeds", test_guardian_public_feeds);
    GLib.Test.add_func("/notifications/rules/recent", test_is_recent);
    GLib.Test.add_func("/notifications/rules/quiet-overnight", test_quiet_hours_overnight);
    GLib.Test.add_func("/notifications/rules/quiet-same-day", test_quiet_hours_same_day);
    GLib.Test.add_func("/notifications/rules/feed-key", test_feed_key);
    GLib.Test.add_func("/notifications/breaking/same-story", test_breaking_same_story);
    GLib.Test.add_func("/notifications/breaking/three-outlets", test_breaking_needs_three_outlets);
    GLib.Test.add_func("/notifications/breaking/window", test_breaking_window);
    GLib.Test.add_func("/notifications/breaking/announced", test_breaking_not_announced_twice);
    GLib.Test.add_func("/notifications/breaking/alert-log", test_breaking_alert_log);
    GLib.Test.add_func("/notifications/breaking/parse", test_breaking_parse);
    GLib.Test.add_func("/notifications/delivery/launcher", test_launcher_lookup);
    GLib.Test.add_func("/notifications/delivery/icon-shapes", test_icon_shapes);
    GLib.Test.add_func("/notifications/delivery/category-icons", test_category_icons);
    GLib.Test.add_func("/notifications/delivery/outlet-logos", test_breaking_outlets_resolve);
    GLib.Test.add_func("/notifications/feed-visit/snapshot", test_feed_visit_labels_snapshot);
    GLib.Test.add_func("/notifications/feed-visit/arrivals", test_feed_visit_adds_arrivals_for_same_feed_only);
    GLib.Test.add_func("/notifications/feed-visit/one-visit", test_feed_visit_lasts_one_visit);
    return GLib.Test.run();
}
