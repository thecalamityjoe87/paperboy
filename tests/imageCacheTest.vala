/* Tests for the image caching layer ImageManager sits on: LruCache
 * (eviction, byte budget, callbacks) and ImageCache (pixbuf/texture
 * coherence, cover-crop). Pins current behavior ahead of the
 * imageManager.vala refactor. Headless - no display needed. */

Gdk.Pixbuf solid(int w, int h, int64 rgba) {
    var pb = new Gdk.Pixbuf(Gdk.Colorspace.RGB, true, 8, w, h);
    pb.fill((uint32) rgba);
    return pb;
}

uint8 alpha_at(Gdk.Pixbuf pb, int x, int y) {
    unowned uint8[] px = pb.get_pixels_with_length();
    return px[y * pb.rowstride + x * pb.n_channels + 3];
}

// --- LruCache ---------------------------------------------------------

void test_lru_evicts_least_recently_used() {
    var c = new LruCache<string, string>(2);
    c.set("a", "1");
    c.set("b", "2");
    c.get("a");          // a is now most recent
    c.set("c", "3");     // evicts b
    assert_nonnull(c.get("a"));
    assert_null(c.get("b"));
    assert_nonnull(c.get("c"));
    assert_cmpint(c.size(), GLib.CompareOperator.EQ, 2);
}

void test_lru_update_existing_keeps_size() {
    var c = new LruCache<string, string>(2);
    c.set("a", "1");
    c.set("a", "2");
    assert_cmpint(c.size(), GLib.CompareOperator.EQ, 1);
    assert_cmpstr(c.get("a"), GLib.CompareOperator.EQ, "2");
}

void test_lru_eviction_callback_fires() {
    var c = new LruCache<string, string>(1);
    var evicted = new Gee.ArrayList<string>();
    c.set_eviction_callback((k, v) => { evicted.add(k); });

    c.set("a", "1");
    c.set("b", "2");     // capacity eviction
    assert_true(evicted.size == 1 && evicted[0] == "a");

    assert_true(c.remove("b"));
    assert_true(evicted.size == 2 && evicted[1] == "b");
    assert_false(c.remove("missing"));

    c.set("c", "3");
    c.clear();
    assert_true(evicted.size == 3 && evicted[2] == "c");
    assert_cmpint(c.size(), GLib.CompareOperator.EQ, 0);
}

void test_lru_byte_budget() {
    var c = new LruCache<string, string>(100);
    c.set_byte_budget(10, (k, v) => { return (int64) v.length; });
    c.set("a", "xxxx");      // 4
    c.set("b", "xxxx");      // 8
    c.set("c", "xxxx");      // 12 > 10: evicts a
    assert_null(c.get("a"));
    assert_nonnull(c.get("b"));

    // Shrinking an existing entry must credit its old size back, so
    // this fits without evicting anything.
    c.set("b", "x");         // 5
    c.set("d", "xxxx");      // 9
    assert_nonnull(c.get("b"));
    assert_nonnull(c.get("c"));
    assert_nonnull(c.get("d"));
}

void test_lru_set_capacity_trims_and_defaults() {
    var c = new LruCache<string, string>(4);
    c.set("a", "1"); c.set("b", "2"); c.set("c", "3");
    c.set_capacity(1);
    assert_cmpint(c.size(), GLib.CompareOperator.EQ, 1);
    assert_nonnull(c.get("c"));

    c.set_capacity(0);       // ignored
    assert_cmpint(c.get_capacity(), GLib.CompareOperator.EQ, 1);
    assert_cmpint(new LruCache<string, string>(0).get_capacity(), GLib.CompareOperator.EQ, 128);
}

void test_lru_keys_in_lru_order() {
    var c = new LruCache<string, string>(4);
    c.set("a", "1"); c.set("b", "2"); c.set("c", "3");
    c.get("a");
    var keys = c.keys();
    assert_cmpstr(string.joinv(",", keys.to_array()), GLib.CompareOperator.EQ, "b,c,a");
}

// --- ImageCache -------------------------------------------------------

