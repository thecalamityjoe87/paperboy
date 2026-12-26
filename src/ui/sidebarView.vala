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
using Adw;
using Gee;
using GLib;
using Cairo;

// A row that does something instead of opening a page, e.g. "Add RSS Feed".
public class SidebarAction : GLib.Object {
    public delegate void Activated();

    public string icon_name;
    public string label;
    // Above the section's items instead of below them.
    public bool on_top = false;
    private Activated on_activated;

    public SidebarAction(string icon_name, string label, owned Activated on_activated) {
        this.icon_name = icon_name;
        this.label = label;
        this.on_activated = (owned) on_activated;
    }

    public void run() {
        on_activated();
    }
}

/**
 * SidebarView - Pure UI component for sidebar rendering
 * Consumes data from SidebarManager and builds GTK widgets
 */
public class SidebarView : GLib.Object {
    private NewsWindow window;
    private SidebarManager manager;

    // Shared horizontal layout for every item row (not the section headers,
    // which are Adw.ExpanderRow's own): how far the icon/badge sit in from
    // the row's edges, and the gap between icon, text and badge. Text lands
    // at ROW_INSET + icon slot + ROW_SPACING, so trading inset for spacing
    // pushes icons/badges outward without moving the text.
    private const int ROW_INSET = 4;
    private const int ROW_SPACING = 10;
    
    // UI widgets
    private Gtk.ListBox sidebar_list;
    private Gtk.ScrolledWindow sidebar_scrolled;
    private Gtk.Revealer sidebar_revealer;
    private Adw.NavigationPage sidebar_page;
    
    // Widget tracking for updates
    private Gee.HashMap<string, Gtk.Box> icon_holders;
    // id -> icon_key side table: icon_holders is keyed by item.id (several
    // rows can share one icon_key), but update_icons_for_theme() needs the
    // actual icon_key to look the icon back up.
    private Gee.HashMap<string, string> icon_keys_by_id;
    private Gee.HashMap<string, Gtk.Widget> badge_widgets;
    private Gee.HashMap<string, Gtk.Widget> live_pill_widgets;
    private Gee.HashMap<string, Gtk.Widget> section_containers;
    private Gtk.Widget? currently_selected_widget = null;
    // Footer's "Now Playing" icon slot. Built once (not part of the
    // rebuilt list, so not in icon_holders), but update_icons_for_theme()
    // still has to swap its mono/white variant.
    private Gtk.Box? footer_podcast_icon_holder = null;
    private string? currently_selected_item_id = null;
    // Tracks each subscription's own row widget for targeted removal on
    // unsubscribe (see on_podcast_subscription_removed) - keyed by the
    // same "podcastshow:<feed_id>" item id used elsewhere.
    private Gee.HashMap<string, Gtk.ListBoxRow> podcast_subscription_rows = new Gee.HashMap<string, Gtk.ListBoxRow>();
    // "New episodes" dots, one per show row. Independent of the unread-badge prefs.
    private Gee.HashMap<string, Gtk.Widget> podcast_new_dots = new Gee.HashMap<string, Gtk.Widget>();
    // "New articles" dots, one per feed row.
    private Gee.HashMap<string, Gtk.Widget> feed_new_dots = new Gee.HashMap<string, Gtk.Widget>();
    private Gee.HashMap<string, Gtk.Widget> category_new_dots = new Gee.HashMap<string, Gtk.Widget>();
    private Gtk.Widget? brief_new_dot = null;
    // Dots on collapsed section headers, keyed by section_id (see update_header_dot()).
    private Gee.HashMap<string, Gtk.Widget> section_header_dots = new Gee.HashMap<string, Gtk.Widget>();
    
    // Context menu
    private SidebarMenu sidebar_menu;

    // The same sidebar as a strip of icons, and the stack that swaps the two.
    private CompactSidebar compact_sidebar;
    private Gtk.Stack modes = new Gtk.Stack();
    private const string FULL = "full";
    private const string COMPACT = "compact";

    // Something in the compact sidebar needs the full one.
    public signal void expand_requested();
    
    public SidebarView(NewsWindow window, SidebarManager manager) {
        this.window = window;
        this.manager = manager;
        this.icon_holders = new Gee.HashMap<string, Gtk.Box>();
        this.icon_keys_by_id = new Gee.HashMap<string, string>();
        this.badge_widgets = new Gee.HashMap<string, Gtk.Widget>();
        this.live_pill_widgets = new Gee.HashMap<string, Gtk.Widget>();
        this.section_containers = new Gee.HashMap<string, Gtk.Widget>();
        this.sidebar_menu = new SidebarMenu(window);
        this.compact_sidebar = new CompactSidebar(this);
        
        build_ui();
        connect_signals();
    }
    
    private void build_ui() {
        // Create list
        sidebar_list = new Gtk.ListBox();
        sidebar_list.add_css_class("navigation-sidebar");
        sidebar_list.set_selection_mode(Gtk.SelectionMode.NONE);
        sidebar_list.set_activate_on_single_click(true);
        
        // Create scrolled window
        sidebar_scrolled = new Gtk.ScrolledWindow();
        sidebar_scrolled.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
        sidebar_scrolled.set_child(sidebar_list);
        // Don't jump to whichever widget regains focus (e.g. when a dialog closes).
        var sidebar_viewport = sidebar_scrolled.get_child() as Gtk.Viewport;
        if (sidebar_viewport != null) sidebar_viewport.set_scroll_to_focus(false);
        
        // Create revealer
        sidebar_revealer = new Gtk.Revealer();
        sidebar_revealer.set_transition_type(Gtk.RevealerTransitionType.SLIDE_RIGHT);
        sidebar_revealer.set_transition_duration(200);
        sidebar_revealer.set_reveal_child(true);
    }
    
    private void connect_signals() {
        manager.sidebar_rebuild_requested.connect(on_sidebar_rebuild_requested);
        manager.rss_source_added.connect(on_rss_source_added);
        manager.rss_source_removed.connect(on_rss_source_removed);
        manager.rss_source_updated.connect(on_rss_source_updated);
        manager.podcast_subscription_added.connect(on_podcast_subscription_added);
        manager.podcast_subscription_removed.connect(on_podcast_subscription_removed);
        manager.badge_updated.connect(on_badge_updated);
        manager.badge_updated_force.connect(on_badge_updated_force);
        manager.badge_placeholder_set.connect(on_badge_placeholder_set);
        manager.new_dot_updated.connect(on_new_dot_updated);
        manager.all_badges_refresh_requested.connect(on_all_badges_refresh);
        manager.expanded_state_changed.connect(on_expanded_state_changed);
        manager.selection_changed.connect(on_selection_changed);

        if (window.sports_live_indicator != null) {
            window.sports_live_indicator.live_state_changed.connect(on_live_state_changed);
        }

        if (window.market_status != null) {
            window.market_status.market_open_changed.connect(on_market_open_changed);
        }
    }

    private void on_live_state_changed(bool is_live) {
        if (!live_pill_widgets.has_key("sports")) return;
        live_pill_widgets.get("sports").set_visible(
            is_live && window.prefs.sports_live_indicator_enabled && window.prefs.sports_scores_enabled);
        update_header_dot("popular_categories");
    }

    private void on_market_open_changed(bool is_open) {
        if (!live_pill_widgets.has_key("business")) return;
        live_pill_widgets.get("business").set_visible(is_open && window.prefs.market_pill_enabled);
        update_header_dot("popular_categories");
    }

    // Expose badge widget lookup for animation helpers (e.g., vacuum save effect)
    public Gtk.Widget? get_badge_widget(string item_id) {
        if (badge_widgets == null) return null;
        return badge_widgets.get(item_id);
    }

