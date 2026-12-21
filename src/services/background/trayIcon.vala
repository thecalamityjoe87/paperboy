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

/*
 * The system tray icon: StatusNotifierItem for the icon and DBusMenu for its
 * menu. GTK4 has no tray API, so both protocols are spoken directly. KDE and
 * Ubuntu show these out of the box; plain GNOME needs the AppIndicator extension.
 */
namespace Paperboy {

    public delegate void TrayAction();

    public class TrayMenuItem : GLib.Object {
        public string label { get; private set; default = ""; }
        public bool separator { get; private set; default = false; }
        // What the item acts on, so two menus can be compared (see TrayMenu.set_items()).
        public string key { get; private set; default = ""; }
        private TrayAction? action = null;

        // With no action the item is a disabled heading.
        public TrayMenuItem(string label, string key = "", owned TrayAction? action = null) {
            this.label = label;
            this.key = key;
            this.action = (owned) action;
        }

        public TrayMenuItem.divider() {
            this.separator = true;
        }

        public bool enabled { get { return action != null; } }

        public void run() {
            if (action != null) action();
        }

        public bool same_as(TrayMenuItem other) {
            return label == other.label && key == other.key && separator == other.separator && enabled == other.enabled;
        }
    }

    [DBus (name = "com.canonical.dbusmenu")]
    public class TrayMenu : GLib.Object {
        private const string[] ALL_PROPERTIES = { "type", "label", "enabled", "visible" };

        private Gee.ArrayList<TrayMenuItem> items = new Gee.ArrayList<TrayMenuItem>();
        private int first_id = 1;
        // The menu before this one. Ids are never reused, so a click sent just before
        // an update still reaches the item that was clicked, not its replacement.
        private Gee.ArrayList<TrayMenuItem> previous_items = new Gee.ArrayList<TrayMenuItem>();
        private int previous_first_id = 1;
        private uint32 revision = 1;

        public uint32 version { get { return 3; } }
        public string status { owned get { return "normal"; } }
        public string text_direction { owned get; private set; default = "ltr"; }
        public string[] icon_theme_path { owned get { return {}; } }

        public signal void layout_updated(uint32 revision, int32 parent);
        // The menu is about to open: a chance to call set_items() first.
        [DBus (visible = false)]
        public signal void opening();

        [DBus (visible = false)]
        public void use_right_to_left() {
            text_direction = "rtl";
        }

        // False if the menu already looked like this.
        [DBus (visible = false)]
        public bool set_items(Gee.ArrayList<TrayMenuItem> new_items) {
            bool same = new_items.size == items.size;
            for (int i = 0; same && i < items.size; i++) same = items[i].same_as(new_items[i]);
            if (same) return false;

            previous_items = items;
            previous_first_id = first_id;
            first_id += items.size;
            items = new_items;
            revision++;
            layout_updated(revision, 0);
            return true;
        }

        private TrayMenuItem? find(int id) {
            if (id >= first_id && id < first_id + items.size) return items[id - first_id];
            if (id >= previous_first_id && id < previous_first_id + previous_items.size) return previous_items[id - previous_first_id];
            return null;
        }

        // An empty `names` asks for every property.
        private static GLib.Variant properties_of(TrayMenuItem? item, string[] names) {
            var builder = new GLib.VariantBuilder(new GLib.VariantType("a{sv}"));
            if (item == null) {
                // The root only says that it has children.
                if (names.length == 0 || "children-display" in names) builder.add("{sv}", "children-display", new GLib.Variant.string("submenu"));
                return builder.end();
            }
            foreach (string name in ALL_PROPERTIES) {
                if (names.length > 0 && !(name in names)) continue;
                var value = property_of(item, name);
                if (value != null) builder.add("{sv}", name, value);
            }
            return builder.end();
        }

        private static GLib.Variant? property_of(TrayMenuItem item, string name) {
            switch (name) {
                case "type": return new GLib.Variant.string(item.separator ? "separator" : "standard");
                // A single underscore would mark a keyboard shortcut.
                case "label": return new GLib.Variant.string(item.label.replace("_", "__"));
                case "enabled": return new GLib.Variant.boolean(item.separator || item.enabled);
                case "visible": return new GLib.Variant.boolean(true);
                default: return null;
            }
        }