void test_cache_set_invalidates_texture() {
    var cache = new ImageCache(8);
    cache.set("k", solid(4, 4, 0xff0000ff));
    var t1 = cache.get_texture("k");
    assert_nonnull(t1);
    assert_true(cache.get_texture("k") == t1);   // reused, not re-uploaded

    cache.set("k", solid(8, 8, 0x00ff00ff));
    var t2 = cache.get_texture("k");
    assert_true(t2 != t1);
    assert_cmpint(t2.get_width(), GLib.CompareOperator.EQ, 8);
}

void test_cache_eviction_drops_texture() {
    var cache = new ImageCache(1);
    cache.set("a", solid(4, 4, 0xff0000ff));
    assert_nonnull(cache.get_texture("a"));
    cache.set("b", solid(4, 4, 0xff0000ff));     // evicts a's pixbuf
    assert_null(cache.get("a"));
    assert_null(cache.get_texture("a"));
}

void test_cache_get_texture_missing_key() {
    assert_null(new ImageCache(4).get_texture("nope"));
}

void test_crop_produces_exact_size_and_caches() {
    var cache = new ImageCache(8);
    var src = solid(400, 100, 0x336699ff);
    var result = cache.get_or_scale_and_crop_pixbuf("k", src, 120, 90);
    assert_nonnull(result);
    assert_cmpint(result.width, GLib.CompareOperator.EQ, 120);
    assert_cmpint(result.height, GLib.CompareOperator.EQ, 90);

    // Second call is a cache hit: returns the stored result even if a
    // different source is passed.
    var again = cache.get_or_scale_and_crop_pixbuf("k", solid(10, 10, 0), 120, 90);
    assert_true(again == result);
}

void test_crop_center_keeps_middle() {
    // 300x100: left third red, middle green, right third blue. Cropping
    // to a square keeps the middle third, so the center is green and the
    // red/blue thirds are cut off entirely.
    var src = solid(300, 100, 0x00ff00ff);
    solid(100, 100, 0xff0000ff).copy_area(0, 0, 100, 100, src, 0, 0);
    solid(100, 100, 0x0000ffff).copy_area(0, 0, 100, 100, src, 200, 0);

    var result = new ImageCache(4).get_or_scale_and_crop_pixbuf("k", src, 50, 50);
    unowned uint8[] px = result.get_pixels_with_length();
    int mid = 25 * result.rowstride + 25 * result.n_channels;
    assert_cmpuint(px[mid], GLib.CompareOperator.LT, 32);       // R
    assert_cmpuint(px[mid + 1], GLib.CompareOperator.GT, 220);  // G
    assert_cmpuint(px[mid + 2], GLib.CompareOperator.LT, 32);   // B
}

void test_crop_edges_fully_opaque() {
    // A cover crop must fill the whole target. Truncating the scaled
    // size can leave it a pixel short, painting a transparent strip
    // along one edge.
    int[,] cases = {
        // src_w, src_h, dst_w, dst_h
        { 3, 3, 10, 10 },
        { 600, 400, 1000, 500 },
        { 7, 13, 100, 100 },
        { 1920, 1080, 333, 187 },
        { 640, 427, 1200, 675 },
    };
    for (int i = 0; i < cases.length[0]; i++) {
        var src = solid(cases[i, 0], cases[i, 1], 0x808080ff);
        int w = cases[i, 2], h = cases[i, 3];
        var result = new ImageCache(4).get_or_scale_and_crop_pixbuf("k", src, w, h);
        foreach (int x in new int[] { 0, w - 1 }) {
            foreach (int y in new int[] { 0, h / 2, h - 1 }) {
                if (alpha_at(result, x, y) != 255) {
                    GLib.Test.message("%dx%d -> %dx%d: alpha %u at (%d,%d)",
                        cases[i, 0], cases[i, 1], w, h, alpha_at(result, x, y), x, y);
                    GLib.Test.fail();
                }
            }
        }
        foreach (int y in new int[] { 0, h - 1 }) {
            if (alpha_at(result, w / 2, y) != 255) {
                GLib.Test.message("%dx%d -> %dx%d: alpha %u at (%d,%d)",
                    cases[i, 0], cases[i, 1], w, h, alpha_at(result, w / 2, y), w / 2, y);
                GLib.Test.fail();
            }
        }
    }
}