    // Expose the row's icon widget - a fixed, always-visible landing spot
    // for the "fly to shelf" ghost (see AnimationManager.spawn_save_ghost),
    // unlike the row's own count badge (hidden until the count is nonzero)
    // or the row as a whole (whose center is mostly empty space next to
    // the icon/label, not anywhere the ghost should visually land).
    public Gtk.Widget? get_icon_widget(string item_id) {
        if (is_compact()) return compact_sidebar.icon_for(item_id);
        if (icon_holders == null) return null;
        return icon_holders.get(item_id);
    }

    // Find the sidebar row/button widget corresponding to `item_id` (e.g. "saved").
    // This searches the built sidebar hierarchy for a widget that has the
    // `item_id` value stored via `set_data("item_id", ...)` when rows are
    // constructed. Returns the matching widget or null if not found.
    public Gtk.Widget? get_item_widget(string item_id) {
        if (is_compact()) return compact_sidebar.button_for(item_id);

        // Prefer locating the item's badge widget and walking up the parent
        // chain to find the row/button that stores `item_id` via set_data.
        if (badge_widgets != null) {
            var b = badge_widgets.get(item_id);
            if (b != null) {
                var w = b.get_parent();
                while (w != null) {
                    string? d = w.get_data<string>("item_id");
                    if (d != null) {
                        if (d == item_id) return w;
                    }
                    w = w.get_parent();
                }
            }
        }

        return null;
    }
    
    private void on_sidebar_rebuild_requested(Gee.ArrayList<SidebarSectionData?> sections) {
        // Save scroll position
        double saved_value = 0.0;
        double saved_upper = 0.0;
        double saved_page = 0.0;
        var vadj = sidebar_scrolled.get_vadjustment();
        saved_value = vadj.get_value();
        saved_upper = vadj.get_upper();
        saved_page = vadj.get_page_size();
        
        // Clear existing rows
        clear_sidebar();
        
        // Build UI from data
        foreach (var section in sections) {
            build_section(section);
        }
        
        // Restore scroll position (clamped to valid range)
        vadj = sidebar_scrolled.get_vadjustment();
        double max_val = saved_upper - saved_page;
        if (max_val < 0) max_val = 0;
        double to_set = saved_value;
        if (to_set < 0) to_set = 0;
        if (to_set > max_val) to_set = max_val;
        vadj.set_value(to_set);
    }
    
    private void build_section(SidebarSectionData section) {
        var actions = section_actions(section.section_id);
        if (section.is_expandable) {
            // Create the ExpanderRow with flat styling
            var expander = new Adw.ExpanderRow();
            expander.set_title(section.title);
            expander.set_expanded(section.is_expanded);
            expander.add_css_class("sidebar-expander");
            expander.add_css_class("flat");
            expander.set_enable_expansion(true);
            expander.set_show_enable_switch(false);

            // Podcasts only: subscribed shows go in their own collapsible
            // "Shows" list, created on the first show row.
            Adw.ExpanderRow? shows_expander = null;

            add_action_rows(expander, actions, true);

            // Add items directly to the expander for smooth native animations
            foreach (var item in section.items) {
                Gtk.Widget item_widget;
                if (item.item_type == SidebarItemType.RSS_SOURCE) {
                    item_widget = build_rss_item_widget(item);
                } else {
                    item_widget = build_category_button(item);
                }

                // Wrap in a ListBoxRow for proper expander integration
                var row = new Gtk.ListBoxRow();
                row.set_child(item_widget);
                row.set_activatable(false);
                row.set_selectable(false);
                row.add_css_class("sidebar-expander-item");

                // Track podcast subscription rows individually so a later
                // unsubscribe can remove just this one row (see
                // on_podcast_subscription_removed) instead of a full rebuild.
                if (section.section_id == "podcasts_entry" && item.id.has_prefix("podcastshow:")) {
                    if (shows_expander == null) {
                        shows_expander = build_podcast_shows_expander();
                        expander.add_row(shows_expander);
                    }
                    shows_expander.add_row(row);
                    podcast_subscription_rows.set(item.id, row);
                    continue;
                }
                expander.add_row(row);
            }

            add_action_rows(expander, actions, false);

            if (section.section_id == "podcasts_entry" || section.section_id == "popular_categories"
                || section.section_id == "followed_sources") {
                string dot_label = _("New articles");
                if (section.section_id == "podcasts_entry") dot_label = _("New episodes");
                // TRANSLATORS: read aloud for the dot on the Categories title: new articles, a live game or an open stock market
                else if (section.section_id == "popular_categories") dot_label = _("New or live");
                var header_dot = build_new_dot(dot_label);
                expander.add_suffix(header_dot);
                section_header_dots.set(section.section_id, header_dot);
            }

            // Header clicks only surface as an "expanded" change, not "activate".
            expander.notify["expanded"].connect(() => {
                manager.set_section_expanded(section.section_id, expander.get_expanded());
                update_header_dot(section.section_id);
            });

            // Store expander for later updates
            section_containers.set(section.section_id, expander);
            update_header_dot(section.section_id);

            // Add ExpanderRow to the ListBox
            sidebar_list.append(expander);

        } else {
            // Wrap each item the same way the expander rows above are
            // wrapped, instead of appending the bare button to sidebar_list
            // directly. A bare button gets auto-wrapped in GTK's own
            // default row (its own padding, independently
            // activatable/selectable), which throws it out of alignment
            // with the other two row types.
            foreach (var item in section.items) {
                var item_widget = build_item_row(item);
                var row = new Gtk.ListBoxRow();
                row.set_child(item_widget);
                row.set_activatable(false);
                row.set_selectable(false);
                row.add_css_class("sidebar-expander-item");
                sidebar_list.append(row);
            }
        }
        compact_sidebar.add_section(section, section_expander(section.section_id), actions);
    }

    private Gee.List<SidebarAction> section_actions(string section_id) {
        var actions = new Gee.ArrayList<SidebarAction>();
        if (section_id == "local_news_entry") {
            actions.add(new SidebarAction("emblem-system-symbolic", _("Manage Locations"), () => {
                PrefsDialog.show_preferences_dialog(window, false, false, true);
            }));
        } else if (section_id == "popular_categories") {
            actions.add(new SidebarAction("emblem-system-symbolic", _("Manage Categories"), () => {
                PrefsDialog.show_preferences_dialog(window, false, false, false, true);
            }));
        } else if (section_id == "followed_sources") {
            var discover = new SidebarAction("system-search-symbolic", _("Discover Feeds"), () => { DiscoverFeedsDialog.show(window); });
            discover.on_top = true;
            actions.add(discover);
            actions.add(new SidebarAction("list-add-symbolic", _("Add RSS Feed"), show_add_rss_dialog));
        } else if (section_id == "podcasts_entry") {
            actions.add(new SidebarAction("list-add-symbolic", _("Add a Podcast"), show_add_podcast_dialog));
        }
        return actions;
    }

    // What CompactSidebar's rows share with, or follow from, the full ones.

    internal Adw.ExpanderRow? section_expander(string section_id) {
        return section_containers.get(section_id) as Adw.ExpanderRow;
    }

    internal Gtk.Widget? header_dot_for(string section_id) {
        return section_header_dots.get(section_id);
    }

    internal Gtk.Widget? new_dot_for(string item_id) {
        if (item_id == Managers.DailyBriefPage.CATEGORY_ID) return brief_new_dot;
        return feed_new_dots.get(item_id) ?? category_new_dots.get(item_id) ?? podcast_new_dots.get(item_id);
    }

    internal Gtk.Widget? live_pill_for(string item_id) {
        return live_pill_widgets.get(item_id);
    }

    // 0 when the row shows no count.
    internal int shown_unread_count(string item_id) {
        var badge = badge_widgets.get(item_id);
        return badge != null && badge.get_visible() ? badge.get_data<int>("unread_count") : 0;
    }

    internal Gtk.Box build_item_icon(SidebarItemData item) {
        var holder = build_icon_slot(item.item_type == SidebarItemType.RSS_SOURCE);
        fill_item_icon(holder, item);
        return holder;
    }

