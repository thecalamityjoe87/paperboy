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

// The app's one spinner. Use this for every spinner instead of creating one.
//
// Adw.Spinner, not Gtk.Spinner: once hidden and shown again, Gtk.Spinner's CSS
// animation stayed frozen. This one animates whenever it's on screen, so there's
// nothing to start or stop: show and hide it, or whatever holds it.
public class SpinnerUtils : GLib.Object {
    // Centered at `size`, since Adw.Spinner otherwise grows to fill its space, up to 64 px.
    public static Adw.Spinner create(int size = 16) {
        var spinner = new Adw.Spinner();
        spinner.set_size_request(size, size);
        spinner.set_halign(Gtk.Align.CENTER);
        spinner.set_valign(Gtk.Align.CENTER);
        // Dimmed, but a little brighter than the dim-label text beside it (see style.css)
        spinner.add_css_class("spinner-dim");
        return spinner;
    }
}