void test_load_file_missing_returns_null() {
    var cache = new ImageCache(4);
    assert_null(cache.get_or_load_file("k", "/nonexistent/x.png", 0, 0));
    assert_cmpint(cache.size(), GLib.CompareOperator.EQ, 0);
}

void test_load_file_roundtrip() throws GLib.Error {
    string dir = GLib.DirUtils.make_tmp("paperboy-test-XXXXXX");
    string path = GLib.Path.build_filename(dir, "img.png");
    solid(40, 20, 0xff0000ff).savev(path, "png", null, null);

    var cache = new ImageCache(4);
    var full = cache.get_or_load_file("full", path, 0, 0);
    assert_cmpint(full.width, GLib.CompareOperator.EQ, 40);
    var scaled = cache.get_or_load_file("scaled", path, 20, 20);   // keeps aspect
    assert_cmpint(scaled.width, GLib.CompareOperator.EQ, 20);
    assert_cmpint(scaled.height, GLib.CompareOperator.EQ, 10);
    assert_true(cache.get("full") == full);

    GLib.FileUtils.remove(path);
    GLib.DirUtils.remove(dir);
}

// --- ImageManager static helpers --------------------------------------

void test_preview_cache_key_format() {
    assert_cmpstr(ImageManager.make_preview_cache_key("https://x/a.jpg", 300, 200),
        GLib.CompareOperator.EQ, "https://x/a.jpg@300x200");
}

void test_upgraded_dimension() {
    assert_cmpint(ImageManager.upgraded_dimension(300), GLib.CompareOperator.EQ, 600);     // doubles
    assert_cmpint(ImageManager.upgraded_dimension(1000), GLib.CompareOperator.EQ, 1600);   // capped
    assert_cmpint(ImageManager.upgraded_dimension(1600), GLib.CompareOperator.EQ, 1600);
    // Already past the cap (e.g. a 6x hero): never shrink.
    assert_cmpint(ImageManager.upgraded_dimension(2400), GLib.CompareOperator.EQ, 2400);
}

void test_cache_key_format() {
    assert_cmpstr(ImageManager.make_cache_key("https://x/a.jpg", 120, 90),
        GLib.CompareOperator.EQ, "pixbuf::url:https://x/a.jpg::120x90");
}

void test_download_url_for() {
    // Guardian CDN: any width is rewritten to 1000px (it 403s above that).
    assert_cmpstr(ImageManager.download_url_for("https://i.guim.co.uk/img/media/abc/0_0_3000_1800/master/3000.jpg"),
        GLib.CompareOperator.EQ, "https://i.guim.co.uk/img/media/abc/0_0_3000_1800/master/3000.jpg");   // other host: untouched
    assert_cmpstr(ImageManager.download_url_for("https://media.guim.co.uk/abc/0_0_3000_1800/2000.JPG"),
        GLib.CompareOperator.EQ, "https://media.guim.co.uk/abc/0_0_3000_1800/1000.JPG");
    assert_cmpstr(ImageManager.download_url_for("https://media.guim.co.uk/abc/500.png"),
        GLib.CompareOperator.EQ, "https://media.guim.co.uk/abc/1000.png");
    // No trailing /<width>.<ext>: unchanged.
    assert_cmpstr(ImageManager.download_url_for("https://media.guim.co.uk/abc/photo.webp"),
        GLib.CompareOperator.EQ, "https://media.guim.co.uk/abc/photo.webp");
    assert_cmpstr(ImageManager.download_url_for("https://example.com/2000.jpg"),
        GLib.CompareOperator.EQ, "https://example.com/2000.jpg");
}

// --- DownloadWaiters --------------------------------------------------

// Reloading a page while its pictures download: the first visit's download comes in
// when only the new visit's cards are waiting. It used to be thrown away along with
// them, so they stayed blank.
void test_waiters_survive_a_reload() {
    const string URL = "https://x.example/a.jpg";
    var waiters = new DownloadWaiters();
    var new_card = new GLib.Object();
    assert_true(waiters.add(URL, new GLib.Object(), 1));
    waiters.remove(URL);                             // the page is cleared to be rebuilt
    assert_true(waiters.add(URL, new_card, 2));

    assert_true(waiters.wanted_by(URL, 2));
    assert_cmpint(waiters.pictures_for(URL).size, GLib.CompareOperator.EQ, 1);
    assert_true(waiters.pictures_for(URL)[0] == new_card);
}

