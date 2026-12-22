/* Tests for the Daily Brief: reading Google News' top stories feed, picking the
 * day's stories, scores, quotes and episodes, saving it, and when a new one is due. */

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

// --- Scores, quotes and episodes ----------------------------------------

GameScore game(string id, string league, string home, string away, string detail = "Final", int hours_ago = 10) {
    var g = new GameScore(league, league.up(), id);
    g.home_team = "Home";
    g.away_team = "Away";
    g.home_score = home;
    g.away_score = away;
    g.status = GameStatus.FINAL;
    g.status_detail = detail;
    g.start_time = new GLib.DateTime.from_unix_utc(NOW - hours_ago * 3600);
    return g;
}

string game_ids(GameScore[] games) {
    var all = new Gee.ArrayList<GameScore>();
    foreach (var g in games) all.add(g);
    string[] ids = {};
    foreach (var g in DailyBriefPicker.pick_games(all, NOW)) ids += g.game_id;
    return string.joinv(",", ids);
}

void test_games_one_per_league_first() {
    GoogleNewsUtils.set_chosen("US:en");
    assert_cmpstr(game_ids({ game("nba-far", "nba", "120", "90"), game("nba-close", "nba", "101", "100"), game("nba-mid", "nba", "110", "100"),
        game("epl", "epl", "3", "0"), game("nfl", "nfl", "30", "3") }), GLib.CompareOperator.EQ, "nfl,nba-close,epl,nba-mid");
    assert_cmpstr(game_ids({ game("nfl", "nfl", "21", "20"), game("nba-ot", "nba", "130", "120", "Final/OT"), game("nba", "nba", "101", "100") }),
        GLib.CompareOperator.EQ, "nba-ot,nfl,nba");
}

void test_games_home_leagues_lead() {
    GoogleNewsUtils.set_chosen("ES:es");
    assert_cmpstr(game_ids({ game("epl", "epl", "1", "1"), game("laliga", "laliga", "4", "0") }), GLib.CompareOperator.EQ, "laliga,epl");
    GoogleNewsUtils.set_chosen("US:en");
}

void test_games_finished_only() {
    var live = game("live", "nba", "50", "49");
    live.status = GameStatus.LIVE;
    var postponed = game("postponed", "nhl", "0", "0", "Postponed");
    postponed.no_result = true;
    var golf = game("golf", "pga", "", "");
    golf.field = new Gee.ArrayList<FieldEntry>();
    var undated = game("undated", "epl", "1", "0");
    undated.start_time = null;
    var repeated = game("ok", "nfl", "20", "10");
    assert_cmpstr(game_ids({ live, postponed, golf, undated, game("old", "mlb", "3", "2", "Final", 28), repeated, repeated }), GLib.CompareOperator.EQ, "ok");
}

void test_overtime() {
    foreach (string detail in new string[] { "Final/OT", "Final/2OT", "FINAL/SO", "Final/11", "AET", "FT-Pens" }) assert_true(DailyBriefPicker.went_to_overtime(detail));
    foreach (string detail in new string[] { "Final", "FT", "Final/7", "Scotland won by 5 wkts", "" }) assert_false(DailyBriefPicker.went_to_overtime(detail));
}

MarketIndexQuote quote(string symbol, double price) {
    var q = new MarketIndexQuote(symbol, symbol + " name");
    q.price = price;
    return q;
}

void test_quotes() {
    var all = new Gee.ArrayList<MarketIndexQuote>();
    all.add(quote("VIXY", 20));
    all.add(quote("DIA", 480.5));
    all.add(quote("QQQ", 0));
    all.add(quote("SPY", 690.25));
    var picks = DailyBriefPicker.pick_quotes(all);
    assert_cmpint(picks.size, GLib.CompareOperator.EQ, 2);
    assert_cmpstr(picks[0].symbol, GLib.CompareOperator.EQ, "SPY");
    assert_cmpstr(picks[1].symbol, GLib.CompareOperator.EQ, "DIA");
}

PodcastEpisode episode(string title, int64 feed_id, string? published) {
    var e = new PodcastEpisode();
    e.title = title;
    e.feed_id = feed_id;
    e.published = published;
    return e;
}

string episode_titles(PodcastEpisode[] episodes) {
    var all = new Gee.ArrayList<PodcastEpisode>();
    foreach (var e in episodes) all.add(e);
    string[] names = {};
    foreach (var e in DailyBriefPicker.pick_episodes(all, NOW)) names += e.title;
    return string.joinv(",", names);
}

