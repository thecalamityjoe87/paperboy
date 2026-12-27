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
 * The sidebar as a narrow strip of icons, with the same sections and rows as the
 * full one. It follows the full sidebar's own widgets for dots, unread counts and
 * which sections are open, so SidebarView only has to keep those up to date.
 */
public class CompactSidebar : GLib.Object {
    public const int WIDTH = 72;
    private const int SECTION_ICON_SIZE = 16;
    private const int SECTION_ARROW_SIZE = 10;

    private unowned SidebarView view;
    private Gtk.Box list = new Gtk.Box(Gtk.Orientation.VERTICAL, 2);
    private Gtk.Box footer = new Gtk.Box(Gtk.Orientation.VERTICAL, 2);
    private Gee.HashMap<string, Gtk.Button> buttons = new Gee.HashMap<string, Gtk.Button>();
    // Icons to draw again when the theme changes, by item id.
    private Gee.HashMap<string, Gtk.Box> icon_holders = new Gee.HashMap<string, Gtk.Box>();
    private Gee.HashMap<string, SidebarItemData?> items = new Gee.HashMap<string, SidebarItemData?>();
    private Gtk.Button? selected = null;

    public CompactSidebar(SidebarView view) {
        this.view = view;
        list.add_css_class("compact-sidebar-list");
        footer.add_css_class("sidebar-footer");
    }

    public Gtk.Widget build(Adw.HeaderBar header) {
        var scroller = new Gtk.ScrolledWindow();
        scroller.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
        scroller.set_child(list);
        var viewport = scroller.get_child() as Gtk.Viewport;
        if (viewport != null) viewport.set_scroll_to_focus(false);

        var toolbar = new Adw.ToolbarView();
        toolbar.add_css_class("navigation-sidebar");
        toolbar.add_css_class("compact-sidebar");
        toolbar.add_top_bar(header);
        toolbar.set_content(scroller);
        toolbar.add_bottom_bar(footer);
        toolbar.set_size_request(WIDTH, -1);
        toolbar.set_halign(Gtk.Align.START);
        return toolbar;
    }

    public void clear() {
        for (var child = list.get_first_child(); child != null; child = list.get_first_child()) list.remove(child);
        foreach (string id in buttons.keys) {
            icon_holders.unset(id);
            items.unset(id);
        }
        buttons.clear();
        selected = null;
    }

    // `expander` is the full sidebar's section, null for the rows above the first one.
    public void add_section(SidebarSectionData section, Adw.ExpanderRow? expander, Gee.List<SidebarAction> actions) {
        var rows = list;
        if (expander != null) rows = add_group(list, expander, view.header_dot_for(section.section_id), section_icon(section.section_id));

        add_actions(rows, actions, true);
        Gtk.Box? shows = null;
        foreach (var item in section.items) {
            if (!item.id.has_prefix("podcastshow:")) {
                add_item(rows, item);
                continue;
            }
            if (shows == null) {
                var shows_expander = view.section_expander("podcast_shows");
                if (shows_expander == null) continue;
                shows = add_group(rows, shows_expander, view.header_dot_for("podcast_shows"), section_icon("podcast_shows"));
            }
            add_item(shows, item);
        }

        add_actions(rows, actions, false);
    }

    private void add_actions(Gtk.Box rows, Gee.List<SidebarAction> actions, bool on_top) {
        foreach (var action in actions) {
            if (action.on_top != on_top) continue;
            var icon = new Gtk.Image.from_icon_name(action.icon_name);
            icon.set_pixel_size(CategoryIconsUtils.SIDEBAR_ICON_SIZE);
            var button = build_button(icon, action.label);
            button.clicked.connect(() => action.run());
            rows.append(button);
        }
    }

    private static string section_icon(string section_id) {
        switch (section_id) {
            case "local_news_entry": return "mark-location-symbolic";
            case "popular_categories": return "view-grid-symbolic";
            case "followed_sources": return "application-rss+xml-symbolic";
            case "podcasts_entry": return "audio-input-microphone-symbolic";
            default: return "view-list-bullet-symbolic";
        }
    }