void test_waiters_from_a_left_page_are_not_wanted() {
    var waiters = new DownloadWaiters();
    waiters.add("https://x.example/a.jpg", new GLib.Object(), 1);
    assert_false(waiters.wanted_by("https://x.example/a.jpg", 2));
    assert_false(waiters.wanted_by("https://x.example/other.jpg", 1));
}

void test_waiters_share_one_download() {
    var waiters = new DownloadWaiters();
    assert_true(waiters.add("a", new GLib.Object(), 1));
    // A page that asks for it while it's still on its way needs no second download.
    assert_false(waiters.add("a", new GLib.Object(), 2));
    assert_true(waiters.wanted_by("a", 2));
    assert_cmpint(waiters.pictures_for("a").size, GLib.CompareOperator.EQ, 2);
    assert_cmpint(waiters.size, GLib.CompareOperator.EQ, 1);
    waiters.remove("a");
    assert_cmpint(waiters.pictures_for("a").size, GLib.CompareOperator.EQ, 0);
}

// --- MetaCache --------------------------------------------------------

// Saved images are found again whether or not the address ends in an extension
void test_meta_cache_finds_saved_images() {
    var cache = MetaCache.get_instance();
    string[,] cases = {
        { "https://a.example/cover.jpg", "image/jpeg" },
        { "https://a.example/cover", "image/jpeg" },
        { "https://a.example/photo.jpg", "image/png" }
    };
    for (int i = 0; i < cases.length[0]; i++) {
        assert_null(cache.get_cached_path(cases[i, 0]));
        cache.write_cache(cases[i, 0], { 1, 2, 3 }, null, null, cases[i, 1]);
        string? path = cache.get_cached_path(cases[i, 0]);
        assert_nonnull(path);
        GLib.FileUtils.remove(path);
    }
}

// --- PixbufUtils decoding ---------------------------------------------

// A real JPEG with a segment put in right after its start marker.
uint8[] jpeg_with_segment(uint8 marker, uint8[] payload) {
    uint8[] jpeg = {};
    try {
        solid(8, 8, 0xff0000ff).save_to_buffer(out jpeg, "jpeg");
    } catch (GLib.Error e) {
        GLib.error("can't make a JPEG: %s", e.message);
    }
    var out_bytes = new GLib.ByteArray();
    out_bytes.append(jpeg[0:2]);
    int length = payload.length + 2;
    uint8[] header = { 0xFF, marker, (uint8) (length >> 8), (uint8) (length & 0xFF) };
    out_bytes.append(header);
    out_bytes.append(payload);
    out_bytes.append(jpeg[2:jpeg.length]);
    return out_bytes.steal();
}

bool contains(uint8[] haystack, string needle) {
    for (int i = 0; i + needle.length <= haystack.length; i++) {
        if (GLib.Memory.cmp(&haystack[i], needle.data, needle.length) == 0) return true;
    }
    return false;
}

// "Exif\0\0", then a TIFF header pointing far past the end.
uint8[] broken_exif() {
    return { 'E', 'x', 'i', 'f', 0, 0, 'M', 'M', 0, 42, 0x7F, 0xFF, 0xFF, 0xFF };
}

// Glycin's EXIF reader aborted the app on a real cover; decoding must never see one.
void test_without_exif_drops_only_exif() {
    var exif = broken_exif();
    var with_exif = jpeg_with_segment(0xE1, exif);
    var stripped = PixbufUtils.without_exif(with_exif);
    assert_cmpint(stripped.length, GLib.CompareOperator.EQ, with_exif.length - exif.length - 4);
    assert_false(contains(stripped, "Exif"));

    // XMP shares the APP1 marker and stays.
    var with_xmp = jpeg_with_segment(0xE1, "http://ns.adobe.com/xap/1.0/ <x/>".data);
    assert_cmpint(PixbufUtils.without_exif(with_xmp).length, GLib.CompareOperator.EQ, with_xmp.length);

    // Not a JPEG: as it is.
    uint8[] png = { 0x89, 'P', 'N', 'G', 1, 2, 3 };
    assert_cmpint(PixbufUtils.without_exif(png).length, GLib.CompareOperator.EQ, png.length);
}

