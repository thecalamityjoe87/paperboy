/* Tests for which podcast episodes count as new: PodcastPlaybackStateStore's
 * is_episode_new() and mark_show_played(). The stores use the test's scratch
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

void test_new_since_subscribing() {
    var store = PodcastPlaybackStateStore.get_instance();
    int64 feed_id = subscribe();
    assert_true(store.is_episode_new(feed_id, make_episode(60)));
    assert_false(store.is_episode_new(feed_id, make_episode(-3600)));
    assert_false(store.is_episode_new(feed_id, make_episode(null)));
    // Not subscribed
    assert_false(store.is_episode_new(make_id(), make_episode(60)));
    PodcastSubscriptionStore.get_instance().unsubscribe(feed_id);
    assert_false(store.is_episode_new(feed_id, make_episode(60)));
}

void test_opening_keeps_episodes_new() {
    var store = PodcastPlaybackStateStore.get_instance();
    int64 feed_id = subscribe();
    var first = make_episode(60);
    var second = make_episode(120);
    var episodes = new Gee.ArrayList<PodcastEpisode>.wrap({ first, second });
    store.note_show_opened(feed_id, episodes);
    assert_true(store.is_episode_new(feed_id, first));
    store.mark_episode_played(first.episode_id);
    assert_false(store.is_episode_new(feed_id, first));
    assert_true(store.is_episode_new(feed_id, second));
    PodcastSubscriptionStore.get_instance().unsubscribe(feed_id);
}

void test_mark_show_played() {
    var store = PodcastPlaybackStateStore.get_instance();
    int64 feed_id = subscribe();
    int64 other_id = subscribe();
    var known = make_episode(60);
    var other = make_episode(60);
    store.note_episodes(feed_id, new Gee.ArrayList<PodcastEpisode>.wrap({ known }));
    store.note_episodes(other_id, new Gee.ArrayList<PodcastEpisode>.wrap({ other }));

    int64 announced = 0;
    ulong handler = store.show_played.connect((id) => { announced = id; });
    store.mark_show_played(feed_id);
    store.disconnect(handler);
    assert_true(announced == feed_id);
    assert_true(store.is_episode_played(known.episode_id));
    assert_false(store.is_episode_new(feed_id, known));
    assert_true(store.is_episode_new(other_id, other));
    // One that comes out later is new again.
    assert_true(store.is_episode_new(feed_id, make_episode(60)));
    PodcastSubscriptionStore.get_instance().unsubscribe(feed_id);
    PodcastSubscriptionStore.get_instance().unsubscribe(other_id);
}

int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/podcast/new/since-subscribing", test_new_since_subscribing);
    GLib.Test.add_func("/podcast/new/opening-keeps", test_opening_keeps_episodes_new);
    GLib.Test.add_func("/podcast/new/mark-show-played", test_mark_show_played);
    return GLib.Test.run();
}