void test_episodes() {
    string hour_ago = (NOW - 3600).to_string(), two_ago = (NOW - 7200).to_string();
    // Shows added by address keep their feed's own date.
    assert_cmpstr(episode_titles({ episode("A1", 1, two_ago), episode("A2", 1, hour_ago), episode("B", -2, "Sun, 20 Dec 2026 05:00:00 GMT") }),
        GLib.CompareOperator.EQ, "A2,B");
    assert_cmpstr(episode_titles({ episode("A1", 1, two_ago), episode("A2", 1, hour_ago) }), GLib.CompareOperator.EQ, "A2,A1");
    assert_cmpstr(episode_titles({ episode("Old", 1, (NOW - 25 * 3600).to_string()), episode("Later", 2, (NOW + 3600).to_string()),
        episode("Undated", 3, null) }), GLib.CompareOperator.EQ, "");
}

// --- Saving -------------------------------------------------------------

void test_save_and_load() {
    // Left by an earlier run.
    GLib.FileUtils.remove(GLib.Path.build_filename(GLib.Environment.get_user_data_dir(), "paperboy", "daily_brief.json"));
    assert_null(DailyBriefStore.load());
    var bridge = story("Brücke \"wieder\" geöffnet");
    bridge.lead = bridge.articles[1];
    bridge.lead.summary = "What happened";
    var brief = new DailyBrief(NOW, "DE:de", list({ bridge, story("Two") }));
    brief.quotes.add(quote("SPY", 690.25));
    brief.games.add(game("g1", "nba", "101", "100", "Final/OT"));
    brief.episodes.add(episode("Episode", -9007199254740993, (NOW - 60).to_string()));
    DailyBriefStore.save(brief);

    var loaded = DailyBriefStore.load();
    assert_nonnull(loaded);
    assert_true(loaded.built_at == NOW);
    assert_cmpstr(loaded.edition, GLib.CompareOperator.EQ, "DE:de");
    assert_cmpstr(titles(loaded.stories), GLib.CompareOperator.EQ, "Brücke \"wieder\" geöffnet|Two");
    assert_true(loaded.stories[0].lead == loaded.stories[0].articles[1]);
    assert_cmpstr(loaded.stories[0].lead.summary, GLib.CompareOperator.EQ, "What happened");
    assert_null(loaded.stories[0].lead.image_url);
    assert_cmpfloat(loaded.quotes[0].price, GLib.CompareOperator.EQ, 690.25);
    assert_true(loaded.games[0].status == GameStatus.FINAL);
    assert_cmpstr(loaded.games[0].status_detail, GLib.CompareOperator.EQ, "Final/OT");
    assert_true(loaded.games[0].start_time.to_unix() == NOW - 36000);
    assert_true(loaded.episodes[0].feed_id == -9007199254740993);
    // Nothing is lost in between.
    assert_cmpstr(DailyBriefStore.to_json(loaded), GLib.CompareOperator.EQ, DailyBriefStore.to_json(brief));
}

void test_load_unusable() {
    assert_null(DailyBriefStore.from_json("[]"));
    assert_null(DailyBriefStore.from_json("{}"));
    assert_null(DailyBriefStore.from_json("{\"version\": 99, \"stories\": [{\"articles\": [{\"title\": \"T\"}]}]}"));
    assert_null(DailyBriefStore.from_json("{\"version\": 1, \"stories\": []}"));
    GLib.Test.expect_message(null, GLib.LogLevelFlags.LEVEL_WARNING, "*couldn't read the brief*");
    assert_null(DailyBriefStore.from_json("{\"version\": 1, \"stor"));
    GLib.Test.assert_expected_messages();
}

// --- Empty sections -----------------------------------------------------

void test_gaps() {
    var brief = new DailyBrief(NOW, "US:en", list({ story("One") }));
    assert_true(DailyBriefBuilder.has_gaps(brief, false));
    brief.quotes.add(quote("SPY", 690.25));
    assert_true(DailyBriefBuilder.has_gaps(brief, false));
    brief.games.add(game("g1", "nba", "101", "100", "Final"));
    // Without podcasts there's nothing to load.
    assert_false(DailyBriefBuilder.has_gaps(brief, false));
    assert_true(DailyBriefBuilder.has_gaps(brief, true));
    brief.episodes.add(episode("Episode", 1, (NOW - 60).to_string()));
    assert_false(DailyBriefBuilder.has_gaps(brief, true));
}

// Neither the stories nor when it was built may change, or it would count as a new brief.
void test_nothing_to_fill() {
    var brief = new DailyBrief(NOW, "US:en", list({ story("One") }));
    brief.quotes.add(quote("SPY", 690.25));
    brief.games.add(game("g1", "nba", "101", "100", "Final"));
    string before = DailyBriefStore.to_json(brief);
    var loop = new GLib.MainLoop();
    bool filled = true;
    DailyBriefBuilder.fill_gaps.begin(brief, new Gee.ArrayList<PodcastSubscription>(), new Soup.Session(), (obj, result) => {
        filled = DailyBriefBuilder.fill_gaps.end(result);
        loop.quit();
    });
    loop.run();
    assert_false(filled);
    assert_cmpstr(DailyBriefStore.to_json(brief), GLib.CompareOperator.EQ, before);
}

