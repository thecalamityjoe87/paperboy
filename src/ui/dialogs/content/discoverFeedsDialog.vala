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
 * Finds new feeds to follow: a shelf of them for each of the user's categories,
 * laid out like Find Podcasts, or a grid of search results.
 */
public class DiscoverFeedsDialog : GLib.Object {
    private struct Shelf {
        string category;
        string query;
    }

    // Paperboy's own categories, and the search topic that fits each.
    private const Shelf[] SHELVES = {
        { "general", "#news" },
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
    private const int SHELF_FEEDS = 16;
    private const int SEARCH_FEEDS = 40;

    private static DiscoverFeedsDialog? current = null;

    private NewsWindow window;
    private Gtk.Widget? previously_focused;
    private Adw.Dialog dialog = new Adw.Dialog();
    private Gtk.SearchEntry entry = new Gtk.SearchEntry();
    private Gtk.DropDown language;
    private Gtk.Stack pages = new Gtk.Stack();
    private Gtk.Box shelves = new Gtk.Box(Gtk.Orientation.VERTICAL, 24);
    private Gtk.FlowBox results = new Gtk.FlowBox();
    private Gtk.ScrolledWindow results_scroller;
    private Adw.StatusPage status = new Adw.StatusPage();
    private GLib.Cancellable shelves_cancellable = new GLib.Cancellable();
    private GLib.Cancellable search_cancellable = new GLib.Cancellable();
    private int shelves_waiting = 0;
    private bool shelves_filled = false;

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

        pages.add_named(build_page(shelves), "shelves");
        pages.add_named(SpinnerUtils.create(32), "loading");
        pages.add_named(results_scroller, "results");
        pages.add_named(status, "status");

        var toolbar = new Adw.ToolbarView();
        toolbar.add_css_class("discover-feeds");
        toolbar.add_top_bar(header);
        toolbar.set_content(pages);
        toolbar.add_bottom_bar(build_footer());
        dialog.set_child(toolbar);
        dialog.closed.connect(on_closed);

        load_shelves();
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
        language.notify["selected"].connect(() => {
            load_shelves();
            run_search();
        });

        var credit = new Gtk.Label(_("Suggestions from Feedly"));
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
            case "de": return "Deutsch";
            case "es": return "Español";
            case "fr": return "Français";
            case "it": return "Italiano";
            case "ja": return "日本語";
            case "ko": return "한국어";
            case "nl": return "Nederlands";
            case "pl": return "Polski";
            case "pt": return "Português";
            case "ru": return "Русский";
            case "zh": return "中文";
            default: return "English";
        }
    }

    private string language_code() {
        return FeedDiscoveryService.LANGUAGES[language.get_selected()];
    }

    // The user's own categories come first, then the rest.
    private Gee.ArrayList<Shelf?> ordered_shelves() {
        var own = window.category_manager.get_myfeed_categories();
        var first = new Gee.ArrayList<Shelf?>();
        var rest = new Gee.ArrayList<Shelf?>();
        foreach (var shelf in SHELVES) (shelf.category in own ? first : rest).add(shelf);
        first.add_all(rest);
        return first;
    }

    private void load_shelves() {
        shelves_cancellable.cancel();
        shelves_cancellable = new GLib.Cancellable();
        for (var child = shelves.get_first_child(); child != null; child = shelves.get_first_child()) shelves.remove(child);
        var followed = FeedDiscoveryService.followed_keys();
        var ordered = ordered_shelves();
        shelves_filled = false;
        shelves_waiting = ordered.size;
        show_page("loading");

        foreach (var shelf in ordered) {
            string category = shelf.category;
            var section = new CategorySection(window, window.header_manager.category_display_name_for(category), "feeds:" + category, true);
            shelves.append(section.wrapper);
            FeedDiscoveryService.search(shelf.query, language_code(), SHELF_FEEDS, shelves_cancellable, (feeds) => {
                fill_shelf(section, feeds, followed);
            });
        }
    }

    private void fill_shelf(CategorySection section, Gee.List<DiscoveredFeed>? feeds, Gee.Set<string> followed) {
        shelves_waiting--;
        int64 now = GLib.get_real_time() / 1000000;
        if (feeds != null) {
            foreach (var feed in feeds) {
                if (feed.is_inactive(now)) continue;
                section.row.append(build_card(feed, followed));
                section.wrapper.set_visible(true);
                shelves_filled = true;
            }
        }
        if (shelves_filled || shelves_waiting == 0) show_shelves();
    }

    // Leaves a search in progress alone.
    private void show_shelves() {
        if (entry.get_text().strip().length > 0) return;
        if (shelves_filled) show_page("shelves");
        else if (shelves_waiting > 0) show_page("loading");
        else show_offline();
    }

    private void show_page(string name) {
        pages.set_visible_child_name(name);
    }

    private void show_offline() {
        show_status("network-offline-symbolic", _("Couldn't Load Feeds"), _("Check your connection and try again."));
    }

    private void show_status(string icon_name, string title, string description) {
        status.set_icon_name(icon_name);
        status.set_title(title);
        status.set_description(description);
        show_page("status");
    }

    private void run_search() {
        search_cancellable.cancel();
        search_cancellable = new GLib.Cancellable();
        string query = entry.get_text().strip();
        if (query.length == 0) {
            show_shelves();
            return;
        }
        show_page("loading");
        FeedDiscoveryService.search(query, language_code(), SEARCH_FEEDS, search_cancellable, show_results);
    }

    private void show_results(Gee.ArrayList<DiscoveredFeed>? feeds) {
        if (feeds == null) {
            show_offline();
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
        shelves_cancellable.cancel();
        search_cancellable.cancel();
        // The cards hold on to this object.
        results.remove_all();
        for (var page = pages.get_first_child(); page != null; page = pages.get_first_child()) pages.remove(page);
        // Otherwise focus lands on the first card and scrolls the page to the top.
        (previously_focused ?? window.main_scrolled).grab_focus();
        keep_until_done = null;
    }
}