        private static GLib.Variant layout_node(int id, GLib.Variant properties, GLib.Variant[] children) {
            var nodes = new GLib.VariantBuilder(new GLib.VariantType("av"));
            foreach (var child in children) nodes.add("v", child);
            return new GLib.Variant.tuple({ new GLib.Variant.int32(id), properties, nodes.end() });
        }

        public void get_layout(int32 parent_id, int32 recursion_depth, string[] property_names,
                out uint32 revision, [DBus (signature = "(ia{sv}av)")] out GLib.Variant layout) throws GLib.DBusError, GLib.IOError {
            revision = this.revision;
            if (parent_id != 0) {
                var item = find(parent_id);
                if (item == null) throw new GLib.DBusError.INVALID_ARGS("No menu item %d", parent_id);
                layout = layout_node(parent_id, properties_of(item, property_names), {});
                return;
            }
            GLib.Variant[] children = {};
            if (recursion_depth != 0) {
                for (int i = 0; i < items.size; i++) {
                    children += layout_node(first_id + i, properties_of(items[i], property_names), {});
                }
            }
            layout = layout_node(0, properties_of(null, property_names), children);
        }

        // No ids asks for every item.
        public void get_group_properties(int32[] ids, string[] property_names,
                [DBus (signature = "a(ia{sv})")] out GLib.Variant properties) throws GLib.DBusError, GLib.IOError {
            int32[] wanted = ids;
            if (wanted.length == 0) {
                for (int i = 0; i < items.size; i++) wanted += (int32) (first_id + i);
            }
            var builder = new GLib.VariantBuilder(new GLib.VariantType("a(ia{sv})"));
            foreach (int32 id in wanted) {
                var item = find(id);
                if (item == null && id != 0) continue;
                builder.add_value(new GLib.Variant.tuple({ new GLib.Variant.int32(id), properties_of(item, property_names) }));
            }
            properties = builder.end();
        }

        // Not named get_property(), which is GObject's own.
        [DBus (name = "GetProperty")]
        public GLib.Variant read_item_property(int32 id, string name) throws GLib.DBusError, GLib.IOError {
            var item = find(id);
            var value = item != null ? property_of(item, name) : null;
            if (value == null) throw new GLib.DBusError.INVALID_ARGS("No property %s on menu item %d", name, id);
            return value;
        }

        public void event(int32 id, string event_id, GLib.Variant data, uint32 timestamp) throws GLib.DBusError, GLib.IOError {
            if (event_id != "clicked") return;
            var item = find(id);
            if (item == null) throw new GLib.DBusError.INVALID_ARGS("No menu item %d", id);
            // Replies first: Quit closes this connection.
            GLib.Idle.add(() => {
                item.run();
                return GLib.Source.REMOVE;
            });
        }

        public void event_group([DBus (signature = "a(isvu)")] GLib.Variant events, out int32[] id_errors) throws GLib.DBusError, GLib.IOError {
            int32[] errors = {};
            for (size_t i = 0; i < events.n_children(); i++) {
                var entry = events.get_child_value(i);
                int32 id = entry.get_child_value(0).get_int32();
                try {
                    event(id, entry.get_child_value(1).get_string(), entry.get_child_value(2).get_variant(), entry.get_child_value(3).get_uint32());
                } catch (GLib.DBusError e) {
                    errors += id;
                }
            }
            id_errors = errors;
        }

        public bool about_to_show(int32 id) throws GLib.DBusError, GLib.IOError {
            uint32 before = revision;
            if (id == 0) opening();
            return revision != before;
        }

        public void about_to_show_group(int32[] ids, out int32[] updates_needed, out int32[] id_errors) throws GLib.DBusError, GLib.IOError {
            int32[] updated = {};
            foreach (int32 id in ids) if (about_to_show(id)) updated += id;
            updates_needed = updated;
            id_errors = {};
        }
    }

    [DBus (name = "org.kde.StatusNotifierItem")]
    public class TrayItem : GLib.Object {
        private string _icon_name;
        private string _icon_theme_path;
        private string? activation_token = null;

        public TrayItem(string icon_name, string icon_theme_path) {
            _icon_name = icon_name;
            _icon_theme_path = icon_theme_path;
        }

