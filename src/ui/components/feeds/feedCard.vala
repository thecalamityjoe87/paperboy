/*
 * Copyright (C) 2026  Isaac Joseph <calamityjoe87@gmail.com>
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

/**
 * A feed to follow, in the Discover Feeds dialog: its logo, name and how busy it
 * is, with its follower count or else what it's about. Clicking it shows its
 * latest headlines.
 */
public class FeedCard : Gtk.Box {
    public const int WIDTH = 190;
    public const int LOGO_SIZE = 68;

    public DiscoveredFeed feed { get; private set; }
    public Gtk.Picture logo { get; private set; }

    private Gtk.Button follow_button = new Gtk.Button();
    private Gtk.Box preview = new Gtk.Box(Gtk.Orientation.VERTICAL, 10);
    private bool preview_loaded = false;

    public signal void follow_requested();

    public FeedCard(DiscoveredFeed feed, bool followed) {
        Object(orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        this.feed = feed;
        add_css_class("card");
        add_css_class("feed-card");
        set_size_request(WIDTH, -1);

        append(build_summary());

        follow_button.set_margin_start(12);
        follow_button.set_margin_end(12);
        follow_button.set_margin_bottom(12);
        follow_button.clicked.connect(() => { follow_requested(); });
        append(follow_button);
        show_followed(followed);
    }

    private Gtk.Widget build_summary() {
        logo = new Gtk.Picture();
        logo.set_content_fit(Gtk.ContentFit.COVER);
        var logo_holder = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        logo_holder.add_css_class("circular-logo");
        logo_holder.set_overflow(Gtk.Overflow.HIDDEN);
        logo_holder.set_halign(Gtk.Align.CENTER);
        logo_holder.set_margin_bottom(8);
        logo_holder.append(logo);
        // The picture would otherwise grow to its image's own size.
        Paperboy.FixedSizeLayoutUtils.apply(logo_holder, LOGO_SIZE, LOGO_SIZE);

        var content = new Gtk.Box(Gtk.Orientation.VERTICAL, 2);
        content.append(logo_holder);
        var title = build_line(feed.title, "article-card-title");
        feed.bind_property("title", title, "label");
        content.append(title);
        content.append(build_line(feed.website, "article-card-time"));
        content.append(build_line(stats(), "article-card-time"));
        // Only Feedly's feeds come with a follower count.
        if (feed.followers < 1 && feed.description.length > 0) content.append(build_description());

        var summary = new Gtk.MenuButton();
        summary.set_child(content);
        summary.add_css_class("flat");
        summary.set_has_tooltip(true);
        summary.query_tooltip.connect((x, y, keyboard, tooltip) => {
            tooltip.set_text(feed.title + "\n" + _("Show latest headlines"));
            return true;
        });
        summary.set_popover(build_preview());
        return summary;
    }

    private static Gtk.Label build_line(string text, string css_class) {
        var label = new Gtk.Label(text);
        label.add_css_class(css_class);
        label.set_ellipsize(Pango.EllipsizeMode.END);
        // The card's width decides, not the text's.
        label.set_max_width_chars(1);
        label.set_hexpand(true);
        return label;
    }

    private Gtk.Label build_description() {
        var label = build_line(feed.description, "article-card-time");
        label.add_css_class("feed-card-description");
        label.set_wrap(true);
        label.set_wrap_mode(Pango.WrapMode.WORD_CHAR);
        label.set_lines(2);
        label.set_justify(Gtk.Justification.CENTER);
        label.set_yalign(0);
        label.set_margin_top(4);
        return label;
    }

    private string stats() {
        if (feed.followers < 1) return activity();
        string followers = ngettext("%s follower", "%s followers", feed.followers).printf(short_count(feed.followers));
        return _("%s · %s").printf(followers, activity());
    }

    // 1234 as "1.2K", to fit the card.
    public static string short_count(int count) {
        if (count < 1000) return count.to_string();
        if (count < 9950) return "%.1fK".printf(count / 1000.0);
        if (count < 999500) return "%.0fK".printf(count / 1000.0);
        return "%.1fM".printf(count / 1000000.0);
    }

    private string activity() {
        if (feed.is_inactive(GLib.get_real_time() / 1000000)) return _("No longer updated");
        if (feed.articles_per_week < 1) return _("Rarely updated");
        if (feed.articles_per_week < 14) {
            return ngettext("%d article a week", "%d articles a week", feed.articles_per_week).printf(feed.articles_per_week);
        }
        int per_day = (int) Math.round(feed.articles_per_week / 7.0);
        return ngettext("%d article a day", "%d articles a day", per_day).printf(per_day);
    }

    private Gtk.Popover build_preview() {
        preview.set_margin_start(6);
        preview.set_margin_end(6);
        preview.set_margin_top(6);
        preview.set_margin_bottom(6);
        preview.set_size_request(300, -1);
        if (feed.description.length > 0) preview.append(build_text(feed.description, 3, "dim-label"));

        var popover = new Gtk.Popover();
        popover.set_child(preview);
        popover.map.connect(load_preview);
        return popover;
    }

    private static Gtk.Label build_text(string text, int lines, string? css_class) {
        var label = new Gtk.Label(text);
        label.set_xalign(0);
        label.set_wrap(true);
        label.set_wrap_mode(Pango.WrapMode.WORD_CHAR);
        label.set_lines(lines);
        label.set_ellipsize(Pango.EllipsizeMode.END);
        label.set_max_width_chars(40);
        if (css_class != null) label.add_css_class(css_class);
        return label;
    }

    private void load_preview() {
        if (preview_loaded) return;
        preview_loaded = true;
        var spinner = SpinnerUtils.create();
        preview.append(spinner);
        FeedDiscoveryService.load_headlines(feed.url, (headlines) => {
            preview.remove(spinner);
            show_headlines(headlines);
        });
    }

    // Null when the feed didn't load.
    public void show_headlines(Gee.List<string>? headlines) {
        if (headlines == null || headlines.size == 0) {
            preview.append(build_text(headlines == null ? _("This feed couldn't be loaded.") : _("This feed has no articles."), 2, null));
            return;
        }
        preview.append(build_text(_("Latest headlines"), 1, "heading"));
        foreach (string headline in headlines) preview.append(build_text(headline, 2, null));
    }

    public void show_busy() {
        follow_button.set_sensitive(false);
        follow_button.set_child(SpinnerUtils.create());
    }

    public void show_followed(bool followed) {
        follow_button.set_label(followed ? _("Following") : _("Follow"));
        follow_button.set_sensitive(!followed);
    }

    public void show_failed() {
        follow_button.set_label(_("Couldn't Load Feed"));
        follow_button.set_sensitive(false);
    }
}
