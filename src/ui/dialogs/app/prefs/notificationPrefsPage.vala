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

// Preferences > App > Notifications > "Feeds, categories, and podcasts": a switch
// for every followed feed, category and show, saying whether it notifies. Those that
// were on when the page opened come first.
public class NotificationPrefsPage : Adw.PreferencesPage {
    private Section feeds;
    private Section categories;
    private Section podcasts;
    private Adw.PreferencesGroup no_matches_group;

    private delegate void ToggledFunc(bool enabled);

    private class Entry {
        public Adw.SwitchRow row;
        public string name;
        public string sort_key;
        public bool was_enabled;
    }

    private class Section {
        public Adw.PreferencesGroup group = new Adw.PreferencesGroup();
        public Gee.ArrayList<Entry> entries = new Gee.ArrayList<Entry>();
    }

    public static Adw.NavigationPage build(NewsPreferences prefs) {
        var page = new NotificationPrefsPage(prefs);

        var search = new Gtk.SearchEntry();
        search.set_placeholder_text(_("Search feeds, categories, and podcasts…"));
        search.set_hexpand(true);
        search.search_changed.connect((entry) => page.filter(entry.get_text()));
        var clamp = new Adw.Clamp();
        clamp.set_child(search);
        clamp.set_margin_start(12);
        clamp.set_margin_end(12);
        clamp.set_margin_bottom(6);
        return PrefsRows.build_subpage(page, _("Feeds, categories, and podcasts"), clamp);
    }

    // How many can notify as things stand, e.g. "3 feeds · 2 categories · 30 podcasts".
    public static string summary(NewsPreferences prefs) {
        int n_feeds = 0;
        if (prefs.notifications_rss) {
            foreach (var source in Paperboy.RssSourceStore.get_instance().get_all_sources()) {
                if (prefs.feed_notifications_enabled(Managers.NotificationManager.feed_key(source))) n_feeds++;
            }
        }
        int n_categories = 0;
        if (prefs.notifications_categories) {
            foreach (var category in prefs.categories) {
                if (prefs.category_notifications_enabled(category)) n_categories++;
            }
        }
        int n_podcasts = 0;
        if (prefs.notifications_podcasts) {
            foreach (var sub in Paperboy.PodcastSubscriptionStore.get_instance().get_all_subscriptions()) {
                if (prefs.podcast_notifications_enabled(sub.feed_id)) n_podcasts++;
            }
        }
        string feeds_text = ngettext("%d feed", "%d feeds", n_feeds).printf(n_feeds);
        string podcasts_text = ngettext("%d podcast", "%d podcasts", n_podcasts).printf(n_podcasts);
        string categories_text = ngettext("%d category", "%d categories", n_categories).printf(n_categories);
        return feeds_text + " · " + categories_text + " · " + podcasts_text;
    }

    private NotificationPrefsPage(NewsPreferences prefs) {
        feeds = build_feeds_section(prefs);
        categories = build_categories_section(prefs);
        podcasts = build_podcasts_section(prefs);
        add(feeds.group);
        add(categories.group);
        add(podcasts.group);

        no_matches_group = new Adw.PreferencesGroup();
        no_matches_group.set_description(_("No matches"));
        no_matches_group.set_visible(false);
        add(no_matches_group);
    }

    // Static, as are the helpers below: a row's handler holding the page would keep both alive.
    private static Section build_feeds_section(NewsPreferences prefs) {
        var section = new Section();
        section.group.set_title(_("RSS feeds"));
        if (!prefs.notifications_rss) section.group.set_description(_("RSS notifications are turned off in Preferences"));
        foreach (var source in Paperboy.RssSourceStore.get_instance().get_all_sources()) {
            string key = Managers.NotificationManager.feed_key(source);
            add_entry(section, source.get_display_name(), PrefsRows.rss_source_icon(source), prefs.feed_notifications_enabled(key),
                (enabled) => prefs.set_feed_notifications_enabled(key, enabled));
        }
        show_entries(section, prefs.notifications_rss);
        return section;
    }

    private static Section build_categories_section(NewsPreferences prefs) {
        var section = new Section();
        section.group.set_title(_("Categories"));
        if (!prefs.notifications_categories) section.group.set_description(_("Category notifications are turned off in Preferences"));
        foreach (var category in prefs.categories) {
            string id = category;
            add_entry(section, CategoryManager.get_category_display_name(id), CategoryIconsUtils.create_category_icon(id),
                prefs.category_notifications_enabled(id), (enabled) => prefs.set_category_notifications_enabled(id, enabled));
        }
        show_entries(section, prefs.notifications_categories);
        return section;
    }

    private static Section build_podcasts_section(NewsPreferences prefs) {
        var section = new Section();
        section.group.set_title(_("Podcasts"));
        if (!prefs.notifications_podcasts) section.group.set_description(_("Podcast notifications are turned off in Preferences"));
        foreach (var sub in Paperboy.PodcastSubscriptionStore.get_instance().get_all_subscriptions()) {
            int64 feed_id = sub.feed_id;
            add_entry(section, sub.title, PrefsRows.favicon_image(sub.image_url), prefs.podcast_notifications_enabled(feed_id),
                (enabled) => prefs.set_podcast_notifications_enabled(feed_id, enabled));
        }
        show_entries(section, prefs.notifications_podcasts);
        return section;
    }

    private static void add_entry(Section section, string name, Gtk.Widget? icon, bool enabled, owned ToggledFunc on_toggled) {
        var entry = new Entry();
        entry.name = name.casefold();
        entry.sort_key = entry.name.collate_key();
        entry.was_enabled = enabled;

        var row = new Adw.SwitchRow();
        // The title is parsed as markup
        row.set_title(GLib.Markup.escape_text(name));
        if (icon != null) row.add_prefix(icon);
        row.set_active(enabled);
        row.notify["active"].connect((obj, pspec) => on_toggled(((Adw.SwitchRow) obj).get_active()));
        entry.row = row;
        section.entries.add(entry);
    }

    private static void show_entries(Section section, bool category_on) {
        section.entries.sort((a, b) => {
            if (a.was_enabled != b.was_enabled) return a.was_enabled ? -1 : 1;
            return GLib.strcmp(a.sort_key, b.sort_key);
        });
        foreach (var entry in section.entries) {
            entry.row.set_sensitive(category_on);
            section.group.add(entry.row);
        }
        section.group.set_visible(section.entries.size > 0);
    }

    private void filter(string text) {
        string query = text.strip().casefold();
        bool any = false;
        foreach (var section in new Section[] { feeds, categories, podcasts }) {
            bool any_here = false;
            foreach (var entry in section.entries) {
                bool matches = entry.name.contains(query);
                entry.row.set_visible(matches);
                any_here = any_here || matches;
            }
            section.group.set_visible(any_here);
            any = any || any_here;
        }
        no_matches_group.set_visible(!any);
    }
}