        public string category { owned get { return "ApplicationStatus"; } }
        public string id { owned get { return "paperboy"; } }
        public string title { owned get { return "Paperboy"; } }
        public string status { owned get { return "Active"; } }
        public int32 window_id { get { return 0; } }
        public string icon_name { owned get { return _icon_name; } }
        public string icon_theme_path { owned get { return _icon_theme_path; } }
        public GLib.ObjectPath menu { owned get { return new GLib.ObjectPath(TrayIcon.MENU_PATH); } }
        public bool item_is_menu { get { return false; } }

        // Tells the tray to read icon_name again.
        public signal void new_icon();

        [DBus (visible = false)]
        public void change_icon(string icon_name) {
            if (_icon_name == icon_name) return;
            _icon_name = icon_name;
            new_icon();
        }

        [DBus (visible = false)]
        public signal void activated();
        // Lets the window take focus on Wayland. Trays send one before every click, and
        // using it raises the window, so only take it for a click that should do that.
        [DBus (visible = false)]
        public string? take_activation_token() {
            return (owned) activation_token;
        }

        public void activate(int32 x, int32 y) throws GLib.DBusError, GLib.IOError { activated(); }
        public void secondary_activate(int32 x, int32 y) throws GLib.DBusError, GLib.IOError { activated(); }
        // Hosts show the menu themselves.
        public void context_menu(int32 x, int32 y) throws GLib.DBusError, GLib.IOError { }
        public void scroll(int32 delta, string orientation) throws GLib.DBusError, GLib.IOError { }
        public void provide_xdg_activation_token(string token) throws GLib.DBusError, GLib.IOError {
            activation_token = token.length > 0 ? token : null;
        }
    }

    public class TrayIcon : GLib.Object {
        public const string MENU_PATH = "/MenuBar";
        private const string ITEM_PATH = "/StatusNotifierItem";
        private const string WATCHER_PATH = "/StatusNotifierWatcher";
        private const string WATCHER_INTERFACE = "org.kde.StatusNotifierWatcher";

        public TrayItem item { get; private set; }
        public TrayMenu menu { get; private set; default = new TrayMenu(); }

        private string watcher_name;
        // Its own connection, since trays only drop an icon once its connection closes.
        private GLib.DBusConnection? connection = null;
        private uint watch_id = 0;
        private uint item_id = 0;
        private uint menu_id = 0;

        public TrayIcon(string icon_name, string icon_theme_path, string watcher_name = "org.kde.StatusNotifierWatcher") {
            item = new TrayItem(icon_name, icon_theme_path);
            this.watcher_name = watcher_name;
        }

        ~TrayIcon() {
            hide();
        }

        public void show() {
            if (connection != null) return;
            try {
                connection = new GLib.DBusConnection.for_address_sync(GLib.BusType.SESSION.get_address_sync(),
                    GLib.DBusConnectionFlags.AUTHENTICATION_CLIENT | GLib.DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
                item_id = connection.register_object(ITEM_PATH, item);
                menu_id = connection.register_object(MENU_PATH, menu);
            } catch (GLib.Error e) {
                GLib.warning("Tray icon unavailable: %s", e.message);
                hide();
                return;
            }
            // Registers again if the tray restarts or only starts later.
            watch_id = GLib.Bus.watch_name_on_connection(connection, watcher_name, GLib.BusNameWatcherFlags.NONE, (conn) => {
                register_with_watcher.begin(conn);
            }, null);
        }

        private async void register_with_watcher(GLib.DBusConnection conn) {
            try {
                // A path rather than a bus name: names would need an extra Flatpak permission.
                yield conn.call(watcher_name, WATCHER_PATH, WATCHER_INTERFACE, "RegisterStatusNotifierItem",
                    new GLib.Variant("(s)", ITEM_PATH), null, GLib.DBusCallFlags.NONE, -1, null);
            } catch (GLib.Error e) {
                GLib.warning("Couldn't add the tray icon: %s", e.message);
            }
        }

        public void hide() {
            if (watch_id != 0) GLib.Bus.unwatch_name(watch_id);
            watch_id = 0;
            if (connection == null) return;
            if (item_id != 0) connection.unregister_object(item_id);
            if (menu_id != 0) connection.unregister_object(menu_id);
            item_id = menu_id = 0;
            try {
                connection.close_sync();
            } catch (GLib.Error e) {
                GLib.debug("Tray icon: closing its connection failed: %s", e.message);
            }
            connection = null;
        }
    }
}
