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

namespace Managers {

    // One article as it was given to the page, so Back can show the page again
    // without fetching it.
    public class RecordedArticle : GLib.Object {
        public ArticleItem item;
        public bool trending;

        public RecordedArticle(ArticleItem item, bool trending) {
            this.item = item;
            this.trending = trending;
        }
    }

    // A page in the Back/Forward history, and the spot on it you left.
    public class NavigationEntry : GLib.Object {
        public string page_id;
        // Which city, for Local News; null for every other page.
        public string? local_area_key;
        // The top card in view when you left (normalized URL), and how far its top sat
        // below the top of the view. Null at the top of the page, or with no cards.
        public string? anchor_url = null;
        public double anchor_offset = 0;
        // The plain scroll offset, for pages without article cards (Podcasts, Magazines).
        public double scroll_value = 0;
        // Times "Load more" was pressed, to bring the anchor card back.
        public int load_more_presses = 0;
        // The articles the page had, in the order it got them, to show again instead
        // of fetching. Null for pages built from what's stored here (Saved, History).
        public Gee.ArrayList<RecordedArticle>? articles = null;
        // A picture of the page as you left it, shown beside the current one during a swipe.
        public Gdk.Paintable? image = null;
        // The images its cards were showing, by image URL: Back and Forward give them
        // straight back to the rebuilt cards instead of loading them again.
        public Gee.HashMap<string, Gdk.Paintable>? pictures = null;

        public NavigationEntry(string page_id, string? local_area_key = null) {
            this.page_id = page_id;
            this.local_area_key = local_area_key;
        }

        public bool same_page(NavigationEntry other) {
            return page_id == other.page_id && local_area_key == other.local_area_key;
        }

        public void forget_position() {
            anchor_url = null;
            anchor_offset = 0;
            scroll_value = 0;
            load_more_presses = 0;
            articles = null;
            image = null;
            pictures = null;
        }
    }

    public delegate bool NavigationEntryFilter(NavigationEntry entry);

    // Back/Forward history, like a browser's: going to a page drops anything
    // ahead of the current one. Keeps the last MAX_ENTRIES pages.
    public class NavigationHistory : GLib.Object {
        public const int MAX_ENTRIES = 20;

        private Gee.ArrayList<NavigationEntry> entries = new Gee.ArrayList<NavigationEntry>();
        private int index = -1;

        public signal void changed();

        public NavigationEntry? current {
            owned get { return index >= 0 ? entries[index] : null; }
        }

        public bool can_go_back {
            get { return index > 0; }
        }

        public bool can_go_forward {
            get { return index >= 0 && index < entries.size - 1; }
        }

        public int size {
            get { return entries.size; }
        }

        // Arriving at a page any way but Back or Forward. Nothing changes for
        // the page you're already on (a refresh, or clicking it again).
        public void visit(NavigationEntry entry) {
            if (current != null && current.same_page(entry)) return;
            while (entries.size > index + 1) entries.remove_at(entries.size - 1);
            entries.add(entry);
            if (entries.size > MAX_ENTRIES) entries.remove_at(0);
            index = entries.size - 1;
            changed();
        }

        // The page `step` away (-1 back, 1 forward), without moving.
        public NavigationEntry? peek(int step) {
            int target = index + step;
            return target >= 0 && target < entries.size ? entries[target] : null;
        }

        // Pictures cost memory, so only pages a swipe or two away keep theirs.
        public void forget_images_beyond(int distance) {
            for (int i = 0; i < entries.size; i++) {
                int away = (i - index).abs();
                if (away > distance) entries[i].image = null;
                // A whole page of card images is a lot more: only the pages next door keep theirs.
                if (away > 1) entries[i].pictures = null;
            }
        }

        // Moves `step` pages (-1 back, 1 forward) and returns where it landed. Pages
        // `usable` rejects (a feed you've since removed) are dropped on the way.
        // Null, and no move, if there's nothing usable that way.
        public NavigationEntry? go(int step, NavigationEntryFilter? usable = null) {
            bool dropped = false;
            int target = index + step;
            while (target >= 0 && target < entries.size) {
                var entry = entries[target];
                if (usable == null || usable(entry)) {
                    index = target;
                    changed();
                    return entry;
                }
                entries.remove_at(target);
                dropped = true;
                // Dropping one before the current page shifts the current page down;
                // dropping one after it leaves the next candidate at the same index.
                if (step < 0) {
                    index--;
                    target = index + step;
                }
            }
            if (dropped) changed();
            return null;
        }
    }
}