    internal void fill_item_icon(Gtk.Box holder, SidebarItemData item) {
        clear_children(holder);
        Gtk.Widget? icon;
        if (item.item_type == SidebarItemType.RSS_SOURCE) {
            icon = create_rss_icon_widget(manager.get_rss_source_data(item.id.substring("rssfeed:".length)));
        } else if (has_cover(item)) {
            icon = build_podcast_cover(item.image_url);
        } else {
            icon = CategoryIconsUtils.create_category_icon(item.icon_key);
        }
        if (icon != null) holder.append(icon);
    }

    private static bool has_cover(SidebarItemData item) {
        return item.id.has_prefix("podcastshow:") && item.image_url != null && item.image_url.length > 0;
    }

    // A fixed-size, centered icon slot so every row's icon lines up in the
    // same column, whether it's a small category glyph or a source
    // favicon. `circular` clips real-world favicons to a circle.
    private Gtk.Box build_icon_slot(bool circular = false) {
        var icon_holder = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        icon_holder.set_hexpand(false);
        icon_holder.set_vexpand(false);
        icon_holder.set_size_request(CategoryIconsUtils.SIDEBAR_SOURCE_ICON_SIZE, CategoryIconsUtils.SIDEBAR_SOURCE_ICON_SIZE);
        // Homogeneous so the child is given the slot's full 26px - a plain
        // Box packs a 22px glyph at its left edge, putting glyph rows' icons
        // 2px left of the full-width favicons/cover art in other rows.
        // Gtk.Image draws its icon centered in whatever it's allocated.
        icon_holder.set_homogeneous(true);
        icon_holder.set_halign(Gtk.Align.CENTER);
        icon_holder.set_valign(Gtk.Align.CENTER);
        if (circular) icon_holder.add_css_class("circular-logo");
        return icon_holder;
    }

    // Wraps `content` in the flat, clickable button used by every
    // selectable sidebar row - styling, selection state, and the
    // click-to-activate handler are the same regardless of what's inside.
    private Gtk.Button finalize_sidebar_button(Gtk.Widget content, SidebarItemData item) {
        var btn = new Gtk.Button();
        btn.set_child(content);
        btn.add_css_class("flat");
        btn.add_css_class("sidebar-item-row");
        btn.set_can_focus(false);
        btn.set_data("item_id", item.id);

        if (item.is_selected) {
            btn.add_css_class("selected");
            currently_selected_widget = btn;
            currently_selected_item_id = item.id;
            set_badge_selected(item.id, true);
        }
        connect_row(btn, item);
        return btn;
    }

    // What clicking and right-clicking an item's row does.
    internal void connect_row(Gtk.Button btn, SidebarItemData item) {
        btn.clicked.connect(() => {
            // Close the article sheet for rows that navigate elsewhere, but
            // not for a podcast subscription row - that just slides the
            // podcast pane up over whatever's currently showing (see
            // SidebarManager.handle_item_activation) and shouldn't disturb
            // an article you're in the middle of reading.
            if (window.article_sheet != null && !item.id.has_prefix("podcastshow:")) {
                window.article_sheet.dismiss();
            }
            manager.handle_item_activation(item.id, item.title);
        });

        // Right-click menu, podcast subscription rows only.
        if (item.id.has_prefix("podcastshow:")) {
            string item_id = item.id;
            string item_title = item.title;
            var right_click = new Gtk.GestureClick();
            right_click.set_button(3);
            right_click.pressed.connect((n_press, x, y) => {
                show_podcast_sidebar_menu(btn, item_id, item_title, x, y);
            });
            btn.add_controller(right_click);
        } else if (item.item_type == SidebarItemType.CATEGORY) {
            string category = item.id;
            var right_click = new Gtk.GestureClick();
            right_click.set_button(3);
            right_click.pressed.connect((n_press, x, y) => {
                sidebar_menu.show_for_category(btn, category);
            });
            btn.add_controller(right_click);
        } else if (item.id == "local_news" || item.id.has_prefix(LocalArea.ID_PREFIX)) {
            string item_id = item.id;
            var right_click = new Gtk.GestureClick();
            right_click.set_button(3);
            right_click.pressed.connect((n_press, x, y) => {
                var area = find_local_area(item_id);
                if (area != null) sidebar_menu.show_for_local_area(btn, area);
            });
            btn.add_controller(right_click);
        } else if (item.item_type == SidebarItemType.RSS_SOURCE) {
            string url = item.id.substring("rssfeed:".length);
            string title = item.title;
            var right_click = new Gtk.GestureClick();
            right_click.set_button(3);
            right_click.pressed.connect((n_press, x, y) => {
                var source = manager.get_rss_source_data(url);
                sidebar_menu.show_for_source(btn, url, source != null ? source.name : title);
            });
            btn.add_controller(right_click);
        }
    }

    // The active city's row uses the "local_news" routing id instead of its own.
    private LocalArea? find_local_area(string item_id) {
        var prefs = NewsPreferences.get_instance();
        if (item_id == "local_news") return prefs.get_active_local_area();
        foreach (var area in prefs.get_local_areas()) {
            if (area.id == item_id) return area;
        }
        return null;
    }

    // The Podcasts section's nested "Shows" list. Its header is laid out
    // like a regular row (glyph in the icon column, plain-weight label) so
    // it reads as one more entry under Podcasts, not a second section.
    private Adw.ExpanderRow build_podcast_shows_expander() {
        var shows = new Adw.ExpanderRow();
        shows.set_title(_("Shows"));
        shows.add_css_class("sidebar-expander");
        shows.add_css_class("sidebar-nested-expander");
        shows.add_css_class("flat");
        shows.set_enable_expansion(true);
        shows.set_show_enable_switch(false);
        shows.set_expanded(manager.get_podcast_shows_expanded());

        var icon_holder = build_icon_slot();
        icon_holder.set_margin_start(ROW_INSET);
        var icon = CategoryIconsUtils.create_category_icon("podcasts");
        if (icon != null) icon_holder.append(icon);
        shows.add_prefix(icon_holder);
        icon_holders.set("podcast_shows", icon_holder);
        icon_keys_by_id.set("podcast_shows", "podcasts");

        var header_dot = build_new_dot(_("New episodes"));
        shows.add_suffix(header_dot);
        section_header_dots.set("podcast_shows", header_dot);

        shows.notify["expanded"].connect(() => {
            manager.set_section_expanded("podcast_shows", shows.get_expanded());
            update_header_dot("podcast_shows");
        });

        section_containers.set("podcast_shows", shows);
        // Rows' own dots aren't built yet - sync once the section is done.
        Idle.add(() => {
            update_header_dot("podcast_shows");
            return false;
        });
        return shows;
    }

    // A show's cover art in the row's icon slot, rounded rather than
    // circular - podcast art is square artwork, not a logo.
    private Gtk.Widget build_podcast_cover(string image_url) {
        int size = CategoryIconsUtils.SIDEBAR_SOURCE_ICON_SIZE;
        var cover = new Gtk.Picture();
        cover.add_css_class("sidebar-podcast-cover");
        cover.set_content_fit(Gtk.ContentFit.COVER);
        cover.set_can_shrink(true);
        cover.set_size_request(size, size);
        cover.set_overflow(Gtk.Overflow.HIDDEN);
        // Not tied to any news fetch - see ImageManager.load_image_async.
        if (window.image_manager != null) window.image_manager.load_image_async(cover, image_url, size, size, false, true);
        return cover;
    }

