// Prints the stories the Daily Brief would pick right now, to judge them by eye.
// Uses the edition chosen in Paperboy's preferences unless given another.
//
// usage: ninja -C build brief-probe && build/brief-probe [EDITION]
//   EDITION is a Google News edition, e.g. US:en, DE:de or JP:ja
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

    var now = new GLib.DateTime.now_local();
    var stories = Paperboy.TopStoriesService.fetch_sync(GoogleNewsUtils.top_stories_url());
    if (stories == null) {
        stderr.printf("Couldn't load the top stories\n");
        return 1;
    }
    int usable = Paperboy.TopStoriesService.pick(stories, now.to_unix(), int.MAX).size;
    var picks = Paperboy.TopStoriesService.pick(stories, now.to_unix());
    print("%s, edition %s: %d stories, %d usable\n", now.format("%Y-%m-%d %H:%M"), GoogleNewsUtils.ceid(), stories.size, usable);

    for (int i = 0; i < picks.size; i++) {
        var story = picks[i];
        Paperboy.TopStoriesService.add_details(story, now.to_unix());
        string[] others = {};
        foreach (var article in story.articles) if (article != story.lead) others += article.outlet;
        print("\n%d. %s\n", i + 1, story.lead.title);
        print("   %s, %s\n", story.lead.outlet, story.lead.published != null ? DateUtils.time_ago(story.lead.published) : "no time");
        print("   Also covered by: %s\n", string.joinv(", ", others));
        print("   Summary: %s\n", story.lead.summary ?? "(none)");
        print("   Picture: %s\n", story.lead.image_url ?? "(none)");
        print("   Opens:   %s\n", story.lead.url);
    }
    return 0;
}
