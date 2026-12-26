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

using GLib;
using Gtk;
using Gdk;
using Adw;

/* 
 * Utility for creating category icons (both sidebar and header variants).
 * This mirrors the previous logic in `appWindow.vala` but centralizes it
 * so other modules can reuse the same icon-selection behavior.
 */

public class CategoryIconsUtils : GLib.Object {
    public const int SIDEBAR_ICON_SIZE = 22;
    // Followed RSS source favicons in the sidebar - kept larger than the
    // category glyphs since real-world favicons read as muddier/less
    // legible at the smaller size.
    public const int SIDEBAR_SOURCE_ICON_SIZE = 26;

    // Use centralized DataPaths helpers for file location logic

    private static bool is_dark_mode() {
        var sm = Adw.StyleManager.get_default();
        return sm != null ? sm.dark : false;
    }

    // Resolves a bundled "<name>-mono.svg" icon to its dark-mode "-white"
    // variant when appropriate. `filename` is the plain basename (e.g.
    // "markets-mono.svg"), not a full path. Exposed publicly so a one-off
    // icon built outside this class's own switch-per-category functions
    // (e.g. StocksTickerController's "Markets Today" section header) can
    // still resolve/refresh the correct themed path on a light/dark toggle.
    public static string? resolve_themed_icon_path(string filename) {
        string[] candidates = {
            GLib.Path.build_filename("icons", "symbolic", filename),
            GLib.Path.build_filename("icons", filename)
        };
        string? icon_path = null;
        foreach (var c in candidates) {
            icon_path = DataPathsUtils.find_data_file(c);
            if (icon_path != null) break;
        }
        if (icon_path == null) return null;

        if (is_dark_mode()) {
            string alt_name;
            if (filename.has_suffix(".svg") && filename.length > 4) {
                alt_name = filename.substring(0, filename.length - 4) + "-white.svg";
            } else {
                alt_name = filename + "-white.svg";
            }
            string? white_candidate = DataPathsUtils.find_data_file(GLib.Path.build_filename("icons", "symbolic", alt_name));
            if (white_candidate == null) white_candidate = DataPathsUtils.find_data_file(GLib.Path.build_filename("icons", alt_name));
            if (white_candidate != null) return white_candidate;
        }
        return icon_path;
    }

    // Rasterize an SVG at exactly SIDEBAR_ICON_SIZE * scale so it never
    // needs downscaling by GTK - a mismatched fixed render size is what
    // caused blurry icons at 100% display scale.
    private static void render_sidebar_icon_at_scale(Gtk.Image img, string path, int scale) {
        int render_size = SIDEBAR_ICON_SIZE * scale;
        string key = "pixbuf::file:%s::%dx%d".printf(path, render_size, render_size);
        var cached = ImageCache.get_global().get_or_load_file(key, path, render_size, render_size);
        if (cached == null) return;
        var tex = ImageCache.get_global().get_texture(key);
        if (tex != null) {
            try { img.set_from_paintable(tex); } catch (GLib.Error e) { }
        }
    }

    // The national category's icon: the edition country's flag
    // ("flags/flag-de-mono.svg", from lipis/flag-icons - see flags/LICENSE).
    private static string national_icon_file() {
        return "flags/flag-%s-mono.svg".printf(GoogleNewsUtils.country().down());
    }

    // Bundled "<name>-mono.svg" basename for a category's sidebar icon, or
    // null if it has none (then create_category_icon() uses a theme icon).
    public static string? icon_file_for(string cat) {
        switch (cat) {
            case "topten": return "topten-mono.svg";
            case Managers.DailyBriefPage.CATEGORY_ID: return "brief-mono.svg";
            case "frontpage": return "frontpage-mono.svg";
            case "myfeed": return "myfeed-mono.svg";
            case "saved": return "saved-mono.svg";
            case "history": return "history-mono.svg";
            case "magazines": return "magazine-mono.svg";
            case "podcasts": return "podcast-mono.svg";
            // Sidebar's "Discover Podcasts" row only - distinct from "podcasts"
            // above (used by subscription rows) so this icon swap doesn't
            // affect them.
            case "podcasts_discover": return "antenna-mono.svg";
            // Sidebar's "My Library" row and its page header.
            case "podcasts_library": return "library-mono.svg";
            // Sidebar footer's "Now Playing" row (podcast controls toggle).
            case "nowplaying": return "nowplaying-mono.svg";
            case "general": return "world-mono.svg";
            case "us": return national_icon_file();
            case "local_news": return "local-mono.svg";
            case "technology": return "technology-mono.svg";
            case "business": return "business-mono.svg";
            case "markets": return "markets-mono.svg";
            case "industries": return "industries-mono.svg";
            case "economics": return "economics-mono.svg";
            case "science": return "science-mono.svg";
            case "sports": return "sports-mono.svg";
            case "health": return "health-mono.svg";
            case "entertainment": return "entertainment-mono.svg";
            case "politics": return "politics-mono.svg";
            case "lifestyle": return "lifestyle-mono.svg";
            default: return null;
        }
    }

