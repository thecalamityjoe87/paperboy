/*
 * Copyright (C) 2025  Isaac Joseph <calamityjoe87@gmail.com>
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

using Gtk;
using GLib;

// What's inside an ArticlePagerButton: a circle with an arrow, growing in both
// directions as it opens to uncover the details beside the arrow.
public class ArticlePagerBody : Gtk.Widget {
    public const int CIRCLE = 52;
    private const int OPEN_PADDING = 10;

    private Gtk.Widget arrow;
    private Gtk.Widget details;
    private bool arrow_at_end;
    private double _openness = 0;

    // 0 is the circle, 1 fully open.
    public double openness {
        get { return _openness; }
        set {
            _openness = value;
            details.set_opacity(value);
            queue_resize();
        }
    }

    public ArticlePagerBody(Gtk.Widget arrow, Gtk.Widget details, bool arrow_at_end) {
        this.arrow = arrow;
        this.details = details;
        this.arrow_at_end = arrow_at_end;
        arrow.set_parent(this);
        details.set_parent(this);
        openness = 0;
    }

    private void measure_details(out int width, out int height) {
        details.measure(Gtk.Orientation.HORIZONTAL, -1, null, out width, null, null);
        details.measure(Gtk.Orientation.VERTICAL, width, null, out height, null, null);
    }

    protected override Gtk.SizeRequestMode get_request_mode() {
        return Gtk.SizeRequestMode.CONSTANT_SIZE;
    }

    protected override void measure(Gtk.Orientation orientation, int for_size, out int minimum, out int natural, out int minimum_baseline, out int natural_baseline) {
        int width, height;
        measure_details(out width, out height);
        int open = orientation == Gtk.Orientation.HORIZONTAL ? CIRCLE + width : int.max(CIRCLE, height + 2 * OPEN_PADDING);
        minimum = natural = CIRCLE + (int) Math.round((open - CIRCLE) * _openness);
        minimum_baseline = natural_baseline = -1;
    }

    // Everything keeps its size and its place beside the arrow; the button cuts off what doesn't fit yet.
    protected override void size_allocate(int width, int height, int baseline) {
        int details_width, details_height;
        measure_details(out details_width, out details_height);
        arrow.allocate_size({ arrow_at_end ? width - CIRCLE : 0, (height - CIRCLE) / 2, CIRCLE, CIRCLE }, -1);
        details.allocate_size({ arrow_at_end ? width - CIRCLE - details_width : CIRCLE, (height - details_height) / 2, details_width, details_height }, -1);
    }

    protected override void dispose() {
        if (arrow != null) arrow.unparent();
        if (details != null) details.unparent();
        arrow = null;
        details = null;
        base.dispose();
    }
}

// The reader's Previous or Next, at the left or right edge of the sheet: a round
// arrow like the app's others (see ScrollNavButtons), hidden until the pointer is
// near that edge. Pointing at it opens it out to show the picture, headline,
// source and age of the article it opens.
public class ArticlePagerButton : Gtk.Button {
    private const int THUMB_WIDTH = 76;
    private const int THUMB_HEIGHT = 56;
    private const int TITLE_CHARS = 30;
    // Clear of the scrollbar on the right, and the same on the left.
    private const int EDGE_MARGIN = 28;
    // How near the edge brings the arrow out.
    private const int EDGE_ZONE = 130;
    private const uint OPEN_MS = 220;

    private string caption;
    private ArticlePagerBody body;
    private Adw.TimedAnimation? opening = null;
    private Gtk.Label caption_label;
    private Gtk.Label title_label;
    private Gtk.Box thumb;
    // What's shown now, so cards arriving on the page don't redraw it for nothing.
    private string? shown_url = null;
    private bool near_edge = false;
    // On the button, which reaches past the edge zone once open.
    private bool hovered = false;

    public ArticlePagerButton(string caption, bool is_next) {
        this.caption = caption;
        add_css_class("article-pager-button");
        set_can_focus(false);
        // Cuts the details off at the round edge while it opens.
        set_overflow(Gtk.Overflow.HIDDEN);
        set_direction(Gtk.TextDirection.LTR);
        set_margin_start(EDGE_MARGIN);
        set_margin_end(EDGE_MARGIN);
        set_visible(false);
        set_valign(Gtk.Align.CENTER);
        // Physical sides, as in ScrollNavButtons: the Left key is always Previous.
        // This button is always left-to-right, so START is the left in every language.
        set_halign(is_next ? Gtk.Align.END : Gtk.Align.START);

        caption_label = build_label("caption");
        caption_label.set_max_width_chars(TITLE_CHARS);
        title_label = build_label("heading");
        title_label.set_wrap(true);
        title_label.set_wrap_mode(Pango.WrapMode.WORD_CHAR);
        title_label.set_lines(2);
        // Always this wide, so the preview doesn't resize from one article to the next.
        title_label.set_width_chars(TITLE_CHARS);
        title_label.set_max_width_chars(TITLE_CHARS);

        var text = new Gtk.Box(Gtk.Orientation.VERTICAL, 2);
        text.set_valign(Gtk.Align.CENTER);
        text.append(caption_label);
        text.append(title_label);

        thumb = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        thumb.add_css_class("article-pager-thumb");
        thumb.set_overflow(Gtk.Overflow.HIDDEN);
        thumb.set_valign(Gtk.Align.CENTER);
        thumb.set_visible(false);
        Paperboy.FixedSizeLayoutUtils.apply(thumb, THUMB_WIDTH, THUMB_HEIGHT);

        var details = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 12);
        // The same height with or without a picture.
        details.set_size_request(-1, THUMB_HEIGHT);
        // The far end is rounded, so the content keeps clear of it.
        if (is_next) details.set_margin_start(18); else details.set_margin_end(22);
        details.append(thumb);
        details.append(text);

        var arrow = new Gtk.Label(is_next ? _("→") : _("←"));
        arrow.add_css_class("article-pager-arrow");
        body = new ArticlePagerBody(arrow, details, is_next);
        set_child(body);

        unowned ArticlePagerButton self_ref = this;
        var hover = new Gtk.EventControllerMotion();
        hover.enter.connect((x, y) => { self_ref.set_hovered(true); });
        hover.leave.connect(() => { self_ref.set_hovered(false); });
        add_controller(hover);
        update_shown();
    }

    // Shows each arrow while the pointer is near its edge of `area`.
    public static void watch_edges(Gtk.Widget area, ArticlePagerButton previous, ArticlePagerButton next) {
        unowned Gtk.Widget area_ref = area;
        unowned ArticlePagerButton left = previous;
        unowned ArticlePagerButton right = next;

        var motion = new Gtk.EventControllerMotion();
        // Before the web page, which keeps the pointer's movements to itself.
        motion.set_propagation_phase(Gtk.PropagationPhase.CAPTURE);
        motion.enter.connect((x, y) => { point_at(area_ref, left, right, x); });
        motion.motion.connect((x, y) => { point_at(area_ref, left, right, x); });
        motion.leave.connect(() => {
            left.set_near_edge(false);
            right.set_near_edge(false);
        });
        area.add_controller(motion);

        // With no pointer, a tap near the edge brings the arrow out and one elsewhere puts it away.
        var tap = new Gtk.GestureClick();
        tap.set_touch_only(true);
        tap.set_propagation_phase(Gtk.PropagationPhase.CAPTURE);
        tap.pressed.connect((n_press, x, y) => { point_at(area_ref, left, right, x); });
        area.add_controller(tap);
    }

    private static void point_at(Gtk.Widget area, ArticlePagerButton left, ArticlePagerButton right, double x) {
        left.set_near_edge(x < EDGE_ZONE);
        right.set_near_edge(x > area.get_width() - EDGE_ZONE);
    }

    private void set_near_edge(bool near) {
        if (near == near_edge) return;
        near_edge = near;
        update_shown();
    }

    private void set_hovered(bool over) {
        if (over == hovered) return;
        hovered = over;
        if (over) add_css_class("open"); else remove_css_class("open");
        // From wherever it is now, if it was still opening or closing.
        if (opening != null) opening.pause();
        unowned ArticlePagerBody body_ref = body;
        var target = new Adw.CallbackAnimationTarget((value) => { body_ref.openness = value; });
        opening = new Adw.TimedAnimation(this, body.openness, over ? 1 : 0, OPEN_MS, target);
        opening.set_easing(Adw.Easing.EASE_OUT_CUBIC);
        opening.play();
        update_shown();
    }

    private void update_shown() {
        bool shown = near_edge || hovered;
        if (shown) add_css_class("active"); else remove_css_class("active");
        // Hidden, it must not catch a tap meant for the article.
        set_can_target(shown);
    }

    private static Gtk.Label build_label(string css_class) {
        var label = new Gtk.Label(null);
        label.add_css_class(css_class);
        label.set_ellipsize(Pango.EllipsizeMode.END);
        label.set_xalign(0);
        return label;
    }

    // Null hides the button: there's no article that way.
    public void show_article(ArticleItem? article, ImageManager? images) {
        set_visible(article != null);
        // Hidden under the pointer, it may never hear the pointer leave.
        if (article == null) set_hovered(false);
        string? url = article != null ? article.url : null;
        if (url == shown_url) return;
        shown_url = url;

        // A new picture each time: a late load for the last article can't land on this one.
        var old_picture = thumb.get_first_child();
        if (old_picture != null) thumb.remove(old_picture);
        thumb.set_visible(false);
        if (article == null) return;

        title_label.set_text(article.title);
        caption_label.set_text(describe(article));
        update_property_value({ Gtk.AccessibleProperty.LABEL }, { caption + ": " + article.title });

        if (images == null || !UrlUtils.is_http_url(article.thumbnail_url)) return;
        var picture = new Gtk.Picture();
        picture.set_content_fit(Gtk.ContentFit.COVER);
        picture.set_can_shrink(true);
        thumb.append(picture);
        thumb.set_visible(true);
        images.load_image_async(picture, article.thumbnail_url, THUMB_WIDTH, THUMB_HEIGHT, true);
    }

    // "Next Article · BBC News · 2h ago", leaving out what isn't known.
    private string describe(ArticleItem article) {
        string text = caption;
        string source = SourceLabel.name_of(article.source_name);
        if (source.length > 0) text += " · " + source;
        string age = DateUtils.time_ago(article.published);
        if (age.length > 0) text += " · " + age;
        return text;
    }
}
