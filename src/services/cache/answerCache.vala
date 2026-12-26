/*
 * Copyright (C) 2026  Isaac Joseph <calamityjoe87@gmail.com>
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

namespace Paperboy {
    // Answers from web services, kept on disk by address so the same question isn't
    // asked again too soon, and there's something to show when it can't be answered.
    // Safe to use from any thread.
    public class AnswerCache : GLib.Object {
        private const int64 PRUNE_AFTER_SECONDS = 30 * 24 * 60 * 60;
        private string folder;
        private int pruned = 0;

        // `name` is its folder in Paperboy's cache.
        public AnswerCache(string name) {
            folder = GLib.Path.build_filename(GLib.Environment.get_user_cache_dir(), "paperboy", name);
        }

        public string path_for(string url) {
            return GLib.Path.build_filename(folder, GLib.Checksum.compute_for_string(GLib.ChecksumType.SHA1, url) + ".json");
        }

        public bool is_fresh(string url, int64 max_age_seconds) {
            int64 age = age_of(path_for(url));
            return age >= 0 && age < max_age_seconds;
        }

        // However old it is. Null if there isn't one.
        public string? load(string url) {
            string? body = null;
            try {
                GLib.FileUtils.get_contents(path_for(url), out body);
            } catch (GLib.Error e) {
                return null;
            }
            return body;
        }

        public void store(string url, string body) {
            GLib.DirUtils.create_with_parents(folder, 0755);
            if (GLib.AtomicInt.compare_and_exchange(ref pruned, 0, 1)) prune();
            try {
                GLib.FileUtils.set_contents(path_for(url), body);
            } catch (GLib.Error e) {
                GLib.warning("AnswerCache: failed to store %s: %s", url, e.message);
            }
        }

        // In seconds. -1 if there's no such file, or the clock has been set back.
        private static int64 age_of(string path) {
            try {
                var info = GLib.File.new_for_path(path).query_info(GLib.FileAttribute.TIME_MODIFIED, GLib.FileQueryInfoFlags.NONE);
                return int64.max(-1, GLib.get_real_time() / 1000000 - info.get_modification_date_time().to_unix());
            } catch (GLib.Error e) {
                return -1;
            }
        }

        private void prune() {
            try {
                var dir = GLib.Dir.open(folder);
                string? name;
                while ((name = dir.read_name()) != null) {
                    string path = GLib.Path.build_filename(folder, name);
                    if (name.has_suffix(".json") && age_of(path) > PRUNE_AFTER_SECONDS) GLib.FileUtils.remove(path);
                }
            } catch (GLib.Error e) {
                GLib.warning("AnswerCache: failed to prune %s: %s", folder, e.message);
            }
        }
    }
}
