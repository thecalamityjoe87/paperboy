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
 * Finds new feeds to follow: topics floating about to pick from, and shelves of
 * Paperboy's own suggestions by category, laid out like Discover Podcasts.
 * Picking a topic or searching shows a grid of results from Feedly instead.
 */
public class DiscoverFeedsDialog : GLib.Object {
    private struct Shelf {
        string category;
        string query;
    }

    private const string WORLD = "world";

    // Paperboy's own categories (and one for other countries), and the topic that fits each in its list of feeds.
    private const Shelf[] SHELVES = {
        { "general", "#news" },
        { WORLD, "#world" },
        { "technology", "#tech" },
        { "business", "#business" },
        { "markets", "#finance" },
        { "science", "#science" },
        { "health", "#health" },
        { "sports", "#sports" },
        { "entertainment", "#entertainment" },
        { "politics", "#politics" },
        { "lifestyle", "#lifestyle" }
    };
    private const int TOPICS_WIDTH = 782;
    private const int SHELF_FEEDS = 16;
    private const int SHELF_SPACING = 24;
    // On the title, the shelves and their separators, so they all line up.
    private const int SIDE_PADDING = 16;
    private const int TITLE_ICON_SIZE = 28;
    // What CategorySection leaves under its cards for their shadow.
    private const int CARD_SHADOW_ROOM = 8;
    private const int SEARCH_FEEDS = 40;

    private static DiscoverFeedsDialog? current = null;

    private NewsWindow window;
    private Gtk.Widget? previously_focused;
    private Adw.Dialog dialog = new Adw.Dialog();
    private Adw.ToolbarView toolbar = new Adw.ToolbarView();
    private Gtk.SearchEntry entry = new Gtk.SearchEntry();
    private Gtk.DropDown language;
    private Gtk.Label credit = new Gtk.Label(null);
    private Gtk.Stack pages = new Gtk.Stack();
    private Gtk.Box shelves = new Gtk.Box(Gtk.Orientation.VERTICAL, SHELF_SPACING);
    private Gtk.FlowBox results = new Gtk.FlowBox();
    private Gtk.ScrolledWindow results_scroller;
    private Adw.StatusPage status = new Adw.StatusPage();
    private GLib.Cancellable search_cancellable = new GLib.Cancellable();
    private uint shelves_source = 0;

    public static void show(NewsWindow window) {
        if (current == null) current = new DiscoverFeedsDialog(window);
        current.dialog.present(window);
    }

    private DiscoverFeedsDialog(NewsWindow window) {
        this.window = window;
        previously_focused = window.get_focus();

        dialog.set_title(_("Discover Feeds"));
        dialog.set_content_width(940);
        dialog.set_content_height(720);

        entry.set_placeholder_text(_("Search for a site or subject…"));
        entry.set_max_width_chars(40);
        entry.set_search_delay(400);
        entry.search_changed.connect(run_search);
        entry.stop_search.connect(() => { dialog.close(); });
        var header = new Adw.HeaderBar();
        header.set_title_widget(entry);

        results.set_selection_mode(Gtk.SelectionMode.NONE);
        results.set_homogeneous(true);
        results.set_max_children_per_line(4);
        results.set_row_spacing(20);
        results.set_column_spacing(20);
        results.set_valign(Gtk.Align.START);
        results_scroller = build_page(results);

        var topics = new FloatingTopics();
        topics.topic_chosen.connect(search_topic);
        var browse = new Gtk.Box(Gtk.Orientation.VERTICAL, SHELF_SPACING);
        // Closer together than the rest of the page: the line belongs to the title.
        var heading = new Gtk.Box(Gtk.Orientation.VERTICAL, 12);
        heading.append(build_title());
        heading.append(new Gtk.Separator(Gtk.Orientation.HORIZONTAL));
        heading.set_margin_start(SIDE_PADDING);
        heading.set_margin_end(SIDE_PADDING);
        browse.append(heading);
        // Keeps the topics toward the center, but gives them all of a narrow window.
        var centered = new Adw.Clamp();
        centered.set_maximum_size(TOPICS_WIDTH);
        centered.set_tightening_threshold(TOPICS_WIDTH);
        centered.set_child(topics);
        browse.append(centered);
        // Twice the usual gap below the topics, as there's no line between them.
        shelves.set_margin_top(SHELF_SPACING);
        shelves.set_margin_start(SIDE_PADDING);
        shelves.set_margin_end(SIDE_PADDING);
        browse.append(shelves);

        pages.add_named(build_page(browse), "shelves");
        pages.add_named(SpinnerUtils.create(32), "loading");
        pages.add_named(results_scroller, "results");
        pages.add_named(status, "status");

        toolbar.add_css_class("discover-feeds");
        toolbar.add_top_bar(header);
        toolbar.set_content(pages);
        toolbar.add_bottom_bar(build_footer());
        // The language is only for searches, so it shows up with them.
        toolbar.set_reveal_bottom_bars(false);
        dialog.set_child(toolbar);
        dialog.closed.connect(on_closed);

        load_shelves();
    }

