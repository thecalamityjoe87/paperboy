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

/**
 * Builds the app's right-click and options menus. They look like the main menu
 * (a Gtk.PopoverMenu), whose own items can't have icons: the popover and its rows
 * have the same CSS names and classes, so they get the same styles.
 */
public class MenuBuilder : GLib.Object {
    public delegate void Activated();

    private Gtk.Box list = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);

    construct {
        list.add_css_class("menu-list");
    }

    public Gtk.Button add(string icon_name, string label, owned Activated on_activated) {
        var row = create_row(create_content(icon_name, label), (owned) on_activated);
        list.append(row);
        return row;
    }

    public void add_custom(Gtk.Widget content, owned Activated on_activated) {
        list.append(create_row(content, (owned) on_activated));
    }

    // In red, for removing something.
    public void add_destructive(string icon_name, string label, owned Activated on_activated) {
        add(icon_name, label, (owned) on_activated).add_css_class("menu-destructive");
    }

    // Changes a row made by add(), also in a menu that's already open.
    public static void set_item(Gtk.Button row, string icon_name, string label) {
        row.set_child(create_content(icon_name, label));
    }

    private static Gtk.Widget create_content(string icon_name, string text) {
        var content = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
        content.append(new Gtk.Image.from_icon_name(icon_name));
        var label = new Gtk.Label(text);
        label.set_xalign(0);
        content.append(label);
        return content;
    }

    // A row with any content, that closes its menu when clicked. Static, so its
    // handler holds nothing but `on_activated`, which must not hold the menu.
    private static Gtk.Button create_row(Gtk.Widget content, owned Activated on_activated) {
        var row = (Gtk.Button) GLib.Object.new(typeof(Gtk.Button), "css-name", "modelbutton");
        row.set_child(content);
        row.add_css_class("flat");
        row.clicked.connect((clicked) => {
            var popover = clicked.get_ancestor(typeof(Gtk.Popover)) as Gtk.Popover;
            if (popover != null) popover.popdown();
            on_activated();
        });
        return row;
    }

    // For a menu button.
    public Gtk.Popover build() {
        var popover = new Gtk.Popover();
        popover.add_css_class("menu");
        popover.set_child(list);
        return popover;
    }

    // Opens at (x, y) in `parent`, where it was clicked. Without them, an arrow points
    // at `parent`, to show what the menu is for.
    public Gtk.Popover build_for(Gtk.Widget parent, double x = -1, double y = -1) {
        var popover = build();
        popover.set_parent(parent);
        if (x >= 0 && y >= 0) {
            popover.set_has_arrow(false);
            popover.set_pointing_to({ (int) x, (int) y, 1, 1 });
        }
        return popover;
    }
}
