/* Tests for the pure string helpers in src/utils/text. */

void test_title_sort_key_drops_leading_article() {
    assert_cmpstr(SortUtils.title_sort_key("The Verge"), GLib.CompareOperator.EQ, "verge");
    assert_cmpstr(SortUtils.title_sort_key("  Theatre Weekly "), GLib.CompareOperator.EQ, "theatre weekly");
    // A title that is only the article keeps it rather than becoming empty.
    assert_cmpstr(SortUtils.title_sort_key("The "), GLib.CompareOperator.EQ, "the");
}

void test_compare_titles_ignores_article() {
    assert_true(SortUtils.compare_titles("The Atlantic", "BBC") < 0);
    assert_true(SortUtils.compare_titles("bbc", "BBC") == 0);
}

void test_truncate_snippet_ascii() {
    assert_cmpstr(stripHtmlUtils.truncate_snippet("short", 10), GLib.CompareOperator.EQ, "short");
    assert_cmpstr(stripHtmlUtils.truncate_snippet("abcdefghij", 5), GLib.CompareOperator.EQ, "abcd…");
}

// The limit is in bytes, but a character is never cut in half.
void test_truncate_snippet_multibyte() {
    assert_cmpstr(stripHtmlUtils.truncate_snippet("日本語", 9), GLib.CompareOperator.EQ, "日本語");
    foreach (int limit in new int[] { 5, 6, 7 }) {
        string cut = stripHtmlUtils.truncate_snippet("日本語", limit);
        assert_true(cut.validate());
        assert_cmpstr(cut, GLib.CompareOperator.EQ, limit == 7 ? "日本…" : "日…");
    }
}

void test_page_description() {
    assert_cmpstr(stripHtmlUtils.page_description("<meta name=description content=\"One &amp; two\"><p>Menu</p>"), GLib.CompareOperator.EQ, "One & two");
    assert_cmpstr(stripHtmlUtils.page_description("<meta property=\"og:description\" content=\"\"><meta name=\"twitter:description\" content=\"Two\">"),
        GLib.CompareOperator.EQ, "Two");
    // Snippets fall back to the first paragraph, but a page's description doesn't.
    assert_cmpstr(stripHtmlUtils.page_description("<p>Menu</p>"), GLib.CompareOperator.EQ, "");
    assert_cmpstr(stripHtmlUtils.extract_snippet_from_html("<p>First</p>"), GLib.CompareOperator.EQ, "First");
    assert_cmpstr(stripHtmlUtils.extract_snippet_from_html("<meta name=\"description\" content=\"One\"><p>First</p>"), GLib.CompareOperator.EQ, "One");
}

int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/text/sort/title_sort_key", test_title_sort_key_drops_leading_article);
    GLib.Test.add_func("/text/sort/compare_titles", test_compare_titles_ignores_article);
    GLib.Test.add_func("/text/snippet/truncate_ascii", test_truncate_snippet_ascii);
    GLib.Test.add_func("/text/snippet/truncate_multibyte", test_truncate_snippet_multibyte);
    GLib.Test.add_func("/text/snippet/page_description", test_page_description);
    return GLib.Test.run();
}