void test_decode_survives_broken_exif() {
    try {
        var pb = PixbufUtils.decode(jpeg_with_segment(0xE1, broken_exif()));
        assert_cmpint(pb.get_width(), GLib.CompareOperator.EQ, 8);
    } catch (GLib.Error e) {
        GLib.error("decode failed: %s", e.message);
    }
}

// Same sizes as Gdk.Pixbuf.from_file_at_scale(), which it replaced.
void test_decode_scales_like_at_scale() {
    uint8[] png = {};
    try {
        solid(200, 100, 0x00ff00ff).save_to_buffer(out png, "png");
        var free_height = PixbufUtils.decode(png, 50, -1);
        assert_cmpint(free_height.get_width(), GLib.CompareOperator.EQ, 50);
        assert_cmpint(free_height.get_height(), GLib.CompareOperator.EQ, 25);
        var fit = PixbufUtils.decode(png, 40, 40);
        assert_cmpint(fit.get_width(), GLib.CompareOperator.EQ, 40);
        assert_cmpint(fit.get_height(), GLib.CompareOperator.EQ, 20);
        var exact = PixbufUtils.decode(png, 30, 30, false);
        assert_cmpint(exact.get_width(), GLib.CompareOperator.EQ, 30);
        assert_cmpint(exact.get_height(), GLib.CompareOperator.EQ, 30);
        var own = PixbufUtils.decode(png);
        assert_cmpint(own.get_width(), GLib.CompareOperator.EQ, 200);
    } catch (GLib.Error e) {
        GLib.error("decode failed: %s", e.message);
    }
}

int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/lru/evicts_lru", test_lru_evicts_least_recently_used);
    GLib.Test.add_func("/lru/update_existing", test_lru_update_existing_keeps_size);
    GLib.Test.add_func("/lru/eviction_callback", test_lru_eviction_callback_fires);
    GLib.Test.add_func("/lru/byte_budget", test_lru_byte_budget);
    GLib.Test.add_func("/lru/set_capacity", test_lru_set_capacity_trims_and_defaults);
    GLib.Test.add_func("/lru/keys_order", test_lru_keys_in_lru_order);
    GLib.Test.add_func("/image_cache/set_invalidates_texture", test_cache_set_invalidates_texture);
    GLib.Test.add_func("/image_cache/eviction_drops_texture", test_cache_eviction_drops_texture);
    GLib.Test.add_func("/image_cache/texture_missing", test_cache_get_texture_missing_key);
    GLib.Test.add_func("/image_cache/crop_size_and_cache", test_crop_produces_exact_size_and_caches);
    GLib.Test.add_func("/image_cache/crop_center", test_crop_center_keeps_middle);
    GLib.Test.add_func("/image_cache/crop_edges_opaque", test_crop_edges_fully_opaque);
    GLib.Test.add_func("/image_cache/load_missing", test_load_file_missing_returns_null);
    GLib.Test.add_func("/image_cache/load_roundtrip", () => {
        try { test_load_file_roundtrip(); } catch (GLib.Error e) { error(e.message); }
    });
    GLib.Test.add_func("/image_manager/preview_cache_key", test_preview_cache_key_format);
    GLib.Test.add_func("/image_manager/upgraded_dimension", test_upgraded_dimension);
    GLib.Test.add_func("/image_manager/cache_key", test_cache_key_format);
    GLib.Test.add_func("/image_manager/download_url_for", test_download_url_for);
    GLib.Test.add_func("/image_manager/waiters_survive_reload", test_waiters_survive_a_reload);
    GLib.Test.add_func("/image_manager/waiters_from_left_page", test_waiters_from_a_left_page_are_not_wanted);
    GLib.Test.add_func("/image_manager/waiters_share_download", test_waiters_share_one_download);
    GLib.Test.add_func("/meta_cache/finds_saved_images", test_meta_cache_finds_saved_images);
    GLib.Test.add_func("/pixbuf_utils/without_exif", test_without_exif_drops_only_exif);
    GLib.Test.add_func("/pixbuf_utils/decode_survives_broken_exif", test_decode_survives_broken_exif);
    GLib.Test.add_func("/pixbuf_utils/decode_scales", test_decode_scales_like_at_scale);
    return GLib.Test.run();
}