// --- When it's due ------------------------------------------------------

GLib.DateTime at(string time) {
    try {
        return new GLib.DateTime.from_iso8601(time, new GLib.TimeZone.identifier("America/New_York"));
    } catch (GLib.Error e) {
        error("%s", e.message);
    }
}

bool due(string now, string built, int hour = 7) {
    return Managers.DailyBriefManager.is_due(at(now), hour, at(built).to_unix());
}

void test_due_at_hour() {
    assert_false(due("2026-12-20T06:59:59", "2026-12-19T07:00:10"));
    assert_true(due("2026-12-20T07:00:00", "2026-12-19T07:00:10"));
    // The same all day, and past midnight.
    assert_false(due("2026-12-20T07:01:00", "2026-12-20T07:00:10"));
    assert_false(due("2026-12-20T23:59:00", "2026-12-20T07:00:10"));
    assert_false(due("2026-12-21T06:00:00", "2026-12-20T07:00:10"));
}

void test_due_late() {
    // Off or asleep at 7, then on in the afternoon.
    assert_true(due("2026-12-20T15:00:00", "2026-12-19T07:00:10"));
    assert_true(due("2026-12-21T07:00:00", "2026-12-20T15:00:00"));
    // Off all of the day before: yesterday's never got built.
    assert_true(due("2026-12-20T05:00:00", "2026-12-18T07:00:10"));
}

void test_due_other_hours() {
    assert_true(due("2026-12-20T00:00:00", "2026-12-19T00:00:10", 0));
    assert_false(due("2026-12-20T22:00:00", "2026-12-19T23:00:10", 23));
    // Clocks go forward at 2 AM on Mar 14, 2027, and back on Nov 7.
    assert_true(due("2027-03-14T07:00:00", "2027-03-13T07:00:10"));
    assert_false(due("2027-11-07T06:59:00", "2027-11-06T07:00:10"));
    assert_true(due("2027-11-07T07:00:00", "2027-11-06T07:00:10"));
}

void test_due_after_wrong_clock() {
    assert_true(due("2026-12-20T09:00:00", "2030-01-01T07:00:00"));
}

string next(string now, int hour = 7) {
    return Managers.DailyBriefManager.next_hour(at(now), hour).format("%F %T");
}

void test_next_hour() {
    assert_cmpstr(next("2026-12-20T06:59:59"), GLib.CompareOperator.EQ, "2026-12-20 07:00:00");
    assert_cmpstr(next("2026-12-20T07:00:00"), GLib.CompareOperator.EQ, "2026-12-21 07:00:00");
    assert_cmpstr(next("2026-12-31T23:30:00", 0), GLib.CompareOperator.EQ, "2027-01-01 00:00:00");
}

// --- The page -----------------------------------------------------------

void test_column_width() {
    assert_cmpint(ColumnsLayoutUtils.column_width(880, 2, 340, 24), GLib.CompareOperator.EQ, 428);
    assert_cmpint(ColumnsLayoutUtils.column_width(704, 2, 340, 24), GLib.CompareOperator.EQ, 340);
    // Too narrow, so they stack.
    assert_cmpint(ColumnsLayoutUtils.column_width(703, 2, 340, 24), GLib.CompareOperator.EQ, 0);
    assert_cmpint(ColumnsLayoutUtils.column_width(500, 1, 340, 24), GLib.CompareOperator.EQ, 500);
    assert_cmpint(ColumnsLayoutUtils.column_width(500, 0, 340, 24), GLib.CompareOperator.EQ, 0);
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
    GLib.Test.add_func("/brief/games/one-per-league-first", test_games_one_per_league_first);
    GLib.Test.add_func("/brief/games/home-leagues-lead", test_games_home_leagues_lead);
    GLib.Test.add_func("/brief/games/finished-only", test_games_finished_only);
    GLib.Test.add_func("/brief/games/overtime", test_overtime);
    GLib.Test.add_func("/brief/quotes", test_quotes);
    GLib.Test.add_func("/brief/episodes", test_episodes);
    GLib.Test.add_func("/brief/save/round-trip", test_save_and_load);
    GLib.Test.add_func("/brief/save/unusable", test_load_unusable);
    GLib.Test.add_func("/brief/gaps/found", test_gaps);
    GLib.Test.add_func("/brief/gaps/nothing-to-fill", test_nothing_to_fill);
    GLib.Test.add_func("/brief/due/at-hour", test_due_at_hour);
    GLib.Test.add_func("/brief/due/late", test_due_late);
    GLib.Test.add_func("/brief/due/other-hours", test_due_other_hours);
    GLib.Test.add_func("/brief/due/wrong-clock", test_due_after_wrong_clock);
    GLib.Test.add_func("/brief/due/next-hour", test_next_hour);
    GLib.Test.add_func("/brief/page/column-width", test_column_width);
    return GLib.Test.run();
}