    // The search takes the header bar's place for a title, so it's on the page, like the
    // main window's.
    private Gtk.Widget build_title() {
        var title = new Gtk.Label(dialog.get_title());
        title.add_css_class("title-1");
        title.set_xalign(0);
        title.set_wrap(true);
        title.set_wrap_mode(Pango.WrapMode.WORD_CHAR);

        // The one it has in the sidebar.
        var icon = new Gtk.Image.from_icon_name("system-search-symbolic");
        icon.set_pixel_size(TITLE_ICON_SIZE);
        var row = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 8);
        row.append(icon);
        row.append(title);
        return row;
    }

    private static Gtk.ScrolledWindow build_page(Gtk.Widget child) {
        child.set_margin_start(24);
        child.set_margin_end(24);
        child.set_margin_top(12);
        child.set_margin_bottom(24);
        var scroller = new Gtk.ScrolledWindow();
        scroller.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
        scroller.set_child(child);
        return scroller;
    }

    private Gtk.Widget build_footer() {
        string[] names = {};
        uint selected = 0;
        string default_language = FeedDiscoveryService.default_language();
        for (int i = 0; i < FeedDiscoveryService.LANGUAGES.length; i++) {
            string code = FeedDiscoveryService.LANGUAGES[i];
            names += language_name(code);
            if (code == default_language) selected = i;
        }
        language = new Gtk.DropDown.from_strings(names);
        language.add_css_class("flat");
        language.set_selected(selected);
        language.set_tooltip_text(_("Language of the feeds"));
        language.notify["selected"].connect(run_search);

        credit.add_css_class("dim-label");
        credit.add_css_class("caption");
        credit.set_margin_start(12);

        var footer = new Gtk.CenterBox();
        footer.set_start_widget(credit);
        footer.set_end_widget(language);
        return footer;
    }

    private static string language_name(string code) {
        switch (code) {
            case "bn": return "বাংলা";
            case "de": return "Deutsch";
            case "es": return "Español";
            case "fa": return "فارسی";
            case "fr": return "Français";
            case "hi": return "हिन्दी";
            case "it": return "Italiano";
            case "ja": return "日本語";
            case "ko": return "한국어";
            case "nl": return "Nederlands";
            case "pl": return "Polski";
            case "pt": return "Português";
            case "ru": return "Русский";
            case "uk": return "Українська";
            case "ur": return "اردو";
            case "zh": return "中文";
            default: return "English";
        }
    }

    private string language_code() {
        return FeedDiscoveryService.LANGUAGES[language.get_selected()];
    }

    // The user's own categories and the world come first, then the rest.
    private Gee.ArrayList<Shelf?> ordered_shelves() {
        var own = window.category_manager.get_myfeed_categories();
        var first = new Gee.ArrayList<Shelf?>();
        var rest = new Gee.ArrayList<Shelf?>();
        foreach (var shelf in SHELVES) (shelf.category == WORLD || shelf.category in own ? first : rest).add(shelf);
        first.add_all(rest);
        return first;
    }

    // One shelf at a time, so the dialog still opens smoothly.
    private void load_shelves() {
        var followed = FeedDiscoveryService.followed_keys();
        var waiting = ordered_shelves();
        string code;
        var local = FeedCatalog.get_instance().for_language(GLib.Intl.get_language_names(), SHELF_FEEDS, out code);
        if (local != null) add_shelf("language", language_name(code), local, followed);
        shelves_source = GLib.Idle.add(() => {
            var shelf = waiting.remove_at(0);
            string title = shelf.category == WORLD ? _("Around the World") : window.header_manager.category_display_name_for(shelf.category);
            add_shelf(shelf.category, title, FeedCatalog.get_instance().for_topic(shelf.query, SHELF_FEEDS), followed);
            if (waiting.size > 0) return GLib.Source.CONTINUE;
            shelves_source = 0;
            return GLib.Source.REMOVE;
        });
    }

    private void add_shelf(string id, string title, Gee.List<DiscoveredFeed>? feeds, Gee.Set<string> followed) {
        if (feeds == null || feeds.size == 0) return;
        if (shelves.get_first_child() != null) shelves.append(build_shelf_separator());
        var section = new CategorySection(window, title, "feeds:" + id, true);
        foreach (var feed in feeds) section.row.append(build_card(feed, followed));
        section.wrapper.set_visible(true);
        // The separator does the spacing here.
        section.wrapper.set_margin_bottom(0);
        shelves.append(section.wrapper);
    }

    private static Gtk.Widget build_shelf_separator() {
        var separator = new Gtk.Separator(Gtk.Orientation.HORIZONTAL);
        // As much space below the line as the shelf above it leaves over it.
        separator.set_margin_bottom(CARD_SHADOW_ROOM);
        return separator;
    }

    private void show_credit(FeedDiscoveryService.Origin origin) {
        credit.set_label(origin == FeedDiscoveryService.Origin.FEEDLY
            ? _("Suggestions from Feedly")
            : _("Feedly isn't answering. These are Paperboy's own suggestions."));
    }

    private void show_page(string name) {
        pages.set_visible_child_name(name);
    }

    private void show_failed(bool busy) {
        if (busy) {
            show_status("dialog-warning-symbolic", _("Couldn't Load Feeds"), _("Feedly is getting too many requests right now. Try again in a few minutes."));
            return;
        }
        show_status("network-offline-symbolic", _("Couldn't Load Feeds"), _("Check your connection and try again."));
    }

    private void show_status(string icon_name, string title, string description) {
        credit.set_label("");
        status.set_icon_name(icon_name);
        status.set_title(title);
        status.set_description(description);
        show_page("status");
    }

    // The entry runs the search itself, after its usual delay.
    private void search_topic(string topic) {
        entry.set_text("#" + topic);
        entry.grab_focus();
        entry.set_position(-1);
        show_page("loading");
    }

    private void run_search() {
        search_cancellable.cancel();
        search_cancellable = new GLib.Cancellable();
        string query = entry.get_text().strip();
        toolbar.set_reveal_bottom_bars(query.length > 0);
        if (query.length == 0) {
            credit.set_label("");
            show_page("shelves");
            return;
        }
        show_page("loading");
        FeedDiscoveryService.search(query, language_code(), SEARCH_FEEDS, search_cancellable, show_results);
    }

    private void show_results(Gee.ArrayList<DiscoveredFeed>? feeds, bool busy, FeedDiscoveryService.Origin origin) {
        if (feeds == null) {
            show_failed(busy);
            return;
        }
        if (feeds.size == 0) {
            show_status("system-search-symbolic", _("No Feeds Found"), _("Try another search or a different language."));
            return;
        }
        results.remove_all();
        var followed = FeedDiscoveryService.followed_keys();
        foreach (var feed in feeds) {
            results.append(build_card(feed, followed));
            results.get_last_child().set_focusable(false);
        }
        results_scroller.get_vadjustment().set_value(0);
        show_credit(origin);
        show_page("results");
    }

    private Gtk.Widget build_card(DiscoveredFeed feed, Gee.Set<string> followed) {
        var card = new FeedCard(feed, FeedDiscoveryService.feed_key(feed.url) in followed);
        window.image_manager.load_image_async(card.logo, feed.logo_url, FeedCard.LOGO_SIZE, FeedCard.LOGO_SIZE, false, true);
        card.follow_requested.connect(follow);
        FeedDiscoveryService.complete_title(feed, () => {});
        return card;
    }

    private void follow(FeedCard card) {
        var feed = card.feed;
        card.show_busy();
        // Some listed feeds are long gone, so look before following one.
        FeedDiscoveryService.load_headlines(feed.url, (headlines) => {
            if (headlines == null) {
                card.show_failed();
                return;
            }
            FeedDiscoveryService.complete_title(feed, () => {
                window.sidebar_manager.add_rss_feed(FeedDiscoveryService.unused_name(feed.title, feed.website), feed.url, (success, name) => {
                    card.show_followed(success);
                    if (!success) window.show_toast(_("Failed to add RSS feed"));
                }, feed.site_url, feed.logo_url);
            });
        });
    }

    private void on_closed() {
        var keep_until_done = current;
        current = null;
        if (shelves_source != 0) GLib.Source.remove(shelves_source);
        search_cancellable.cancel();
        // The cards hold on to this object.
        results.remove_all();
        for (var page = pages.get_first_child(); page != null; page = pages.get_first_child()) pages.remove(page);
        // Otherwise focus lands on the first card and scrolls the page to the top.
        (previously_focused ?? window.main_scrolled).grab_focus();
        keep_until_done = null;
    }
}