    // Full path of a category's dark glyph, whatever the theme. Null if it has none.
    public static string? dark_icon_path(string cat) {
        string? filename = icon_file_for(cat);
        return filename != null ? DataPathsUtils.find_data_file(GLib.Path.build_filename("icons", "symbolic", filename)) : null;
    }

    // Create a category icon widget for sidebar-sized use.
    public static Gtk.Widget? create_category_icon(string cat) {
        string? filename = icon_file_for(cat);

        if (filename != null) {
            string[] candidates = {
                GLib.Path.build_filename("icons", "symbolic", filename),
                GLib.Path.build_filename("icons", filename)
            };
            string? icon_path = null;
            foreach (var c in candidates) {
                icon_path = DataPathsUtils.find_data_file(c);
                if (icon_path != null) break;
            }

            if (icon_path != null) {
                string use_path = icon_path;
                if (is_dark_mode()) {
                    string alt_name;
                    if (filename.has_suffix(".svg")) {
                        if (filename.length > 4)
                            alt_name = filename.substring(0, filename.length - 4) + "-white.svg";
                        else
                            alt_name = filename + "-white.svg";
                    } else
                        alt_name = filename + "-white.svg";

                    string? white_candidate = null;
                    white_candidate = DataPathsUtils.find_data_file(GLib.Path.build_filename("icons", "symbolic", alt_name));
                    if (white_candidate == null) white_candidate = DataPathsUtils.find_data_file(GLib.Path.build_filename("icons", alt_name));
                    if (white_candidate != null) use_path = white_candidate;
                }

                var img = new Gtk.Image();
                render_sidebar_icon_at_scale(img, use_path, 1);
                img.set_pixel_size(SIDEBAR_ICON_SIZE);
                // Scale factor isn't reliable until the widget is attached to
                // a real display surface, so re-render once that's known -
                // fixes blurry icons on non-integer/100% scale monitors.
                img.realize.connect(() => {
                    int scale = img.get_scale_factor();
                    render_sidebar_icon_at_scale(img, use_path, scale > 0 ? scale : 1);
                });
                return img;
            }
        }

        string[] candidates;
        switch (cat) {
            case "topten":
                candidates = { "starred-symbolic", "emblem-favorite-symbolic", "non-starred-symbolic" };
                break;
            case "frontpage":
                candidates = { "go-home-symbolic", "applications-home-symbolic", "home-symbolic" };
                break;
            case "saved":
                candidates = { "user-bookmarks-symbolic", "bookmark-new-symbolic", "emblem-documents-symbolic" };
                break;
            case "history":
                candidates = { "document-open-recent-symbolic", "view-history-symbolic", "history-symbolic" };
                break;
            case "general":
                candidates = { "globe-symbolic", "emblem-web-symbolic" };
                break;
            case "us":
                candidates = { "mark-location-symbolic", "flag-symbolic", "map-symbolic" };
                break;
            case "local_news":
                candidates = { "mark-location-symbolic", "map-marker-symbolic", "map-symbolic" };
                break;
            case "technology":
                candidates = { "computer-symbolic", "applications-engineering-symbolic", "applications-system-symbolic" };
                break;
            case "business":
                // Use the specific business assets if present, otherwise fall back
                // to money/economics symbolic icons.
                candidates = { "business-symbolic", "economics-symbolic", "wealth-symbolic", "emblem-money-symbolic" };
                break;
            case "science":
                candidates = { "applications-science-symbolic", "utilities-science-symbolic", "view-list-symbolic" };
                break;
            case "sports":
                candidates = { "applications-games-symbolic", "emblem-favorite-symbolic" };
                break;
            case "health":
                candidates = { "face-smile-symbolic", "emblem-ok-symbolic", "help-about-symbolic" };
                break;
            case "entertainment":
                candidates = { "applications-multimedia-symbolic", "media-playback-start-symbolic", "emblem-videos-symbolic" };
                break;
            case "politics":
                candidates = { "emblem-system-symbolic", "preferences-system-symbolic", "emblem-important-symbolic" };
                break;
            case "lifestyle":
                candidates = { "org.gnome.Software-symbolic", "shopping-bag-symbolic", "emblem-favorite-symbolic", "preferences-desktop-personal-symbolic" };
                break;
            case "podcasts":
                candidates = { "podcast-symbolic", "folder-podcast-symbolic", "audio-x-generic-symbolic", "media-optical-symbolic" };
                break;
            case "notes":
                candidates = { "document-edit-symbolic", "text-editor-symbolic", "accessories-text-editor-symbolic" };
                break;
            case "magazines":
                candidates = { "x-office-document-symbolic", "emblem-documents-symbolic", "folder-documents-symbolic" };
                break;
            default:
                candidates = {};
                break;
        }
        var theme = Gtk.IconTheme.get_for_display(Gdk.Display.get_default());
        foreach (var candidate in candidates) {
            if (theme != null && theme.has_icon(candidate)) {
                var img = new Gtk.Image.from_icon_name(candidate);
                img.set_pixel_size(SIDEBAR_ICON_SIZE);
                return img;
            }
        }
        return null;
    }

