/* Tests for NavigationHistory, the Back/Forward list of pages: visiting,
 * moving back and forward, dropping what's ahead, the size cap, skipping
 * pages that can't be gone back to, and letting go of kept images. */

using Managers;

NavigationEntry page(string id, string? area = null) {
    return new NavigationEntry(id, area);
}

string current_id(NavigationHistory history) {
    return history.current != null ? history.current.page_id : "(none)";
}

void test_back_and_forward() {
    var history = new NavigationHistory();
    history.visit(page("frontpage"));
    assert_false(history.can_go_back);
    history.visit(page("rssfeed:a"));
    history.visit(page("saved"));
    assert_true(history.can_go_back);
    assert_false(history.can_go_forward);

    assert_cmpstr(history.go(-1).page_id, GLib.CompareOperator.EQ, "rssfeed:a");
    assert_cmpstr(history.go(-1).page_id, GLib.CompareOperator.EQ, "frontpage");
    assert_null(history.go(-1));
    assert_cmpstr(current_id(history), GLib.CompareOperator.EQ, "frontpage");
    assert_cmpstr(history.go(1).page_id, GLib.CompareOperator.EQ, "rssfeed:a");
    assert_true(history.can_go_forward);
}

void test_visit_drops_forward_pages() {
    var history = new NavigationHistory();
    foreach (string id in new string[] { "a", "b", "c" }) history.visit(page(id));
    history.go(-1);
    history.go(-1);
    history.visit(page("d"));
    assert_false(history.can_go_forward);
    assert_cmpint(history.size, GLib.CompareOperator.EQ, 2);
    assert_cmpstr(history.go(-1).page_id, GLib.CompareOperator.EQ, "a");
}

void test_same_page_adds_nothing() {
    var history = new NavigationHistory();
    int changes = 0;
    history.changed.connect(() => { changes++; });
    history.visit(page("saved"));
    history.visit(page("saved"));
    assert_cmpint(history.size, GLib.CompareOperator.EQ, 1);
    assert_cmpint(changes, GLib.CompareOperator.EQ, 1);
    // Local News for another city is another page.
    history.visit(page("local_news", "nyc"));
    history.visit(page("local_news", "boston"));
    assert_cmpint(history.size, GLib.CompareOperator.EQ, 3);
}

void test_keeps_last_pages() {
    var history = new NavigationHistory();
    for (int i = 0; i < NavigationHistory.MAX_ENTRIES + 5; i++) history.visit(page("p%d".printf(i)));
    assert_cmpint(history.size, GLib.CompareOperator.EQ, NavigationHistory.MAX_ENTRIES);
    NavigationEntry? oldest = null;
    while (history.can_go_back) oldest = history.go(-1);
    assert_cmpstr(oldest.page_id, GLib.CompareOperator.EQ, "p5");
}

// Pages two steps away keep their swipe picture but not their card images;
// further away keep neither, and forgetting a position drops both.
void test_forgets_far_images() {
    var history = new NavigationHistory();
    for (int i = 0; i < 5; i++) {
        var entry = page("rssfeed:%d".printf(i));
        entry.image = Gdk.Paintable.new_empty(1, 1);
        entry.pictures = new Gee.HashMap<string, Gdk.Paintable>();
        entry.pictures.set("https://example.com/%d.jpg".printf(i), Gdk.Paintable.new_empty(1, 1));
        history.visit(entry);
    }
    history.forget_images_beyond(2);
    // At page 4: 3 is next door, 2 is two away, 1 and 0 further.
    var three = history.peek(-1);
    var two = history.peek(-2);
    var one = history.peek(-3);
    assert_nonnull(three.image);
    assert_nonnull(three.pictures);
    assert_nonnull(two.image);
    assert_null(two.pictures);
    assert_null(one.image);
    assert_null(one.pictures);
    assert_null(history.peek(-4).image);

    three.forget_position();
    assert_null(three.image);
    assert_null(three.pictures);
}

void test_skips_unusable_pages() {
    var history = new NavigationHistory();
    foreach (string id in new string[] { "a", "gone1", "gone2", "d" }) history.visit(page(id));
    // Back skips (and drops) the two removed feeds.
    var landed = history.go(-1, (e) => { return !e.page_id.has_prefix("gone"); });
    assert_cmpstr(landed.page_id, GLib.CompareOperator.EQ, "a");
    assert_cmpint(history.size, GLib.CompareOperator.EQ, 2);
    assert_cmpstr(history.go(1).page_id, GLib.CompareOperator.EQ, "d");

    // Forward skips them too, and nothing usable means no move.
    var forward = new NavigationHistory();
    foreach (string id in new string[] { "a", "gone1", "c" }) forward.visit(page(id));
    forward.go(-1);
    forward.go(-1);
    assert_cmpstr(forward.go(1, (e) => { return e.page_id != "gone1"; }).page_id, GLib.CompareOperator.EQ, "c");
    assert_null(forward.go(1, (e) => { return false; }));
    assert_cmpstr(current_id(forward), GLib.CompareOperator.EQ, "c");
}

int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/navigation/back_forward", test_back_and_forward);
    GLib.Test.add_func("/navigation/visit_drops_forward", test_visit_drops_forward_pages);
    GLib.Test.add_func("/navigation/same_page", test_same_page_adds_nothing);
    GLib.Test.add_func("/navigation/cap", test_keeps_last_pages);
    GLib.Test.add_func("/navigation/skip_unusable", test_skips_unusable_pages);
    GLib.Test.add_func("/navigation/forget_images", test_forgets_far_images);
    return GLib.Test.run();
}
