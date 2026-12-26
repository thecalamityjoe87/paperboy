/* Tests for the reader view's text extraction, on small made-up pages. */

const string WORDS = "The council met again on Tuesday to talk about the new bridge and what it would cost the town over ten years. ";

string paragraphs(int count) {
    var html = new StringBuilder();
    for (int i = 0; i < count; i++) html.append("<p>Part %d. %s%s</p>".printf(i, WORDS, WORDS));
    return html.str;
}

string page(string body) {
    return "<html><head><title>Bridge</title><meta property=\"og:title\" content=\"Bridge\"></head><body>" + body + "</body></html>";
}

string text_of(ExtractedArticle article) {
    var text = new StringBuilder();
    foreach (var block in article.blocks) {
        if (block.text != null) text.append(block.text + "\n");
    }
    return text.str;
}

ExtractedArticle extract(string body, string url = "https://news.example/bridge") {
    return ArticleExtractorService.parse_html(page(body), url);
}

void test_plain_article() {
    string text = text_of(extract("<article>" + paragraphs(5) + "</article>"));
    for (int i = 0; i < 5; i++) assert_true(text.contains("Part %d.".printf(i)));
}

// The wrapper's class name says "sidebar", but it holds the whole article.
void test_misleading_wrapper_name() {
    string text = text_of(extract("<div class=\"layout layout--sidebar\"><div class=\"story\">" + paragraphs(5) + "</div></div>"));
    assert_true(text.contains("Part 0."));
    assert_true(text.contains("Part 4."));
}

// The relaxed second try must not make an article out of the comments.
void test_comments_stay_out() {
    string text = text_of(extract("<p>Short news.</p><div class=\"comments\">" + paragraphs(5) + "</div>"));
    assert_false(text.contains("Part 0."));
}

void test_new_blocks_only() {
    var first = extract("<article>" + paragraphs(3) + "</article>").blocks;
    var second = extract("<article>" + paragraphs(5) + "</article>").blocks;
    int before = first.size;
    ArticleExtractorService.append_new_blocks(first, second);
    assert_cmpint(first.size, GLib.CompareOperator.EQ, before + 2);
}

int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/article-extractor/plain", test_plain_article);
    GLib.Test.add_func("/article-extractor/misleading-wrapper", test_misleading_wrapper_name);
    GLib.Test.add_func("/article-extractor/comments", test_comments_stay_out);
    GLib.Test.add_func("/article-extractor/new-blocks", test_new_blocks_only);
    return GLib.Test.run();
}
