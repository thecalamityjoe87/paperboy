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

namespace Paperboy {

    // Asks for permission to run without a window. Only Flatpak needs it: there the
    // desktop may stop apps that run in the background without asking.
    public class BackgroundPortal {
        public delegate void ResultFunc(bool allowed);

        private const string PORTAL_NAME = "org.freedesktop.portal.Desktop";
        private const string PORTAL_PATH = "/org/freedesktop/portal/desktop";

        public static bool is_sandboxed() {
            return GLib.FileUtils.test("/.flatpak-info", GLib.FileTest.EXISTS);
        }

        public static void request(GLib.DBusConnection? connection, string reason, owned ResultFunc callback) {
            if (!is_sandboxed()) {
                callback(true);
                return;
            }
            request_async.begin(connection, reason, (obj, res) => { callback(request_async.end(res)); });
        }

        private static async bool request_async(GLib.DBusConnection? connection, string reason) {
            if (connection == null) return false;
            // The answer arrives as a signal on a request object whose path is known beforehand.
            string token = "paperboy%u".printf(GLib.Random.next_int());
            string sender = connection.unique_name.substring(1).replace(".", "_");
            string request_path = "%s/request/%s/%s".printf(PORTAL_PATH, sender, token);
            bool allowed = false;
            bool answered = false;
            bool waiting = false;
            uint signal_id = connection.signal_subscribe(PORTAL_NAME, "org.freedesktop.portal.Request", "Response",
                request_path, null, GLib.DBusSignalFlags.NO_MATCH_RULE, (conn, name, path, iface, signal_name, parameters) => {
                uint32 response = parameters.get_child_value(0).get_uint32();
                var background = parameters.get_child_value(1).lookup_value("background", GLib.VariantType.BOOLEAN);
                allowed = response == 0 && background != null && background.get_boolean();
                answered = true;
                if (waiting) request_async.callback();
            });

            var options = new GLib.VariantBuilder(new GLib.VariantType("a{sv}"));
            options.add("{sv}", "handle_token", new GLib.Variant.string(token));
            options.add("{sv}", "reason", new GLib.Variant.string(reason));
            options.add("{sv}", "autostart", new GLib.Variant.boolean(false));
            try {
                yield connection.call(PORTAL_NAME, PORTAL_PATH, "org.freedesktop.portal.Background", "RequestBackground",
                    new GLib.Variant("(sa{sv})", "", options), null, GLib.DBusCallFlags.NONE, -1, null);
                if (!answered) {
                    waiting = true;
                    yield;
                }
            } catch (GLib.Error e) {
                // No such portal on this desktop, so nothing is there to stop the app either.
                GLib.debug("Background portal unavailable: %s", e.message);
                allowed = true;
            }
            connection.signal_unsubscribe(signal_id);
            return allowed;
        }
    }
}
