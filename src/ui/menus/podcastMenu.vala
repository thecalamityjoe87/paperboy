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

// Right-click menu for a podcast show - shared by PodcastCard/PodcastHeroCard
// (in the Podcasts view) and podcast sidebar subscription rows.
public class PodcastMenu : GLib.Object {
    public signal void play_requested();
    public signal void subscribe_requested();
    public signal void unsubscribe_requested();
    public signal void info_requested();
    public signal void notifications_toggled(bool enabled);
    public signal void mark_played_requested();

    // Opt-in "More info" item - only sidebar rows need it, since clicking a
    // PodcastCard/PodcastHeroCard already opens PodcastDetailDialog.
    public bool show_info_item { get; set; default = false; }

    // Opt-in notification toggle, also for sidebar rows; `notifying` is its current state.
    public bool show_notify_item { get; set; default = false; }
    public bool notifying { get; set; default = true; }

    // Whether the show this menu is for is already subscribed - governs
    // whether "Subscribe" or "Remove podcast" is shown, same one-menu-two-
    // states shape as ArticleMenu's save/remove-from-saved item.
    private bool is_subscribed;

    public PodcastMenu(bool subscribed) {
        is_subscribed = subscribed;
    }

    // Cards pass where they were clicked, sidebar rows don't (see MenuBuilder.build_for()).
    public Gtk.Popover create_popover(Gtk.Widget parent, double x = -1, double y = -1) {
        var items = new MenuBuilder();
        items.add("media-playback-start-symbolic", _("Play"), () => { play_requested(); });
        if (show_info_item) items.add("dialog-information-symbolic", _("More info"), () => { info_requested(); });
        if (is_subscribed) items.add(CheckIconUtils.icon_name(), _("Mark all as played"), () => { mark_played_requested(); });
        if (show_notify_item) {
            bool enable = !notifying;
            items.add(enable ? "preferences-system-notifications-symbolic" : "notifications-disabled-symbolic", enable ? _("Notify me") : _("Stop notifying me"), () => { notifications_toggled(enable); });
        }
        if (is_subscribed) items.add_destructive("user-trash-symbolic", _("Remove podcast"), () => { unsubscribe_requested(); });
        else items.add("list-add-symbolic", _("Subscribe"), () => { subscribe_requested(); });
        return items.build_for(parent, x, y);
    }
}
