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

/**
 * SidebarMenu - Context menu for RSS sources in the sidebar
 */
public class SidebarMenu : GLib.Object {
    private NewsWindow window;
    
    private string current_source_url = "";
    private string current_source_name = "";
    
    public SidebarMenu(NewsWindow window) {
        this.window = window;
    }
    
    public void show_for_source(Gtk.Widget widget, string source_url, string source_name) {
        current_source_url = source_url;
        current_source_name = source_name;
        
        // Create popover with custom menu
        var popover = new Gtk.Popover();
        popover.add_css_class("paperboy-menu-popover");
        popover.set_parent(widget);
        popover.set_has_arrow(true);
        
        var menu_box = create_menu_box(popover);
        popover.set_child(menu_box);
        popover.popup();
    }
    
    public void show_for_local_area(Gtk.Widget widget, LocalArea area) {
        var popover = new Gtk.Popover();
        popover.add_css_class("paperboy-menu-popover");
        popover.set_parent(widget);
        popover.set_has_arrow(true);
        // Unowned alias for the closures below - see create_menu_box().
        unowned Gtk.Popover pop = popover;

        var menu_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        menu_box.add_css_class("menu");

        var change_btn = create_menu_item("document-edit-symbolic", _("Change location"));
        change_btn.clicked.connect(() => {
            pop.popdown();
            LocationDialog.choose(window, area, (chosen) => {
                LocationDialog.save_areas(window, chosen, area.key);
            });
        });
        menu_box.append(change_btn);

        var remove_btn = create_menu_item("user-trash-symbolic", _("Remove location"));
        remove_btn.add_css_class("destructive-action");
        remove_btn.clicked.connect(() => {
            pop.popdown();
            var prefs = NewsPreferences.get_instance();
            prefs.remove_local_area(area.key);
            prefs.save_config();
            LocationDialog.refresh_local_news(window);
        });
        menu_box.append(remove_btn);

        popover.set_child(menu_box);
        popover.popup();
    }

    public void show_for_category(Gtk.Widget widget, string category) {
        var popover = new Gtk.Popover();
        popover.add_css_class("paperboy-menu-popover");
        popover.set_parent(widget);
        popover.set_has_arrow(true);
        // Unowned alias for the closure below - see create_menu_box().
        unowned Gtk.Popover pop = popover;

        var menu_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        menu_box.add_css_class("menu");
        bool notifying = window.prefs.category_notifications_enabled(category);
        var notify_btn = create_notify_item(notifying);
        notify_btn.clicked.connect(() => {
            pop.popdown();
            on_set_category_notifications(category, !notifying);
        });
        menu_box.append(notify_btn);

        popover.set_child(menu_box);
        popover.popup();
    }

    private Gtk.Button create_notify_item(bool notifying) {
        return notifying
            ? create_menu_item("notifications-disabled-symbolic", _("Stop notifying me"))
            : create_menu_item("preferences-system-notifications-symbolic", _("Notify me"));
    }

    private Gtk.Box create_menu_box(Gtk.Popover popover) {
        // The closures use this unowned alias, never `popover`: Vala refs
        // captured parameters, and these buttons live inside the popover,
        // so a strong capture would keep every popover alive.
        unowned Gtk.Popover pop = popover;
        var menu_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        menu_box.add_css_class("menu");
        
        // Mark all as read
        var mark_read_btn = create_menu_item(CheckIconUtils.icon_name(), _("Mark all as read"));
        mark_read_btn.clicked.connect(() => {
            on_mark_all_read();
            pop.popdown();
        });
        menu_box.append(mark_read_btn);
        
        // Mark all as unread
        var mark_unread_btn = create_menu_item("edit-undo-symbolic", _("Mark all as unread"));
        mark_unread_btn.clicked.connect(() => {
            on_mark_all_unread();
            pop.popdown();
        });
        menu_box.append(mark_unread_btn);
        
        var source = Paperboy.RssSourceStore.get_instance().get_source_by_url(current_source_url);
        if (source != null) {
            string feed_key = Managers.NotificationManager.feed_key(source);
            string feed_name = source.get_display_name();
            bool notifying = window.prefs.feed_notifications_enabled(feed_key);
            var notify_btn = create_notify_item(notifying);
            notify_btn.clicked.connect(() => {
                pop.popdown();
                on_set_notifications(feed_key, feed_name, !notifying);
            });
            menu_box.append(notify_btn);
        }

        var rename_btn = create_menu_item("document-edit-symbolic", _("Rename"));
        rename_btn.clicked.connect(() => {
            pop.popdown();
            if (current_source_url.length > 0) {
                FeedRenameDialog.present(window, window, current_source_url);
            }
        });
        menu_box.append(rename_btn);
        
        // Remove this source
        var remove_btn = create_menu_item("user-trash-symbolic", _("Remove this source"));
        remove_btn.add_css_class("destructive-action");
        remove_btn.clicked.connect(() => {
            on_remove_source();
            pop.popdown();
        });
        menu_box.append(remove_btn);
        
        return menu_box;
    }
    
