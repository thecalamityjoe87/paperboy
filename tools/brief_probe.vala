// Builds a Daily Brief right now and prints it, to judge it by eye. Saves nothing.
// Uses the edition chosen in Paperboy's preferences unless given another.
//
// usage: ninja -C build brief-probe && build/brief-probe [EDITION [PODCAST_FEED...]]
//   EDITION is a Google News edition, e.g. US:en, DE:de or JP:ja
//   PODCAST_FEED is a show's feed address; your own shows aren't looked up
const string SCHEMA = "io.github.thecalamityjoe87.Paperboy";

string preferred_edition() {
    var schema = GLib.SettingsSchemaSource.get_default()?.lookup(SCHEMA, true);
    if (schema == null || !schema.has_key("news-edition")) return "";
    return new GLib.Settings(SCHEMA).get_string("news-edition");
}

int main(string[] args) {
    GLib.Intl.setlocale(GLib.LocaleCategory.ALL, "");
    Paperboy.HttpClientUtils.ensure_initialized();
    string wanted = args.length > 1 ? args[1] : preferred_edition();
    GoogleNewsUtils.set_chosen(wanted);
    if (args.length > 1 && GoogleNewsUtils.ceid() != wanted) {
        stderr.printf("Unknown edition: %s\n", wanted);
        return 1;
    }

    var shows = new Gee.ArrayList<Paperboy.PodcastSubscription>();
    for (int i = 2; i < args.length; i++) {
        var show = new Paperboy.PodcastSubscription();
        show.feed_id = -i;
        show.title = show.feed_url = args[i];
        shows.add(show);
    }

    Paperboy.DailyBrief? brief = null;
    var loop = new GLib.MainLoop();
    int64 started = GLib.get_monotonic_time();
    Paperboy.DailyBriefBuilder.build.begin(shows, new Soup.Session(), (obj, result) => {
        brief = Paperboy.DailyBriefBuilder.build.end(result);
        loop.quit();
    });
    loop.run();
    if (brief == null) {
        stderr.printf("Couldn't load the top stories\n");
        return 1;
    }
    print("%s, edition %s, built in %.1f s\n", new GLib.DateTime.now_local().format("%Y-%m-%d %H:%M"), brief.edition,
        (GLib.get_monotonic_time() - started) / 1000000.0);

    int number = 0;
    foreach (var story in brief.stories) {
        string[] others = {};
        foreach (var article in story.articles) if (article != story.lead) others += article.outlet;
        print("\n%d. %s\n", ++number, story.lead.title);
        print("   %s, %s\n", story.lead.outlet, story.lead.published != null ? DateUtils.time_ago(story.lead.published) : "no time");
        print("   Also covered by: %s\n", string.joinv(", ", others));
        print("   Summary: %s\n", story.lead.summary ?? "(none)");
        print("   Picture: %s\n", story.lead.image_url ?? "(none)");
        print("   Opens:   %s\n", story.lead.url);
    }

    print("\nMarkets\n");
    foreach (var quote in brief.quotes) print("   %s (%s): %.2f, %+.2f%%, as of %s\n", quote.display_name, quote.symbol, quote.price, quote.change_percent, quote.last_updated ?? "?");
    print("\nSports\n");
    foreach (var game in brief.games) {
        print("   %s: %s %s, %s %s (%s), started %s\n", game.league_display_name, game.away_team, game.away_score, game.home_team, game.home_score,
            game.status_detail, game.start_time.to_local().format("%a %H:%M"));
    }
    print("\nPodcasts\n");
    foreach (var episode in brief.episodes) print("   %s: %s, %s\n", episode.show_title, episode.title, DateUtils.time_ago(episode.published));
    return 0;
}
