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
 * Switches the sidebar between full, compact (a strip of icons) and hidden, from
 * the header's sidebar button, its right-click menu, the main menu and F9.
 */
public class SidebarModeController : GLib.Object {
    public const int FULL_WIDTH = 278;

    private unowned NewsWindow window;
    private Adw.OverlaySplitView split_view;
    private SidebarView view;
    private Gtk.Button toggle_button;
    private Adw.HeaderBar sidebar_header;
    private Adw.HeaderBar content_header;
    private Gtk.Button refresh_button;
    // The compact sidebar is too narrow for window buttons placed on the left.
    private Gtk.WindowControls left_controls = new Gtk.WindowControls(Gtk.PackType.START);

    public SidebarModeController(NewsWindow window, SidebarView view, Gtk.Button toggle_button,
                                 Adw.HeaderBar sidebar_header, Adw.HeaderBar content_header, Gtk.Button refresh_button) {
        this.window = window;
        this.split_view = window.split_view;
        this.view = view;
        this.toggle_button = toggle_button;
        this.sidebar_header = sidebar_header;
        this.content_header = content_header;
        this.refresh_button = refresh_button;

        ((Gtk.Box) toggle_button.get_parent()).prepend(left_controls);

        toggle_button.clicked.connect(toggle);
        var right_click = new Gtk.GestureClick();
        right_click.set_button(3);
        right_click.pressed.connect(show_menu);
        toggle_button.add_controller(right_click);
        var long_press = new Gtk.GestureLongPress();
        long_press.set_touch_only(true);
        long_press.pressed.connect(show_menu);
        toggle_button.add_controller(long_press);

        add_action("toggle-sidebar", "F9", toggle);
        add_action("hide-sidebar", "<Shift>F9", () => { split_view.show_sidebar = !split_view.show_sidebar; });

        left_controls.notify["empty"].connect(sync_headers);
        split_view.notify["show-sidebar"].connect(sync_headers);
        view.expand_requested.connect(() => { set_compact(false); });

        set_width(window.prefs.sidebar_compact ? CompactSidebar.WIDTH : FULL_WIDTH);
        view.set_compact(window.prefs.sidebar_compact);
        sync_headers();
    }

    private delegate void Handler();

    private void add_action(string name, string shortcut, owned Handler handler) {
        var action = new SimpleAction(name, null);
        action.activate.connect(() => handler());
        window.add_action(action);
        window.application.set_accels_for_action("win." + name, { shortcut });
    }

    private void toggle() {
        if (split_view.show_sidebar) set_compact(!window.prefs.sidebar_compact);
        else split_view.show_sidebar = true;
    }

    public void set_compact(bool compact) {
        split_view.show_sidebar = true;
        if (compact == window.prefs.sidebar_compact) return;
        window.prefs.sidebar_compact = compact;
        view.set_compact(compact);
        sync_headers();
        window.animation_manager.animate_value(split_view, split_view.get_max_sidebar_width(),
            compact ? CompactSidebar.WIDTH : FULL_WIDTH, set_width);
        window.layout_manager.update_main_content_size(true);
    }

    private void set_width(double width) {
        split_view.set_min_sidebar_width(width);
        split_view.set_max_sidebar_width(width);
    }

    private void show_menu() {
        bool shown = split_view.show_sidebar;
        bool compact = window.prefs.sidebar_compact;
        var menu = new MenuBuilder();
        if (!shown || compact) menu.add("sidebar-show-symbolic", _("Full Sidebar"), () => { set_compact(false); });
        if (!shown || !compact) menu.add("view-list-symbolic", _("Compact Sidebar"), () => { set_compact(true); });
        if (shown) menu.add("view-conceal-symbolic", _("Hide Sidebar"), () => { split_view.show_sidebar = false; });
        menu.build_for(toggle_button).popup();
    }

    // Refresh has no room in the compact sidebar and would vanish with a hidden one.
    private void sync_headers() {
        bool compact = window.prefs.sidebar_compact;
        bool shown = split_view.show_sidebar;
        var refresh_header = shown && !compact ? sidebar_header : content_header;
        if (!refresh_button.is_ancestor(refresh_header)) {
            var old_header = refresh_header == sidebar_header ? content_header : sidebar_header;
            if (refresh_button.is_ancestor(old_header)) old_header.remove(refresh_button);
            refresh_header.pack_start(refresh_button);
        }

        left_controls.set_visible(shown && compact && !left_controls.empty);

        if (!shown) toggle_button.set_tooltip_text(_("Show Sidebar"));
        else toggle_button.set_tooltip_text(compact ? _("Expand Sidebar") : _("Compact Sidebar"));
    }
}