    // A section's icon and name, with an arrow for whether it's open.
    public static Gtk.Widget build_section_header(Adw.ExpanderRow expander, Gtk.Widget? dot, string icon_name) {
        var icon = new Gtk.Image.from_icon_name(icon_name);
        icon.set_pixel_size(SECTION_ICON_SIZE);

        var arrow = new Gtk.Image();
        arrow.set_pixel_size(SECTION_ARROW_SIZE);
        expander.bind_property("expanded", arrow, "icon-name", BindingFlags.SYNC_CREATE, (binding, from, ref to) => {
            to.set_string(from.get_boolean() ? "pan-down-symbolic" : "pan-end-symbolic");
            return true;
        });

        var top = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 2);
        top.set_halign(Gtk.Align.CENTER);
        // As wide as the arrow and its gap, to keep the icon centered.
        top.set_margin_start(SECTION_ARROW_SIZE + 2);
        top.append(with_dots(icon, dot, null));
        top.append(arrow);

        var name = new Gtk.Label(expander.get_title());
        name.add_css_class("compact-sidebar-section-name");
        // Long names wrap or get cut off instead of widening the strip.
        name.set_wrap(true);
        name.set_wrap_mode(Pango.WrapMode.WORD_CHAR);
        name.set_lines(2);
        name.set_ellipsize(Pango.EllipsizeMode.END);
        name.set_justify(Gtk.Justification.CENTER);
        name.set_max_width_chars(1);