    // Create a header-ready category icon using larger/bundled assets.
    public static Gtk.Widget? create_category_header_icon(string cat, int size) {
        string? filename = null;
        switch (cat) {
            // Not a real category - HeaderManager.update_category_icon()
            // passes this synthetic id while a global search is active, so
            // the header icon matches the "Search results" title instead of
            // whichever category was on screen before searching.
            case "search": filename = "search-mono.svg"; break;
            case "topten": filename = "topten-mono.svg"; break;
            case Managers.DailyBriefPage.CATEGORY_ID: filename = "brief-mono.svg"; break;
            case "frontpage": filename = "frontpage-mono.svg"; break;
            case "myfeed": filename = "myfeed-mono.svg"; break;
            case "saved": filename = "saved-mono.svg"; break;
            case "history": filename = "history-mono.svg"; break;
            case "magazines": filename = "magazine-mono.svg"; break;
            // Header only - subscription rows keep the mic icon (see
            // create_category_icon above).
            case "podcasts": filename = "antenna-mono.svg"; break;
            case "podcasts_library": filename = "library-mono.svg"; break;
            case "general": filename = "world-mono.svg"; break;
            case "us": filename = national_icon_file(); break;
            case "local_news": filename = "local-mono.svg"; break;
            case "technology": filename = "technology-mono.svg"; break;
            case "business": filename = "business-mono.svg"; break;
            case "science": filename = "science-mono.svg"; break;
            case "sports": filename = "sports-mono.svg"; break;
            case "health": filename = "health-mono.svg"; break;
            case "entertainment": filename = "entertainment-mono.svg"; break;
            case "politics": filename = "politics-mono.svg"; break;
            case "lifestyle": filename = "lifestyle-mono.svg"; break;
            default: filename = null; break;
        }

        if (filename != null) {
            string[] candidates = {
                GLib.Path.build_filename("icons", "symbolic", filename),
                GLib.Path.build_filename("icons", filename)
            };
            string? icon_path = null;
            foreach (var c in candidates) {
                icon_path = DataPathsUtils.find_data_file(c);
                if (icon_path != null) break;
            }

            if (icon_path != null) {
                string use_path = icon_path;
                if (is_dark_mode()) {
                    string alt_name;
                    if (filename.has_suffix(".svg")) {
                        if (filename.length > 4)
                            alt_name = filename.substring(0, filename.length - 4) + "-white.svg";
                        else
                            alt_name = filename + "-white.svg"; // Fallback
                    } else
                        alt_name = filename + "-white.svg";
                    string? white_candidate = null;
                    white_candidate = DataPathsUtils.find_data_file(GLib.Path.build_filename("icons", "symbolic", alt_name));
                    if (white_candidate != null) use_path = white_candidate;
                }
                if (use_path.has_suffix(".svg")) {
                    try {
                        // Rasterize SVG to a higher-resolution pixbuf to avoid
                        // blur on small sizes and when running on a HiDPI
                        // display, up through ~300% display scaling.
                        int render_size = size * 3;
                        string key_hi = "pixbuf::file:%s::%dx%d".printf(use_path, render_size, render_size);
                        var cached_hi = ImageCache.get_global().get_or_load_file(key_hi, use_path, render_size, render_size);
                        if (cached_hi != null) {
                            // Use cached texture instead of creating new one
                            var tex = ImageCache.get_global().get_texture(key_hi);
                            if (tex != null) {
                                var img = new Gtk.Image();
                                try { img.set_from_paintable(tex); } catch (GLib.Error e) { }
                                img.set_pixel_size(size);
                                img.add_css_class("header-category-icon");
                                return img;
                            }
                        }
                    } catch (GLib.Error e) {
                        // Fall back to pixbuf path below on error
                    }
                }

                string key_sz = "pixbuf::file:%s::%dx%d".printf(use_path, size, size);
                var cached_sz = ImageCache.get_global().get_or_load_file(key_sz, use_path, size, size);
                if (cached_sz != null) {
                    try {
                        // Use cached texture instead of creating new one
                        var tex = ImageCache.get_global().get_texture(key_sz);
                        if (tex != null) {
                            var img = new Gtk.Image();
                            try { img.set_from_paintable(tex); } catch (GLib.Error e) {
                                try { img.set_from_icon_name("application-rss+xml-symbolic"); } catch (GLib.Error ee) { }
                            }
                            img.add_css_class("header-category-icon");
                            return img;
                        }
                    } catch (GLib.Error e) { }
                }
            }
        }
        // Fallback to sidebar icon behavior for header if no header asset found
        return create_category_icon(cat);
    }
}