    private Gtk.Button create_menu_item(string icon_name, string label_text) {
        var btn = new Gtk.Button();
        btn.set_halign(Gtk.Align.FILL);
        btn.set_hexpand(true);

        var box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
        box.set_halign(Gtk.Align.FILL);
        box.set_hexpand(true);
        
        var icon = new Gtk.Image.from_icon_name(icon_name);
        var label = new Gtk.Label(label_text);
        label.set_xalign(0);
        label.set_halign(Gtk.Align.START);

        box.append(icon);
        box.append(label);

        btn.set_child(box);
        btn.add_css_class("flat");
        btn.add_css_class("menu-item");

        return btn;
    }
    
    private void on_set_notifications(string feed_key, string feed_name, bool enabled) {
        var prefs = window.prefs;
        prefs.set_feed_notifications_enabled(feed_key, enabled);
        if (!enabled) {
            window.show_toast(_("Notifications off for %s").printf(feed_name));
        } else if (prefs.notifications_enabled && prefs.notifications_rss) {
            window.show_toast(_("Notifications on for %s").printf(feed_name));
        } else {
            window.show_toast(_("RSS notifications are turned off in Preferences"));
        }
    }

    private void on_set_category_notifications(string category, bool enabled) {
        var prefs = window.prefs;
        string name = window.category_display_name_for(category);
        prefs.set_category_notifications_enabled(category, enabled);
        if (!enabled) {
            window.show_toast(_("Notifications off for %s").printf(name));
        } else if (prefs.notifications_enabled && prefs.notifications_categories) {
            window.show_toast(_("Notifications on for %s").printf(name));
        } else {
            window.show_toast(_("Category notifications are turned off in Preferences"));
        }
    }

    private void on_mark_all_read() {
        if (current_source_name.length == 0) {
            return;
        }
        
        if (window.sidebar_manager != null) {
            window.sidebar_manager.mark_all_read_for_source(current_source_name);
        }
        
        if (window.toast_manager != null) {
            window.toast_manager.show_toast(_("Marked all articles as read"));
        }
    }
    
    private void on_mark_all_unread() {
        if (current_source_name.length == 0) {
            return;
        }
        
        if (window.sidebar_manager != null) {
            window.sidebar_manager.mark_all_unread_for_source(current_source_name);
        }
        
        if (window.toast_manager != null) {
            window.toast_manager.show_toast(_("Marked all articles as unread"));
        }
    }
    
    private void on_remove_source() {
        if (current_source_url.length == 0) {
            return;
        }
        
        DialogUtils.confirm_destructive((Gtk.Window) window, _("Remove this source?"),
            _("Are you sure you want to remove \"%s\" and all of its articles?").printf(current_source_name), _("Remove"), () => {
            if (window.sidebar_manager != null) {
                window.sidebar_manager.remove_rss_source(current_source_url);
            }
            if (window.toast_manager != null) {
                window.toast_manager.show_toast(_("Feed removed"));
            }
        });
    }
}
