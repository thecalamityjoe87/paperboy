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

    // The articles on the page, in the order their cards were placed: what the
    // reader's Previous and Next step through. One entry per article, keyed by
    // normalized URL, since My Feed can show the same article twice.
    public class ArticleSequence<T> : GLib.Object {
        private Gee.ArrayList<string> keys;
        private Gee.HashMap<string, T> items;

        public signal void changed();

        // Made here, not as field initializers: those run before T's copy and free
        // functions are set, so the map would hold items without owning them.
        public ArticleSequence() {
            keys = new Gee.ArrayList<string>();
            items = new Gee.HashMap<string, T>();
        }

        public int size {
            get { return keys.size; }
        }

        // False, and nothing changes, if the article is already in it.
        public bool add(string key, T item) {
            if (items.has_key(key)) return false;
            keys.add(key);
            items[key] = item;
            changed();
            return true;
        }

        public void clear() {
            if (keys.size == 0) return;
            keys.clear();
            items.clear();
            changed();
        }

        // The article `step` places from this one (-1 previous, 1 next): null past
        // either end, or if this one isn't in the sequence.
        public T? adjacent(string key, int step) {
            int index = keys.index_of(key);
            if (index < 0) return null;
            int target = index + step;
            if (target < 0 || target >= keys.size) return null;
            return items[keys[target]];
        }
    }
}