    // Right-click menu for a podcast subscription row - always
    // "subscribed", so Play, More info, Mark all as played, notifications and Remove podcast.
    // Points at the whole row, like SidebarMenu's.
    private void show_podcast_sidebar_menu(Gtk.Widget row_widget, string item_id, string item_title, double x, double y) {
        int64 feed_id = int64.parse(item_id.substring("podcastshow:".length));
        var menu = new PodcastMenu(true);
        menu.show_info_item = true;
        menu.show_notify_item = true;
        menu.notifying = window.prefs.podcast_notifications_enabled(feed_id);

        menu.notifications_toggled.connect((enabled) => {
            var prefs = window.prefs;
            prefs.set_podcast_notifications_enabled(feed_id, enabled);
            if (!enabled) {
                window.show_toast(_("Notifications off for %s").printf(item_title));
            } else if (prefs.notifications_enabled && prefs.notifications_podcasts) {
                window.show_toast(_("Notifications on for %s").printf(item_title));
            } else {
                window.show_toast(_("Podcast notifications are turned off in Preferences"));
            }
        });
        menu.play_requested.connect(() => {
            manager.handle_item_activation(item_id, item_title);
        });
        menu.info_requested.connect(() => {
            foreach (var sub in Paperboy.PodcastSubscriptionStore.get_instance().get_all_subscriptions()) {
                if (sub.feed_id == feed_id) {
                    PodcastDetailDialog.show(window, window.podcast_playback, sub.to_show(), window);
                    return;
                }
            }
        });
        menu.mark_played_requested.connect(() => {
            Paperboy.PodcastPlaybackStateStore.get_instance().mark_show_played(feed_id);
        });
        menu.unsubscribe_requested.connect(() => {
            Paperboy.PodcastSubscriptionStore.get_instance().unsubscribe(feed_id);
        });

        var popover = menu.create_popover(row_widget);
        row_widget.set_data("podcast-current-menu", menu);
        row_widget.set_data("podcast-current-popover", popover);
        popover.popup();
    }

    // Special items (Top Ten, Front Page, etc). Same Box layout as
    // build_category_button/build_rss_item_widget below so their icon,
    // text, and count columns all line up with each other.
    private Gtk.Widget build_item_row(SidebarItemData item) {
        var row_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, ROW_SPACING);
        row_box.add_css_class("sidebar-row-vspace");
        row_box.set_margin_start(ROW_INSET);
        row_box.set_margin_end(ROW_INSET);

        var icon_holder = build_item_icon(item);
        row_box.append(icon_holder);
        icon_holders.set(item.id, icon_holder);
        icon_keys_by_id.set(item.id, item.icon_key);

        var label = new Gtk.Label(item.title);
        label.set_xalign(0);
        label.set_hexpand(true);
        // Every existing category title has always been a short fixed
        // string, so this was never needed before - but podcast
        // subscription rows (also SPECIAL type, see build_category_button)
        // use an arbitrary, potentially long show title here, which without
        // this would grow the sidebar's width instead of truncating.
        label.set_ellipsize(Pango.EllipsizeMode.END);
        row_box.append(label);

        var badge = build_badge_widget(item.unread_count,
                           item.item_type == SidebarItemType.RSS_SOURCE,
                           item.id);
        row_box.append(badge);
        badge_widgets.set(item.id, badge);

