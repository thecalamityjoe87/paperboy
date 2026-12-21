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

public class ArticleMenu : GLib.Object {
    public signal void open_in_app_requested(string url);
    public signal void open_in_browser_requested(string url);
    public signal void follow_source_requested(string url, string? source_name);
    public signal void save_for_later_requested(string url);
    public signal void share_requested(string url);
    public signal void mark_unread_requested(string url);

    private string article_url;
    private string? article_source_name;
    private bool is_saved;
    private bool is_viewed;
    private NewsWindow? parent_window;
    // Weak: the menu's rows hold this object.
    private GLib.WeakRef save_row;
    // Skippable for callers already showing the article in app (e.g. the
    // reader sheet's own options menu), where the option is a no-op.
    public bool show_view_in_app = true;
    public ArticleMenu(string url, string? source_name, bool saved, bool viewed, NewsWindow? window) {
        article_url = url;
        article_source_name = source_name;
        is_saved = saved;
        is_viewed = viewed;
        parent_window = window;
    }

    private MenuBuilder create_builder() {
        var items = new MenuBuilder();
        if (show_view_in_app) items.add("view-reveal-symbolic", _("View article in app"), () => { open_in_app_requested(article_url); });
        items.add("web-browser-symbolic", _("Open article in browser"), () => { open_in_browser_requested(article_url); });

        // Follow this source, or enable a built-in one that's switched off
        bool is_builtin = SourceManager.is_article_from_builtin(article_url);
        if (is_builtin && CardBuilder.is_source_followed(article_url)) {
            var row = items.add("emblem-default-symbolic", _("Built-in source"), () => {});
            row.set_sensitive(false);
            row.set_tooltip_text(_("This is a built-in source. You can enable or disable it in preferences."));
        } else {
            items.add("list-add-symbolic", is_builtin ? _("Enable built-in source") : _("Follow this source"), () => {
                follow_source_requested(article_url, article_source_name);
            });
        }

        save_row.set(items.add(save_icon(is_saved), save_label(is_saved), () => { save_for_later_requested(article_url); }));
        // Only for an article that's been read
        items.add("edit-undo-symbolic", _("Mark as unread"), () => { mark_unread_requested(article_url); }).set_sensitive(is_viewed);
        items.add("share-symbolic", _("Share this article"), () => { share_requested(article_url); });

        connect_saved_signals();
        return items;
    }

    private static string save_label(bool saved) {
        return saved ? _("Remove from saved") : _("Add to saved");
    }

    private static string save_icon(bool saved) {
        return saved ? "user-trash-symbolic" : "user-bookmarks-symbolic";
    }

    // The preview's options menu stays around while its article is saved or removed.
    private void connect_saved_signals() {
        if (parent_window == null || parent_window.article_state_store == null) return;
        parent_window.article_state_store.saved_article_added.connect((url) => { update_save_item(url, true); });
        parent_window.article_state_store.saved_article_removed.connect((url) => { update_save_item(url, false); });
    }

    private void update_save_item(string url, bool saved) {
        if (UrlUtils.normalize_article_url(url) != UrlUtils.normalize_article_url(article_url)) return;
        var row = save_row.get() as Gtk.Button;
        if (row != null) MenuBuilder.set_item(row, save_icon(saved), save_label(saved));
    }

    // For a menu button.
    public Gtk.Popover create_button_popover() {
        return create_builder().build();
    }

    public Gtk.Popover create_popover(Gtk.Widget parent, double x = -1, double y = -1) {
        return create_builder().build_for(parent, x, y);
    }
}
