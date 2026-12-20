/*
 * Unit tests for FeedUpdateManager's scheduling rules and its check for
 * whether a regenerated feed has anything new.
 */

const int64 MINUTE = 60;
const int64 HOUR = 60 * MINUTE;
const int64 NOW = 1800000000;

void assert_base(int64 expected, int64 update_interval, bool generated, bool notifying, bool constrained = false) {
    assert_true(FeedUpdateManager.base_check_interval(update_interval, generated, notifying, constrained) == expected);
}

void test_base_interval() {
    assert_base(HOUR, HOUR, false, false);
    assert_base(15 * MINUTE, 15 * MINUTE, false, false);
    // Generated feeds are never checked more than hourly
    assert_base(HOUR, 15 * MINUTE, true, false);
    assert_base(4 * HOUR, 4 * HOUR, true, false);
}

void test_notifying_feeds_are_checked_more_often() {
    assert_base(15 * MINUTE, HOUR, false, true);
    assert_base(15 * MINUTE, 4 * HOUR, false, true);
    assert_base(HOUR, HOUR, true, true);
    assert_base(HOUR, 15 * MINUTE, true, true);
}

void test_constrained_slowdown() {
    assert_base(4 * HOUR, HOUR, false, false, true);
    assert_base(HOUR, HOUR, false, true, true);
}

void test_quiet_feeds_slow_down() {
    assert_true(FeedUpdateManager.check_interval(HOUR, false, 0, NOW) == HOUR);
    assert_true(FeedUpdateManager.check_interval(HOUR, false, NOW - HOUR, NOW) == HOUR);
    assert_true(FeedUpdateManager.check_interval(HOUR, false, NOW - 8 * HOUR, NOW) == 2 * HOUR);
    assert_true(FeedUpdateManager.check_interval(HOUR, false, NOW - 1000 * HOUR, NOW) == 8 * HOUR);
    // At most daily, however long the interval
    assert_true(FeedUpdateManager.check_interval(4 * HOUR, false, NOW - 1000 * HOUR, NOW) == 24 * HOUR);
}

void test_quiet_notifying_feeds_do_not() {
    assert_true(FeedUpdateManager.check_interval(15 * MINUTE, true, NOW - 1000 * HOUR, NOW) == 15 * MINUTE);
}

// Items as "link" or "link@date", comma-separated
string feed(string joined) {
    var xml = new StringBuilder("<?xml version=\"1.0\"?><rss version=\"2.0\"><channel><title>T</title><link>https://example.com</link>");
    foreach (string item in joined.split(",")) {
        string[] parts = item.split("@");
        xml.append("<item><title>%s</title><link>https://example.com/%s?a=1&amp;b=2</link>".printf(parts[0], parts[0]));
        if (parts.length > 1) xml.append("<pubDate>%s</pubDate>".printf(parts[1]));
        xml.append("</item>");
    }
    xml.append("</channel></rss>");
    return xml.str;
}

void test_new_items_found() {
    assert_false(FeedUpdateManager.has_new_items(feed("1,2"), feed("1,2")));
    assert_false(FeedUpdateManager.has_new_items(feed("1,2"), feed("2,1")));
    assert_true(FeedUpdateManager.has_new_items(feed("1,2"), feed("3,1")));
    // A date found for a known item is worth saving
    assert_true(FeedUpdateManager.has_new_items(feed("1,2"), feed("1@2026-12-19,2")));
}

// The saved file keeps older items, which must not make every regeneration look new.
void test_merged_feed_is_not_new() {
    string merged = FeedUpdateManager.merge_rss_feeds(feed("1,2,3"), feed("5,4,3"));
    assert_false(FeedUpdateManager.has_new_items(merged, feed("5,4,3")));
    assert_false(FeedUpdateManager.has_new_items(merged, feed("5,4")));
    assert_false(FeedUpdateManager.has_new_items(merged, feed("1")));
    assert_true(FeedUpdateManager.has_new_items(merged, feed("6,5,4")));
}

int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/feed-update/interval/base", test_base_interval);
    GLib.Test.add_func("/feed-update/interval/notifying", test_notifying_feeds_are_checked_more_often);
    GLib.Test.add_func("/feed-update/interval/constrained", test_constrained_slowdown);
    GLib.Test.add_func("/feed-update/interval/quiet", test_quiet_feeds_slow_down);
    GLib.Test.add_func("/feed-update/interval/quiet-notifying", test_quiet_notifying_feeds_do_not);
    GLib.Test.add_func("/feed-update/generated/new-items", test_new_items_found);
    GLib.Test.add_func("/feed-update/generated/merged", test_merged_feed_is_not_new);
    return GLib.Test.run();
}