        return finalize_sidebar_button(row_box, item);
    }
    
    private Gtk.Widget build_category_button(SidebarItemData item) {
        var row_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, ROW_SPACING);
        row_box.add_css_class("sidebar-row-vspace");
        row_box.set_margin_start(ROW_INSET);
        row_box.set_margin_end(ROW_INSET);

        var icon_holder = build_item_icon(item);
        if (item.id.has_prefix("podcastshow:")) {
            var dot = build_corner_dot(_("New episodes"), item.has_new);
            podcast_new_dots.set(item.id, dot);
            row_box.append(overlay_corner_dot(icon_holder, dot));
        } else if (item.item_type == SidebarItemType.CATEGORY) {
            var dot = build_corner_dot(_("New articles"), item.has_new);
            category_new_dots.set(item.id, dot);
            row_box.append(overlay_corner_dot(icon_holder, dot));
        } else if (item.id == Managers.DailyBriefPage.CATEGORY_ID) {
            brief_new_dot = build_corner_dot(_("New brief"), item.has_new);
            row_box.append(overlay_corner_dot(icon_holder, brief_new_dot));
        } else {
            row_box.append(icon_holder);
        }
        // Cover art doesn't change with the theme, so update_icons_for_theme()
        // must not swap it back to a glyph.
        if (!has_cover(item)) {
            icon_holders.set(item.id, icon_holder);
            icon_keys_by_id.set(item.id, item.icon_key);
        }

        var label = new Gtk.Label(item.title);
        label.set_xalign(0);
        label.set_hexpand(true);
        // Every existing category title has always been a short fixed
        // string, so this was never needed before - but podcast
        // subscription rows (also SPECIAL type, see build_category_button)
        // use an arbitrary, potentially long show title here, which without
        // this would grow the sidebar's width instead of truncating.
        label.set_ellipsize(Pango.EllipsizeMode.END);
        row_box.append(label);

        if (item.id == "sports" || item.id == "business") {
            var live_pill = item.id == "sports" ? build_live_pill_widget() : build_market_open_pill_widget();
            live_pill_widgets.set(item.id, live_pill);

            var badge = build_badge_widget(item.unread_count, false, item.id);
            badge_widgets.set(item.id, badge);
            // The badge's normal CSS margin classes (meant for a bare label
            // to its left) don't apply here - the pill and badge share their
            // own box below, so its spacing is the only thing controlling
            // the gap between them.
            badge.remove_css_class("unread-count-badge-wide-gap");
            badge.add_css_class("unread-count-badge-no-margin");

            var pill_badge_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
            pill_badge_box.append(live_pill);
            pill_badge_box.append(badge);
            row_box.append(pill_badge_box);
        } else {
            var badge = build_badge_widget(item.unread_count, false, item.id);
            row_box.append(badge);
            badge_widgets.set(item.id, badge);
        }

        return finalize_sidebar_button(row_box, item);
    }

    // "Live" pill shown to the left of the Sports category's count badge
    // while SportsLiveIndicatorManager reports a game in progress.
    private Gtk.Widget build_live_pill_widget() {
        var pill = new Gtk.Label(_("Live"));
        pill.add_css_class("live-pill");
        pill.set_valign(Gtk.Align.CENTER);
        bool is_live = window.sports_live_indicator != null && window.sports_live_indicator.get_is_live();
        pill.set_visible(is_live && window.prefs.sports_live_indicator_enabled && window.prefs.sports_scores_enabled);
        return pill;
    }

    // "Open" pill shown to the left of the Business category's count badge
    // while MarketStatusManager reports the US market as in its regular
    // trading session. Same shape as Sports' ".live-pill" above, but its
    // own green ".market-open-pill" class instead of that pill's red.
    private Gtk.Widget build_market_open_pill_widget() {
        var pill = new Gtk.Label(_("Open"));
        pill.add_css_class("market-open-pill");
        pill.set_valign(Gtk.Align.CENTER);
        bool is_open = window.market_status != null && window.market_status.get_is_open();
        pill.set_visible(is_open && window.prefs.market_pill_enabled);
        return pill;
    }

    private Gtk.Widget build_rss_item_widget(SidebarItemData item) {
        var feed_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, ROW_SPACING);
        feed_box.add_css_class("sidebar-row-vspace");
        feed_box.set_margin_start(ROW_INSET);
        feed_box.set_margin_end(ROW_INSET);
        
        var source_data = manager.get_rss_source_data(item.id.has_prefix("rssfeed:") ? item.id.substring(8) : "");
        var icon_holder = build_item_icon(item);
        var dot = build_corner_dot(_("New articles"), item.has_new);
        feed_new_dots.set(item.id, dot);
        feed_box.append(overlay_corner_dot(icon_holder, dot));
        icon_holders.set(item.icon_key, icon_holder);
        
        var name_label = new Gtk.Label(item.title);
        if (source_data != null && source_data.display_name != null && source_data.display_name.length > 0) {
            name_label.set_text(source_data.display_name);
        }
        name_label.set_xalign(0);
        name_label.set_hexpand(true);
        name_label.set_ellipsize(Pango.EllipsizeMode.END);
        feed_box.append(name_label);

        // Create badge
        var badge = build_badge_widget(item.unread_count, true, item.id);
        feed_box.append(badge);
        badge_widgets.set(item.id, badge);
        
        var feed_button = finalize_sidebar_button(feed_box, item);
        feed_button.set_data("rss_url", item.id.has_prefix("rssfeed:") ? item.id.substring(8) : "");

        return feed_button;
    }
    
    // Composite a saved favicon into a square, centered, at exactly
    // size * scale so it matches the widget's real physical pixel size -
    // a fixed render size caused blur on 100%/non-integer scale monitors.
    private void render_rss_icon_at_scale(Gtk.Picture pic, string icon_path, int size, int scale) {
        int render_size = size * scale;
        var probe = ImageCache.get_global().get_or_load_file("pixbuf::file:%s::%dx%d".printf(icon_path, 0, 0), icon_path, 0, 0);
        if (probe == null) return;
        int orig_w = probe.get_width();
        int orig_h = probe.get_height();
        double fit_scale = 1.0;
        if (orig_w > 0 && orig_h > 0) fit_scale = double.max((double)render_size / orig_w, (double)render_size / orig_h);
        int sw = int.max(1, (int)(orig_w * fit_scale));
        int sh = int.max(1, (int)(orig_h * fit_scale));

        var scaled_icon = ImageCache.get_global().get_or_load_file("pixbuf::file:%s::%dx%d".printf(icon_path, sw, sh), icon_path, sw, sh);

        var surface = new Cairo.ImageSurface(Cairo.Format.ARGB32, render_size, render_size);
        var cr = new Cairo.Context(surface);
        int x = (render_size - sw) / 2;
        int y = (render_size - sh) / 2;
        Gdk.cairo_set_source_pixbuf(cr, scaled_icon, x, y);
        cr.paint();
        var surf_key = "pixbuf::surface:icon:%s::%dx%d".printf(icon_path, render_size, render_size);
        var pb_surf = ImageCache.get_global().get_or_from_surface(surf_key, surface, 0, 0, render_size, render_size);
        if (pb_surf != null) {
            pic.set_paintable(Gdk.Texture.for_pixbuf(pb_surf));
        }
    }

    private Gtk.Widget create_rss_icon_widget(RssSourceItemData? source_data) {
        int size = CategoryIconsUtils.SIDEBAR_SOURCE_ICON_SIZE;
        
        if (source_data == null) {
            var fallback = new Gtk.Image.from_icon_name("application-rss+xml-symbolic");
            fallback.set_pixel_size(size);
            return fallback;
        }
        
        // Priority 1: Check for saved icon file from struct data
        if (source_data.icon_path != null && source_data.icon_path.length > 0) {
            if (GLib.FileUtils.test(source_data.icon_path, GLib.FileTest.EXISTS)) {
                var pic = new Gtk.Picture();
                pic.set_size_request(size, size);
                render_rss_icon_at_scale(pic, source_data.icon_path, size, 1);
                // Scale factor isn't reliable until attached to a real
                // display surface - re-render once known so this isn't
                // blurry on 100%/non-integer scale monitors.
                pic.realize.connect(() => {
                    int s = pic.get_scale_factor();
                    render_rss_icon_at_scale(pic, source_data.icon_path, size, s > 0 ? s : 1);
                });
                return pic;
            }
        }
        
        // Priority 2: Try icon URL from struct data (metadata API logo or Google favicon)
        if (source_data.icon_url != null && source_data.icon_url.length > 0) {
            var pic = new Gtk.Picture();
            pic.set_size_request(size, size);
            if (window.image_manager != null) window.image_manager.load_image_async(pic, source_data.icon_url, size, size);
            return pic;
        }
        // Fallback: Generic RSS icon
        var fallback = new Gtk.Image.from_icon_name("application-rss+xml-symbolic");
        fallback.set_pixel_size(size);
        return fallback;
    }
    
    private void show_add_rss_dialog() {
        var dialog = new Adw.MessageDialog((Gtk.Window)window, _("Add RSS Feed"), null);
        dialog.set_body(_("Enter the RSS feed URL:"));
        
        var entry_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 6);
        entry_box.set_margin_top(12);
        entry_box.set_margin_bottom(12);
        
        var url_entry = new Gtk.Entry();
        url_entry.set_placeholder_text("https://example.com/feed.xml");
        entry_box.append(url_entry);
        
        var name_entry = new Gtk.Entry();
        name_entry.set_placeholder_text(_("Feed name (optional)"));
        entry_box.append(name_entry);
        
        dialog.set_extra_child(entry_box);
        dialog.add_response("cancel", _("Cancel"));
        dialog.add_response("add", _("Add Feed"));
        dialog.set_response_appearance("add", Adw.ResponseAppearance.SUGGESTED);
        
        dialog.response.connect((response) => {
            if (response == "add") {
                string url = url_entry.get_text().strip();
                string name = name_entry.get_text().strip();
                
                if (url.length > 0) {
                    add_rss_feed(name, url);
                }
            }
            dialog.close();
        });
        
        dialog.present();
    }
    
    private void add_rss_feed(string name, string url) {
        // Use the centralized ToastManager instead of creating Adw.Toast directly
        if (window.toast_manager != null) window.toast_manager.show_persistent_toast(_("Discovering feed..."));

        manager.add_rss_feed(name, url, (success, discovered_name) => {
            if (window.toast_manager != null) window.toast_manager.clear_persistent_toast();

            if (success) {
                if (window.toast_manager != null) window.toast_manager.show_toast(_("RSS feed added: %s").printf(discovered_name));
            } else {
                if (window.toast_manager != null) window.toast_manager.show_toast(_("Failed to add RSS feed"));
            }
        });
    }
    
    private void add_action_rows(Adw.ExpanderRow expander, Gee.List<SidebarAction> actions, bool on_top) {
        foreach (var action in actions) {
            if (action.on_top == on_top) expander.add_row(create_action_row(action));
        }
    }

    private Gtk.ListBoxRow create_action_row(SidebarAction action) {
        var button_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, ROW_SPACING);
        button_box.add_css_class("sidebar-row-vspace");
        button_box.set_margin_start(ROW_INSET);
        button_box.set_margin_end(ROW_INSET);

        var icon_holder = build_icon_slot();
        var icon = new Gtk.Image.from_icon_name(action.icon_name);
        icon.set_pixel_size(CategoryIconsUtils.SIDEBAR_ICON_SIZE);
        icon_holder.append(icon);
        button_box.append(icon_holder);

        var label = new Gtk.Label(action.label);
        label.set_xalign(0);
        label.set_hexpand(true);
        button_box.append(label);

        var button = new Gtk.Button();
        button.set_can_focus(false);
        button.set_child(button_box);
        button.add_css_class("flat");
        button.add_css_class("sidebar-item-row");
        button.clicked.connect(() => action.run());

        var row = new Gtk.ListBoxRow();
        row.set_child(button);
        row.set_activatable(false);
        row.set_selectable(false);
        row.add_css_class("sidebar-expander-item");
        return row;
    }

    private void show_add_podcast_dialog() {
        var dialog = new Adw.MessageDialog((Gtk.Window)window, _("Add a Podcast"), null);
        dialog.set_body(_("Enter the podcast's RSS feed URL:"));

        var entry_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 6);
        entry_box.set_margin_top(12);
        entry_box.set_margin_bottom(12);

        var url_entry = new Gtk.Entry();
        url_entry.set_placeholder_text("https://example.com/podcast/feed.xml");
        entry_box.append(url_entry);

        dialog.set_extra_child(entry_box);
        dialog.add_response("cancel", _("Cancel"));
        dialog.add_response("add", _("Add Podcast"));
        dialog.set_response_appearance("add", Adw.ResponseAppearance.SUGGESTED);

        dialog.response.connect((response) => {
            if (response == "add") {
                string url = url_entry.get_text().strip();
                if (url.length > 0) {
                    add_podcast_by_url(url);
                }
            }
            dialog.close();
        });

        dialog.present();
    }

    private void add_podcast_by_url(string url) {
        if (window.toast_manager != null) window.toast_manager.show_persistent_toast(_("Resolving podcast feed..."));

        var resolver = Paperboy.PodcastFeedResolver.get_instance();
        resolver.resolve_show(url, window.session, (success, show, error_message) => {
            if (window.toast_manager == null) return;
            window.toast_manager.clear_persistent_toast();

            if (success && show != null) {
                Paperboy.PodcastSubscriptionStore.get_instance().subscribe(show);
                // No extra rebuild_sidebar() needed here (unlike
                // add_rss_feed()'s two-step enable dance) - subscribing is
                // the terminal state change, and SidebarManager already
                // listens to PodcastSubscriptionStore.subscription_added
                // and rebuilds on its own.
                window.toast_manager.show_toast(_("Podcast added: %s").printf(show.title));
            } else {
                window.toast_manager.show_toast(error_message ?? _("Failed to add podcast"));
            }
        });
    }

    private void set_badge_selected(string item_id, bool selected) {
        if (!badge_widgets.has_key(item_id)) return;
        var badge = badge_widgets.get(item_id);
        if (selected) {
            badge.add_css_class("unread-count-badge-selected");
        } else {
            badge.remove_css_class("unread-count-badge-selected");
        }
    }

    private bool is_special_category_id(string id) {
        return id == "frontpage" ||
               id == "myfeed" || id == "local_news" ||
               id.has_prefix(LocalArea.ID_PREFIX) ||
               id == "saved" || id == Managers.PodcastLibraryManager.CATEGORY_ID;
    }

    // Whether badges are turned on for this row's type (source, special
    // item, or regular category). Callers still check count > 0 themselves
    // for a non-placeholder badge.
    private bool badge_type_enabled(bool is_source, string item_id) {
        var prefs = NewsPreferences.get_instance();
        bool base_flag = is_source
            ? prefs.unread_badges_sources
            : (is_special_category_id(item_id) ? prefs.unread_badges_special_categories
                                               : prefs.unread_badges_categories);
        return prefs.unread_badges_enabled && base_flag;
    }

    // Sets a badge label's text for `count`, keeping the "overflow" styling
    // class in sync. Right-anchored, content-hugging badges naturally align
    // by their LAST character across rows (e.g. "5" and "18" already line
    // up correctly on the ones place this way) - "99+" is the one exception,
    // since its last character is "+", not a digit, so "9+" ends up lining
    // up with other counts instead of "99". unread-count-badge-overflow
    // nudges just that case a bit further right (see style.css) so its
    // digits land where a normal count's last digit would, with the "+"
    // hanging past that point instead of competing for the same column.
    private void set_badge_count_text(Gtk.Label label, int count) {
        bool overflow = count > 99;
        label.set_label(overflow ? "99+" : count.to_string());
        if (overflow) {
            label.add_css_class("unread-count-badge-overflow");
        } else {
            label.remove_css_class("unread-count-badge-overflow");
        }
    }

    private Gtk.Widget build_badge_widget(int count, bool is_source, string item_id) {
        var label = new Gtk.Label(null);
        label.add_css_class("unread-count-badge");
        // Wider gap before the count on Feeds/Categories rows,
        // not on the special items.
        if (is_source || !is_special_category_id(item_id)) {
            label.add_css_class("unread-count-badge-wide-gap");
        }
        label.set_valign(Gtk.Align.CENTER);
        label.set_halign(Gtk.Align.END);
        // halign only positions the label WIDGET within its allocation; the
        // TEXT inside that widget defaults to centered (xalign 0.5). That's
        // invisible whenever content fills the badge's min-width, but a
        // single-digit count ("8") is narrower than the 20px min-width, so
        // the leftover space gets split evenly instead of landing all on
        // the left - visibly shifting single-digit badges left of where
        // every 2+-digit badge's last digit lands. Anchoring the text
        // itself to the right edge makes every count - 1 digit or several -
        // share the same ones-place column, with no per-row margin needed.
        label.set_xalign(1.0f);

        // -1 is the "not visited yet" placeholder (see get_unread_count_for_item) -
        // matches on_badge_updated()'s handling of the same sentinel for
        // updates after creation.
        if (count == -1) {
            label.set_label("--");
            label.set_data("unread_count", 0);
            label.set_data("is_placeholder", true);
            label.set_visible(badge_type_enabled(is_source, item_id));
        } else {
            set_badge_count_text(label, count);
            label.set_data("unread_count", count);
            label.set_data("is_placeholder", false);
            label.set_visible(badge_type_enabled(is_source, item_id) && count > 0);
        }
        return label;
    }
    
    private void on_rss_source_added(RssSourceItemData source) {
        // Rebuild entire sidebar to maintain proper ordering
        manager.rebuild_sidebar();
    }
    
    private void on_rss_source_removed(string url) {
        // Rebuild entire sidebar
        manager.rebuild_sidebar();
    }

    private void on_podcast_subscription_added(SidebarItemData item) {
        // Rebuild entire sidebar to maintain alphabetical ordering - a
        // targeted append here always landed at the bottom, ignoring sort.
        manager.rebuild_sidebar();
    }

    // `label` is what screen readers say for the dot.
    private Gtk.Widget build_new_dot(string label) {
        var dot = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        dot.accessible_role = Gtk.AccessibleRole.IMG;
        dot.update_property_value({ Gtk.AccessibleProperty.LABEL }, { label });
        dot.add_css_class("sidebar-new-dot");
        dot.set_size_request(8, 8);
        dot.set_valign(Gtk.Align.CENTER);
        dot.set_halign(Gtk.Align.CENTER);
        dot.set_can_target(false);
        dot.set_visible(false);
        return dot;
    }

    private Gtk.Widget build_corner_dot(string label, bool visible) {
        var dot = build_new_dot(label);
        dot.add_css_class("sidebar-new-dot-corner");
        dot.set_halign(Gtk.Align.END);
        dot.set_valign(Gtk.Align.START);
        dot.set_visible(visible);
        return dot;
    }

    // The dot sits over the icon slot, not in it: a feed's slot is clipped to a circle.
    private Gtk.Widget overlay_corner_dot(Gtk.Widget icon_holder, Gtk.Widget dot) {
        var overlay = new Gtk.Overlay();
        overlay.set_child(icon_holder);
        overlay.set_valign(Gtk.Align.CENTER);
        overlay.add_overlay(dot);
        return overlay;
    }

    private void on_new_dot_updated(string item_id, bool has_new) {
        if (item_id == Managers.DailyBriefPage.CATEGORY_ID) {
            if (brief_new_dot != null) brief_new_dot.set_visible(has_new);
            return;
        }
        if (feed_new_dots.has_key(item_id)) {
            feed_new_dots.get(item_id).set_visible(has_new);
            update_header_dot("followed_sources");
        } else if (category_new_dots.has_key(item_id)) {
            category_new_dots.get(item_id).set_visible(has_new);
            update_header_dot("popular_categories");
        } else if (podcast_new_dots.has_key(item_id)) {
            podcast_new_dots.get(item_id).set_visible(has_new);
            update_header_dot("podcasts_entry");
            update_header_dot("podcast_shows");
        }
    }

    // Header dots only show while collapsed - the rows' own dots/pills cover it when expanded.
    private void update_header_dot(string section_id) {
        var header_dot = section_header_dots.get(section_id);
        if (header_dot == null) return;
        var expander = section_containers.get(section_id) as Adw.ExpanderRow;
        bool expanded = expander != null && expander.get_expanded();
        var indicators = new Gee.ArrayList<Gtk.Widget>();
        if (section_id == "popular_categories") {
            indicators.add_all(live_pill_widgets.values);
            indicators.add_all(category_new_dots.values);
        } else if (section_id == "followed_sources") {
            indicators.add_all(feed_new_dots.values);
        } else {
            indicators.add_all(podcast_new_dots.values);
        }
        bool active = false;
        foreach (var indicator in indicators) {
            if (indicator.get_visible()) { active = true; break; }
        }
        header_dot.set_visible(active && !expanded);
    }

    private void on_podcast_subscription_removed(string item_id) {
        // The last show going takes its (now empty) "Shows" list with it.
        if (podcast_subscription_rows.size <= 1 && podcast_subscription_rows.has_key(item_id)) {
            manager.rebuild_sidebar();
            return;
        }
        var expander = section_containers.get("podcast_shows") as Adw.ExpanderRow;
        var row = podcast_subscription_rows.get(item_id);
        if (expander != null && row != null) {
            expander.remove(row);
        }
        compact_sidebar.remove_item(item_id);
        podcast_subscription_rows.unset(item_id);
        icon_holders.unset(item_id);
        icon_keys_by_id.unset(item_id);
        badge_widgets.unset(item_id);
        podcast_new_dots.unset(item_id);
        update_header_dot("podcasts_entry");
        update_header_dot("podcast_shows");
    }

    // Removes every child of `container`. Has to go through the
    // container's own remove() rather than child.unparent() - unparent()
    // skips Box/ListBox's internal bookkeeping and corrupts later
    // append() calls.
    private void clear_children(Gtk.Widget container) {
        Gtk.Widget? child = container.get_first_child();
        while (child != null) {
            Gtk.Widget? next = child.get_next_sibling();
            if (container is Gtk.Box) {
                ((Gtk.Box) container).remove(child);
            } else if (container is Gtk.ListBox) {
                ((Gtk.ListBox) container).remove(child);
            } else {
                child.unparent();
            }
            child = next;
        }
    }

    private void on_rss_source_updated(RssSourceItemData source) {
        // Update icon for the RSS source
        string key = "rss:" + source.url;
        if (icon_holders.has_key(key)) {
            var holder = icon_holders.get(key);
            clear_children(holder);

            // Create and add new icon
            var new_icon = create_rss_icon_widget(source);
            holder.append(new_icon);
        }
        compact_sidebar.refresh_icon("rssfeed:" + source.url);
    }
    
    private void on_badge_updated(string item_id, int count, bool is_source) {
        if (badge_widgets.has_key(item_id)) {
            var badge = badge_widgets.get(item_id);
            if (badge is Gtk.Label) {
                var label = (Gtk.Label) badge;
                
                // Handle -1 as placeholder while waiting for initial metadata fetch
                if (count == -1) {
                    label.set_label("--");
                    label.set_data("unread_count", 0);
                    label.set_data("is_placeholder", true);
                    badge.set_visible(badge_type_enabled(is_source, item_id));
                } else {
                    set_badge_count_text(label, count);
                    label.set_data("unread_count", count);
                    label.set_data("is_placeholder", false);
                    badge.set_visible(badge_type_enabled(is_source, item_id) && count > 0);
                }
            }
        }
    }
    
    private void on_badge_updated_force(string item_id, int count, bool is_source) {
        // Force update badge even if showing placeholder (used to replace placeholder with final count)
        if (badge_widgets.has_key(item_id)) {
            var badge = badge_widgets.get(item_id);
            if (badge is Gtk.Label) {
                var label = (Gtk.Label) badge;
                set_badge_count_text(label, count);
                label.set_data("unread_count", count);
                label.set_data("is_placeholder", false);
                badge.set_visible(badge_type_enabled(is_source, item_id) && count > 0);
            }
        }
    }

    private void on_badge_placeholder_set(string item_id, bool is_source) {
        if (badge_widgets.has_key(item_id)) {
            var badge = badge_widgets.get(item_id);
            if (badge is Gtk.Label) {
                var label = (Gtk.Label) badge;
                label.set_label("--");
                label.set_data("is_placeholder", true);
                badge.set_visible(badge_type_enabled(is_source, item_id));
            }
        }
    }
    
    private void on_all_badges_refresh() {
        // Refresh all badges from current manager data
        // This updates both counts and visibility based on current preferences
        var sections = manager.get_sidebar_sections();
        foreach (var section in sections) {
            foreach (var item in section.items) {
                // Always update with the current count from the manager.
                // The item.unread_count is freshly computed by get_sidebar_sections()
                // so it reflects the actual unread state from ArticleStateStore.
                on_badge_updated(item.id, item.unread_count,
                                 item.item_type == SidebarItemType.RSS_SOURCE);
            }
        }
    }
    
    private void on_expanded_state_changed(string section_id, bool expanded) {
        // Update the expander's state with smooth libadwaita animation
        if (section_containers.has_key(section_id)) {
            var widget = section_containers.get(section_id);
            if (widget is Adw.ExpanderRow) {
                var exp = (Adw.ExpanderRow) widget;
                exp.set_expanded(expanded);
            } else {
                // Fallback for legacy containers
                widget.set_visible(expanded);
            }
        }
    }
    
    private void on_selection_changed(string? item_id) {
        compact_sidebar.select(item_id);

        // Clear previous selection
        if (currently_selected_widget != null) {
            currently_selected_widget.remove_css_class("selected");
            currently_selected_widget = null;
        }
        if (currently_selected_item_id != null) {
            set_badge_selected(currently_selected_item_id, false);
            currently_selected_item_id = null;
        }

        // Find and select new widget
        if (item_id != null) {
            // Search through all widgets to find the one with matching item_id
            find_and_select_widget(sidebar_list, item_id);
        }
    }

    private void find_and_select_widget(Gtk.Widget parent, string item_id) {
        // Check the node itself before descending. Walk with get_first_child/
        // get_next_sibling so we reach into any container type, including
        // Adw.ExpanderRow's internal structure that holds its added rows
        // (which isn't reachable via Gtk.ListBoxRow.get_child()).
        if (parent is Gtk.ListBoxRow) {
            var row = (Gtk.ListBoxRow) parent;
            string? stored_id = row.get_data<string>("item_id");
            if (stored_id != null && stored_id == item_id) {
                row.add_css_class("selected");
                currently_selected_widget = row;
                currently_selected_item_id = item_id;
                set_badge_selected(item_id, true);
                return;
            }
        } else if (parent is Gtk.Button) {
            var button = (Gtk.Button) parent;
            string? stored_id = button.get_data<string>("item_id");
            if (stored_id != null && stored_id == item_id) {
                button.add_css_class("selected");
                currently_selected_widget = button;
                currently_selected_item_id = item_id;
                set_badge_selected(item_id, true);
                return;
            }
        }

        Gtk.Widget? child = parent.get_first_child();
        while (child != null) {
            find_and_select_widget(child, item_id);
            child = child.get_next_sibling();
        }
    }
    
    public Adw.NavigationPage build_navigation_page(Adw.HeaderBar header, Adw.HeaderBar compact_header, int full_width, PodcastPlayerBar? podcast_player_bar = null) {
        var toolbar = new Adw.ToolbarView();
        toolbar.add_top_bar(header);
        toolbar.set_content(sidebar_scrolled);
        // Pinned to the sidebar's own bottom edge (same width as the
        // sidebar column, independent of the scrollable content above it):
        // the podcast mini-player (see PodcastPlayerBar, revealed only while
        // a podcast is playing) stacked on the fixed footer. The footer
        // always has its own separator; the wrapper only adds the raised
        // border/shadow while the player is open (.player-open), so a
        // hidden player leaves just the one line.
        var bottom = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        bottom.add_css_class("sidebar-bottom");
        if (podcast_player_bar != null) {
            var revealer = podcast_player_bar.revealer;
            // child-revealed too, so the shadow stays until the slide-down
            // animation finishes instead of vanishing as it starts.
            revealer.notify["reveal-child"].connect(() => { sync_player_open(revealer, bottom); });
            revealer.notify["child-revealed"].connect(() => { sync_player_open(revealer, bottom); });
            sync_player_open(revealer, bottom);
            bottom.append(revealer);
        }
        bottom.append(build_footer(podcast_player_bar));
        toolbar.add_bottom_bar(bottom);

        // Keeps its width while the pane narrows, so nothing reflows or holds the pane open.
        var full = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        full.append(toolbar);
        Paperboy.FixedSizeLayoutUtils.clip_to_width(full, full_width);

        modes.set_hhomogeneous(false);
        modes.set_transition_type(Gtk.StackTransitionType.CROSSFADE);
        modes.add_named(full, FULL);
        modes.add_named(compact_sidebar.build(compact_header), COMPACT);
        build_compact_footer(podcast_player_bar);

        sidebar_revealer.set_child(modes);
        sidebar_page = new Adw.NavigationPage(sidebar_revealer, "Categories");
        return sidebar_page;
    }

    public void set_compact(bool compact) {
        modes.set_visible_child_name(compact ? COMPACT : FULL);
    }

    private bool is_compact() {
        return modes.get_visible_child_name() == COMPACT;
    }

    private void build_compact_footer(PodcastPlayerBar? podcast_player_bar) {
        var notes = compact_sidebar.add_footer_button(_("Notes"), "document-edit-symbolic", null);
        notes.clicked.connect(() => { NotesBrowserDialog.show(window); });
        if (podcast_player_bar == null) return;

        // The player's controls don't fit here, so this opens the full sidebar with them.
        var now_playing = compact_sidebar.add_footer_button(_("Now Playing"), null, "nowplaying");
        now_playing.clicked.connect(() => {
            podcast_player_bar.revealer.set_reveal_child(true);
            expand_requested();
        });
        podcast_player_bar.bind_property("has-episode", now_playing, "sensitive", BindingFlags.SYNC_CREATE);
    }

    private static void sync_footer_active(Gtk.Widget button, bool active) {
        if (active) {
            button.add_css_class("selected");
        } else {
            button.remove_css_class("selected");
        }
    }

    private static void sync_player_open(Gtk.Revealer revealer, Gtk.Widget bottom) {
        if (revealer.get_reveal_child() || revealer.get_child_revealed()) {
            bottom.add_css_class("player-open");
        } else {
            bottom.remove_css_class("player-open");
        }
    }

    // Fixed strip under the scrollable list: Notes (a modal dialog, not a
    // category page, so it doesn't belong in the selectable list) stacked
    // over a button that slides the podcast mini-player in/out without
    // stopping playback.
    private Gtk.Widget build_footer(PodcastPlayerBar? podcast_player_bar) {
        var footer = new Gtk.Box(Gtk.Orientation.VERTICAL, 2);
        footer.add_css_class("sidebar-footer");

        var notes_icon = new Gtk.Image.from_icon_name("document-edit-symbolic");
        notes_icon.set_pixel_size(CategoryIconsUtils.SIDEBAR_ICON_SIZE);
        Gtk.Label notes_label;
        Gtk.Box notes_icon_holder;
        var notes_button = build_footer_row(notes_icon, _("Notes"), out notes_label, out notes_icon_holder);
        notes_button.clicked.connect(() => { NotesBrowserDialog.show(window); });
        footer.append(notes_button);

        if (podcast_player_bar != null) {
            // Fixed "Now Playing" label (the standard podcast-app term); the
            // row shows the list's selected highlight while the controls are
            // open instead of flipping its text between Show/Hide.
            // Bouncing bars in the unread-count badge column while audio is
            // actually playing (hidden while paused/stopped).
            var visualizer = new NowPlayingVisualizer();
            var playback = window.podcast_playback;
            visualizer.playing = playback.is_playing();
            playback.playback_state_changed.connect((is_playing) => {
                visualizer.playing = is_playing;
            });
            Gtk.Label player_label;
            Gtk.Box player_icon_holder;
            var player_button = build_footer_row(CategoryIconsUtils.create_category_icon("nowplaying"),
                _("Now Playing"), out player_label, out player_icon_holder, visualizer);
            footer_podcast_icon_holder = player_icon_holder;
            var revealer = podcast_player_bar.revealer;
            player_button.clicked.connect(() => {
                revealer.set_reveal_child(!revealer.get_reveal_child());
            });
            // Highlight follows the revealer either way it changes (this
            // button, a new episode revealing it, or the player's own close
            // button).
            revealer.notify["reveal-child"].connect(() => {
                sync_footer_active(player_button, revealer.get_reveal_child());
            });
            sync_footer_active(player_button, revealer.get_reveal_child());
            podcast_player_bar.bind_property("has-episode", player_button, "sensitive",
                BindingFlags.SYNC_CREATE);
            footer.append(player_button);
        }

        return footer;
    }

    // Full-width flat button laid out like build_item_row's rows (same
    // icon slot, margins and spacing) so the footer's icons and labels line
    // up with the list's columns above.
    private Gtk.Button build_footer_row(Gtk.Widget? icon, string text, out Gtk.Label label, out Gtk.Box icon_holder, Gtk.Widget? trailing = null) {
        var row_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, ROW_SPACING);
        row_box.add_css_class("sidebar-row-vspace");
        row_box.set_margin_start(ROW_INSET);
        row_box.set_margin_end(ROW_INSET);

        icon_holder = build_icon_slot();
        if (icon != null) icon_holder.append(icon);
        row_box.append(icon_holder);

        label = new Gtk.Label(text);
        label.set_xalign(0);
        label.set_hexpand(true);
        row_box.append(label);
        if (trailing != null) row_box.append(trailing);

        var button = new Gtk.Button();
        button.set_child(row_box);
        button.add_css_class("flat");
        button.add_css_class("sidebar-footer-row");
        return button;
    }

    public Adw.NavigationPage get_page() {
        return sidebar_page;
    }
    
    public void show() {
        sidebar_revealer.set_reveal_child(true);
    }
    
    public void hide() {
        sidebar_revealer.set_reveal_child(false);
    }
    
    public void toggle() {
        sidebar_revealer.set_reveal_child(!sidebar_revealer.get_reveal_child());
    }
    
    public bool is_visible() {
        return sidebar_revealer.get_reveal_child();
    }
    
    public void set_revealed(bool revealed) {
        sidebar_revealer.set_reveal_child(revealed);
    }
    
    public void update_icons_for_theme() {
        compact_sidebar.refresh_icons();

        if (footer_podcast_icon_holder != null) {
            clear_children(footer_podcast_icon_holder);
            var podcast_icon = CategoryIconsUtils.create_category_icon("nowplaying");
            if (podcast_icon != null) footer_podcast_icon_holder.append(podcast_icon);
        }

        // Rebuild icons for all tracked icon holders
        foreach (var entry in icon_holders.entries) {
            string id_key = entry.key;
            Gtk.Box holder = entry.value;

            clear_children(holder);

            // id != icon_key for podcast subscription rows and "Find
            // Podcasts" - without this lookup their icons vanished on
            // every theme change (resolved against an unknown id instead).
            string key = icon_keys_by_id.has_key(id_key) ? icon_keys_by_id.get(id_key) : id_key;

            // Recreate icon
            if (key.has_prefix("rss:")) {
                // RSS source icon
                string url = key.substring(4);
                var source_data = manager.get_rss_source_data(url);
                var new_icon = create_rss_icon_widget(source_data);
                holder.append(new_icon);
            } else {
                // Category icon
                var icon = CategoryIconsUtils.create_category_icon(key);
                if (icon != null) {
                    holder.append(icon);
                }
            }
        }
    }
    
    private void clear_sidebar() {
        clear_children(sidebar_list);
        compact_sidebar.clear();

        icon_holders.clear();
        icon_keys_by_id.clear();
        badge_widgets.clear();
        section_containers.clear();
        currently_selected_widget = null;
        podcast_subscription_rows.clear();
        podcast_new_dots.clear();
        feed_new_dots.clear();
        category_new_dots.clear();
        brief_new_dot = null;
        section_header_dots.clear();
        live_pill_widgets.clear();
    }
}
