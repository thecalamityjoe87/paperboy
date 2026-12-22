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
        
        var items = new MenuBuilder();
        items.add(CheckIconUtils.icon_name(), _("Mark all as read"), () => { on_mark_all_read(); });
        items.add("edit-undo-symbolic", _("Mark all as unread"), () => { on_mark_all_unread(); });

        var source = Paperboy.RssSourceStore.get_instance().get_source_by_url(current_source_url);
        if (source != null) {
            string feed_key = Managers.NotificationManager.feed_key(source);
            string feed_name = source.get_display_name();
            bool notifying = window.prefs.feed_notifications_enabled(feed_key);
            items.add(notify_icon(notifying), notify_label(notifying), () => { on_set_notifications(feed_key, feed_name, !notifying); });
        }

        items.add("document-edit-symbolic", _("Rename"), () => {
            if (current_source_url.length > 0) FeedRenameDialog.present(window, window, current_source_url);
        });
        items.add_destructive("user-trash-symbolic", _("Remove this source"), () => { on_remove_source(); });
        items.build_for(widget).popup();
    }

    public void show_for_local_area(Gtk.Widget widget, LocalArea area) {
        var items = new MenuBuilder();
        items.add("document-edit-symbolic", _("Change location"), () => {
            LocationDialog.choose(window, area, (chosen) => {
                LocationDialog.save_areas(window, chosen, area.key);
            });
        });
        items.add_destructive("user-trash-symbolic", _("Remove location"), () => {
            var prefs = NewsPreferences.get_instance();
            prefs.remove_local_area(area.key);
            prefs.save_config();
            LocationDialog.refresh_local_news(window);
        });
        items.build_for(widget).popup();
    }

    public void show_for_category(Gtk.Widget widget, string category) {
        bool notifying = window.prefs.category_notifications_enabled(category);
        var items = new MenuBuilder();
        items.add(notify_icon(notifying), notify_label(notifying), () => { on_set_category_notifications(category, !notifying); });
        items.build_for(widget).popup();
    }

    private static string notify_icon(bool notifying) {
        return notifying ? "notifications-disabled-symbolic" : "preferences-system-notifications-symbolic";
    }

    private static string notify_label(bool notifying) {
        return notifying ? _("Stop notifying me") : _("Notify me");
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