        var header = new Gtk.Box(Gtk.Orientation.VERTICAL, 2);
        header.append(top);
        header.append(name);
        return header;
    }

    // A button that opens and closes a section, and the box for its rows.
    private Gtk.Box add_group(Gtk.Box parent, Adw.ExpanderRow expander, Gtk.Widget? dot, string icon_name) {
        var header = build_section_header(expander, dot, icon_name);
        var toggle = build_button(header, expander.get_title());
        header.set_halign(Gtk.Align.FILL);
        toggle.add_css_class("compact-sidebar-section");
        toggle.clicked.connect(() => { expander.set_expanded(!expander.get_expanded()); });
        parent.append(toggle);

        var rows = new Gtk.Box(Gtk.Orientation.VERTICAL, 2);
        var revealer = new Gtk.Revealer();
        revealer.set_transition_type(Gtk.RevealerTransitionType.SLIDE_DOWN);
        revealer.set_child(rows);
        expander.bind_property("expanded", revealer, "reveal-child", BindingFlags.SYNC_CREATE);
        parent.append(revealer);
        return rows;
    }

    private void add_item(Gtk.Box rows, SidebarItemData item) {
        var holder = build_icon(item);
        icon_holders.set(item.id, holder);
        items.set(item.id, item);

        string id = item.id;
        string title = item.title;
        var button = build_button(with_dots(holder, view.new_dot_for(id), view.live_pill_for(id)), title);
        button.set_data("item_id", id);
        button.query_tooltip.connect((x, y, keyboard, tooltip) => {
            int count = view.shown_unread_count(id);
            if (count <= 0) {
                tooltip.set_text(title);
            } else if (counts_episodes(id)) {
                tooltip.set_text(ngettext("%s, %d unplayed", "%s, %d unplayed", count).printf(title, count));
            } else {
                tooltip.set_text(ngettext("%s, %d unread", "%s, %d unread", count).printf(title, count));
            }
            return true;
        });
        view.connect_row(button, item);
        rows.append(button);
        buttons.set(id, button);
        if (item.is_selected) select(id);
    }

    // Podcast rows count unplayed episodes, the others unread articles.
    private bool counts_episodes(string id) {
        return id == Managers.PodcastLibraryManager.CATEGORY_ID || id.has_prefix("podcastshow:");
    }

    // At a fixed size, or a logo takes its image's own and gets squashed into an oval.
    private Gtk.Box build_icon(SidebarItemData item) {
        var holder = view.build_item_icon(item);
        int size = CategoryIconsUtils.SIDEBAR_SOURCE_ICON_SIZE;
        Paperboy.FixedSizeLayoutUtils.apply(holder, size, size);
        return holder;
    }

    private Gtk.Button build_button(Gtk.Widget content, string title) {
        content.set_halign(Gtk.Align.CENTER);
        content.set_valign(Gtk.Align.CENTER);
        var button = new Gtk.Button();
        button.set_child(content);
        button.set_can_focus(false);
        button.add_css_class("flat");
        button.add_css_class("sidebar-item-row");
        button.set_tooltip_text(title);
        button.update_property_value({ Gtk.AccessibleProperty.LABEL }, { title });
        return button;
    }

    // Copies of the full row's "new" dot and "Live"/"Open" pill, shown whenever those are.
    private static Gtk.Widget with_dots(Gtk.Widget icon, Gtk.Widget? new_dot, Gtk.Widget? live_pill) {
        if (new_dot == null && live_pill == null) return icon;
        var overlay = new Gtk.Overlay();
        overlay.set_child(icon);
        if (new_dot != null) overlay.add_overlay(follow_visibility(new_dot, "sidebar-new-dot", Gtk.Align.START));
        if (live_pill != null) {
            string css_class = live_pill.has_css_class("live-pill") ? "live-pill" : "market-open-pill";
            overlay.add_overlay(follow_visibility(live_pill, css_class, Gtk.Align.END));
        }
        return overlay;
    }

    private static Gtk.Widget follow_visibility(Gtk.Widget source, string css_class, Gtk.Align valign) {
        var dot = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        dot.add_css_class(css_class);
        dot.add_css_class("compact-sidebar-dot");
        dot.set_size_request(8, 8);
        dot.set_halign(Gtk.Align.END);
        dot.set_valign(valign);
        dot.set_can_target(false);
        source.bind_property("visible", dot, "visible", BindingFlags.SYNC_CREATE);
        return dot;
    }

    // A category glyph that isn't a row of its own.
    private Gtk.Widget track_icon(string id, string category) {
        var item = SidebarItemData() { id = id, title = "", icon_key = category, item_type = SidebarItemType.SPECIAL };
        var holder = build_icon(item);
        icon_holders.set("icon:" + id, holder);
        items.set("icon:" + id, item);
        return holder;
    }

    public Gtk.Button add_footer_button(string title, string? icon_name, string? category) {
        Gtk.Widget icon;
        if (category != null) {
            icon = track_icon(category, category);
        } else {
            var image = new Gtk.Image.from_icon_name(icon_name);
            image.set_pixel_size(CategoryIconsUtils.SIDEBAR_ICON_SIZE);
            icon = image;
        }
        var button = build_button(icon, title);
        footer.append(button);
        return button;
    }

    public void remove_item(string id) {
        var button = buttons.get(id);
        if (button == null) return;
        if (button == selected) selected = null;
        ((Gtk.Box) button.get_parent()).remove(button);
        buttons.unset(id);
        icon_holders.unset(id);
        items.unset(id);
    }

    public void select(string? id) {
        if (selected != null) selected.remove_css_class("selected");
        selected = id != null ? buttons.get(id) : null;
        if (selected != null) selected.add_css_class("selected");
    }

    public void refresh_icon(string id) {
        if (icon_holders.has_key(id)) view.fill_item_icon(icon_holders.get(id), items.get(id));
    }

    public void refresh_icons() {
        foreach (string id in icon_holders.keys) refresh_icon(id);
    }

    public Gtk.Widget? button_for(string id) {
        return buttons.get(id);
    }

    public Gtk.Widget? icon_for(string id) {
        return icon_holders.get(id);
    }
}
