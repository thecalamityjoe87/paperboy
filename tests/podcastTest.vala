/* Tests for which podcast episodes count as unplayed and new:
 * PodcastPlaybackStateStore's is_episode_unplayed(), get_new_episodes() and
 * mark_show_played(). The stores use the test's scratch
 * data dir, which outlives a run, so every test makes up its own ids.
 */
using Paperboy;

int64 next_id = 0;

int64 make_id() {
    if (next_id == 0) next_id = GLib.get_real_time();
    return next_id++;
}

// Published `offset` seconds from now; null leaves the date out.
PodcastEpisode make_episode(int64? offset) {
    var episode = new PodcastEpisode();
    episode.episode_id = make_id();
    if (offset != null) episode.published = (GLib.get_real_time() / 1000000 + offset).to_string();
    return episode;
}

int64 subscribe() {
    var show = new PodcastShow();
    show.feed_id = make_id();
    show.title = "Show";
    show.feed_url = "https://x.example/feed";
    assert_true(PodcastSubscriptionStore.get_instance().subscribe(show));
    return show.feed_id;
}

const int64 HOUR = 60 * 60;
const int64 DAY = 24 * HOUR;

// Whether exactly `expected` of a show's episodes are new.
bool new_are(int64 feed_id, PodcastEpisode[] episodes, PodcastEpisode[] expected) {
    var list = new Gee.ArrayList<PodcastEpisode>();
    foreach (var episode in episodes) list.add(episode);
    var ids = PodcastPlaybackStateStore.get_instance().get_new_episodes(feed_id, list);
    foreach (var episode in expected) {
        if (!ids.has_key(episode.episode_id)) return false;
    }
    return ids.size == expected.length;
}

void test_unplayed() {
    var store = PodcastPlaybackStateStore.get_instance();
    int64 feed_id = subscribe();
    var episode = make_episode(-3600);
    // However old, or with no date
    assert_true(store.is_episode_unplayed(feed_id, episode));
    assert_true(store.is_episode_unplayed(feed_id, make_episode(null)));
    // Not subscribed
    assert_false(store.is_episode_unplayed(make_id(), episode));
    store.mark_episode_played(episode.episode_id);
    assert_false(store.is_episode_unplayed(feed_id, episode));
    PodcastSubscriptionStore.get_instance().unsubscribe(feed_id);
}

void test_new() {
    var store = PodcastPlaybackStateStore.get_instance();
    int64 feed_id = subscribe();
    var older = make_episode(-30 * HOUR);
    var second = make_episode(-12 * HOUR);
    var latest = make_episode(-9 * HOUR);
    var undated = make_episode(null);
    // Everything from the last day, in any order
    assert_true(new_are(feed_id, { older, latest, undated, second }, { latest, second }));
    // The latest stays new for longer.
    var new_until = store.get_new_episodes(feed_id, new Gee.ArrayList<PodcastEpisode>.wrap({ latest, second }));
    assert_true((int64) new_until.get(latest.episode_id) == int64.parse(latest.published) + 30 * DAY);
    assert_true((int64) new_until.get(second.episode_id) == int64.parse(second.published) + DAY);
    // Opening the show changes nothing.
    store.note_show_opened(feed_id, new Gee.ArrayList<PodcastEpisode>.wrap({ latest, second, older }));
    assert_true(new_are(feed_id, { latest, second, older }, { latest, second }));
    // Playing one leaves the other, and doesn't make an older one new.
    store.mark_episode_played(latest.episode_id);
    assert_true(new_are(feed_id, { latest, second, older }, { second }));
    store.mark_episode_played(second.episode_id);
    assert_true(new_are(feed_id, { latest, second, older }, {}));
    assert_true(store.is_episode_unplayed(feed_id, older));
    PodcastSubscriptionStore.get_instance().unsubscribe(feed_id);
}

void test_new_latest() {
    int64 feed_id = subscribe();
    var last_week = make_episode(-12 * DAY);
    var this_week = make_episode(-5 * DAY);
    // Only the latest, when nothing came out in the last day
    assert_true(new_are(feed_id, { this_week, last_week }, { this_week }));
    // Up to 30 days
    var recent = make_episode(-29 * DAY);
    var finished = make_episode(-31 * DAY);
    assert_true(new_are(feed_id, { recent, finished }, { recent }));
    assert_true(new_are(feed_id, { finished }, {}));
    PodcastSubscriptionStore.get_instance().unsubscribe(feed_id);
    // Not subscribed
    assert_true(new_are(feed_id, { this_week, last_week }, {}));
}

void test_mark_show_played() {
    var store = PodcastPlaybackStateStore.get_instance();
    int64 feed_id = subscribe();
    int64 other_id = subscribe();
    var known = make_episode(-60);
    var other = make_episode(-60);
    store.note_episodes(feed_id, new Gee.ArrayList<PodcastEpisode>.wrap({ known }));
    store.note_episodes(other_id, new Gee.ArrayList<PodcastEpisode>.wrap({ other }));

    int64 announced = 0;
    ulong handler = store.show_played.connect((id) => { announced = id; });
    store.mark_show_played(feed_id);
    store.disconnect(handler);
    assert_true(announced == feed_id);
    assert_true(store.is_episode_played(known.episode_id));
    assert_true(new_are(other_id, { other }, { other }));
    // Older episodes that weren't loaded at the time are covered as well.
    var unloaded = make_episode(-3600);
    assert_false(store.is_episode_unplayed(feed_id, unloaded));
    assert_true(new_are(feed_id, { known }, {}));
    assert_true(new_are(feed_id, { unloaded }, {}));
    // One that comes out later counts again.
    var later = make_episode(60);
    assert_true(store.is_episode_unplayed(feed_id, later));
    assert_true(new_are(feed_id, { later, known }, { later }));
    PodcastSubscriptionStore.get_instance().unsubscribe(feed_id);
    PodcastSubscriptionStore.get_instance().unsubscribe(other_id);
}

int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/podcast/unplayed", test_unplayed);
    GLib.Test.add_func("/podcast/new/last-day", test_new);
    GLib.Test.add_func("/podcast/new/latest", test_new_latest);
    GLib.Test.add_func("/podcast/mark-show-played", test_mark_show_played);
    return GLib.Test.run();
}
