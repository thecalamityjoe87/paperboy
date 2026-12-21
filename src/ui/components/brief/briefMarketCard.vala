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
 * One index in the Daily Brief: its name and how far it moved. Smaller than
 * MarketIndexCard and without a graph, since the brief doesn't update.
 */
public class BriefMarketCard : GLib.Object {
    public static Gtk.Widget build(MarketIndexQuote quote) {
        bool is_up = quote.change_percent >= 0;
        var card = new Gtk.Box(Gtk.Orientation.VERTICAL, 4);
        card.add_css_class("brief-market-card");
        card.add_css_class(is_up ? "ticker-card-art-positive" : "ticker-card-art-negative");

        card.append(build_label(quote.display_name, "brief-market-name"));
        card.append(build_label("%s %'.2f%%".printf(is_up ? "▲" : "▼", quote.change_percent.abs()), is_up ? "brief-market-up" : "brief-market-down"));
        // The price is the fund's that tracks the index, not the index's own level.
        card.append(build_label("%s %s".printf(quote.symbol, MarketIndexCard.format_usd(quote.price)), "brief-market-price"));
        return card;
    }

    private static Gtk.Label build_label(string text, string css_class) {
        var label = new Gtk.Label(text);
        label.set_xalign(0);
        label.set_ellipsize(Pango.EllipsizeMode.END);
        label.add_css_class(css_class);
        return label;
    }
}
