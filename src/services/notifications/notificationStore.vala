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
using Sqlite;

namespace Paperboy {

    /**
     * NotificationStore - remembers which feed articles and podcast episodes have
     * been seen, so each one is announced at most once, across restarts too.
     *
     * Separate from RssArticleCache, which is rewritten on every refresh and trimmed,
     * so an old article dropped from it would look new again. Items are grouped by
     * scope ("feed:<key>" or "podcast:<feed_id>").
     * Database location: ~/.local/share/paperboy/notifications.db
     */
    public class NotificationStore : GLib.Object {
        private const int64 DAY_SECONDS = 24 * 60 * 60;
        // Items gone from their feed this long are forgotten.
        private const int64 KEEP_SECONDS = 60 * DAY_SECONDS;

        private static NotificationStore? instance = null;
        private Sqlite.Database? db = null;

        public NotificationStore(string db_path) {
            if (Sqlite.Database.open(db_path, out db) != Sqlite.OK) {
                GLib.warning("NotificationStore: failed to open %s: %s", db_path, db.errmsg());
                db = null;
                return;
            }
            SqliteUtils.use_wal(db);
            bool ok = exec("""
                CREATE TABLE IF NOT EXISTS seen_scopes (
                    scope TEXT PRIMARY KEY,
                    seeded_at INTEGER NOT NULL
                );
                CREATE TABLE IF NOT EXISTS seen_items (
                    scope TEXT NOT NULL,
                    item_id TEXT NOT NULL,
                    last_seen INTEGER NOT NULL,
                    PRIMARY KEY (scope, item_id)
                ) WITHOUT ROWID;
                CREATE TABLE IF NOT EXISTS unopened_items (
                    scope TEXT NOT NULL,
                    item_id TEXT NOT NULL,
                    PRIMARY KEY (scope, item_id)
                ) WITHOUT ROWID;
                CREATE TABLE IF NOT EXISTS notified_scopes (
                    scope TEXT PRIMARY KEY
                );
                CREATE TABLE IF NOT EXISTS breaking_alerts (
                    title TEXT NOT NULL,
                    sent_at INTEGER NOT NULL
                );
            """);
            if (!ok) db = null;
        }

        public static NotificationStore get_instance() {
            if (instance == null) {
                var dir = GLib.Path.build_filename(GLib.Environment.get_user_data_dir(), "paperboy");
                GLib.DirUtils.create_with_parents(dir, 0755);
                instance = new NotificationStore(GLib.Path.build_filename(dir, "notifications.db"));
            }
            return instance;
        }

        /**
         * Records `item_ids` as seen and returns the ones that weren't before, in order.
         * The first non-empty call for a scope returns nothing: a feed that was just
         * added isn't news. Also returns nothing if the items can't be saved, since
         * they would be announced again on every refresh.
         *
         * A scope fed by several outlets passes one `seed_scope` for each, so the
         * first articles from a slow or newly enabled outlet aren't news either.
         */
        public Gee.ArrayList<string> record_new(string scope, Gee.Collection<string> item_ids,
                int64 now = GLib.get_real_time() / 1000000, string? seed_scope = null) {
            var none = new Gee.ArrayList<string>();
            if (db == null || item_ids.size == 0) return none;

            bool seeded = is_seeded(seed_scope ?? scope);
            var known = load_last_seen(scope, item_ids);
            var fresh = new Gee.ArrayList<string>();
            var to_write = new Gee.ArrayList<string>();
            var current = new Gee.HashSet<string>();
            foreach (var id in item_ids) {
                if (!current.add(id)) continue;
                if (!known.has_key(id)) {
                    fresh.add(id);
                    to_write.add(id);
                } else if (now - known[id] >= DAY_SECONDS) {
                    // Daily is precise enough for KEEP_SECONDS and skips a write on most refreshes.
                    to_write.add(id);
                }
            }
            if (seeded && to_write.size == 0) return none;

            if (!exec("BEGIN;")) return none;
            bool ok = true;
            foreach (var id in to_write) {
                ok = ok && run("INSERT OR REPLACE INTO seen_items (scope, item_id, last_seen) VALUES (?1, ?2, ?3);", scope, id, now);
            }
            if (!seeded) ok = ok && run("INSERT OR REPLACE INTO seen_scopes (scope, seeded_at) VALUES (?1, ?3);", seed_scope ?? scope, null, now);
            // After the writes above, so anything still in the feed is safe.
            ok = ok && run("DELETE FROM seen_items WHERE scope = ?1 AND last_seen < ?3;", scope, null, now - KEEP_SECONDS);
            if (!ok || !exec("COMMIT;")) {
                exec("ROLLBACK;");
                return none;
            }
            return seeded ? fresh : none;
        }

        // ---- New since the feed was last opened (the sidebar's dot) ----

        // Takes what record_new() returned. Anything it has since forgotten is dropped here too.
        public void add_unopened(string scope, Gee.Collection<string> item_ids) {
            if (db == null || item_ids.size == 0 || !exec("BEGIN;")) return;
            bool ok = true;
            foreach (var id in item_ids) {
                ok = ok && run("INSERT OR IGNORE INTO unopened_items (scope, item_id) VALUES (?1, ?2);", scope, id);
            }
            ok = ok && run("DELETE FROM unopened_items WHERE scope = ?1 AND item_id NOT IN (SELECT item_id FROM seen_items WHERE scope = ?1);", scope);
            if (!ok || !exec("COMMIT;")) exec("ROLLBACK;");
        }

        public Gee.ArrayList<string> get_unopened(string scope) {
            var ids = new Gee.ArrayList<string>();
            if (db == null) return ids;
            Sqlite.Statement stmt;
            if (db.prepare_v2("SELECT item_id FROM unopened_items WHERE scope = ?1;", -1, out stmt) != Sqlite.OK) return ids;
            stmt.bind_text(1, scope);
            while (stmt.step() == Sqlite.ROW) ids.add(stmt.column_text(0));
            return ids;
        }

        public void clear_unopened(string scope) {
            if (db == null) return;
            run("DELETE FROM unopened_items WHERE scope = ?1;", scope);
            run("DELETE FROM notified_scopes WHERE scope = ?1;", scope);
        }

        // Whether a notification was sent since the last clear_unopened().
        public bool was_notified(string scope) {
            return has_scope("notified_scopes", scope);
        }

        public void set_notified(string scope) {
            if (db != null) run("INSERT OR IGNORE INTO notified_scopes (scope) VALUES (?1);", scope);
        }

        // ---- Breaking news alerts already sent ----

        public void add_breaking_alert(string title, int64 now) {
            if (db == null) return;
            Sqlite.Statement stmt;
            if (db.prepare_v2("INSERT INTO breaking_alerts (title, sent_at) VALUES (?1, ?2);", -1, out stmt) == Sqlite.OK) {
                stmt.bind_text(1, title);
                stmt.bind_int64(2, now);
                if (stmt.step() != Sqlite.DONE) GLib.warning("NotificationStore: %s", db.errmsg());
            }
            exec("DELETE FROM breaking_alerts WHERE sent_at < " + (now - KEEP_SECONDS).to_string() + ";");
        }

        // Their headlines, for those sent after `since`. Ones dated past `now` (the
        // clock was wrong) are left out, or they'd count toward the limit for too long.
        public Gee.ArrayList<string> get_breaking_alerts(int64 since, int64 now) {
            var titles = new Gee.ArrayList<string>();
            if (db == null) return titles;
            Sqlite.Statement stmt;
            if (db.prepare_v2("SELECT title FROM breaking_alerts WHERE sent_at > ?1 AND sent_at <= ?2;", -1, out stmt) != Sqlite.OK) return titles;
            stmt.bind_int64(1, since);
            stmt.bind_int64(2, now);
            while (stmt.step() == Sqlite.ROW) titles.add(stmt.column_text(0));
            return titles;
        }

        // For an unfollowed feed or show; following it again starts over.
        public void forget_scope(string scope) {
            if (db == null) return;
            run("DELETE FROM seen_items WHERE scope = ?1;", scope);
            run("DELETE FROM seen_scopes WHERE scope = ?1;", scope);
            clear_unopened(scope);
        }

        public bool is_seeded(string scope) {
            return has_scope("seen_scopes", scope);
        }

        private bool has_scope(string table, string scope) {
            if (db == null) return false;
            Sqlite.Statement stmt;
            if (db.prepare_v2("SELECT 1 FROM " + table + " WHERE scope = ?1;", -1, out stmt) != Sqlite.OK) return false;
            stmt.bind_text(1, scope);
            return stmt.step() == Sqlite.ROW;
        }

        // Looks up just these ids: a busy category can have thousands stored.
        private Gee.HashMap<string, int64?> load_last_seen(string scope, Gee.Collection<string> item_ids) {
            var known = new Gee.HashMap<string, int64?>();
            Sqlite.Statement stmt;
            if (db.prepare_v2("SELECT last_seen FROM seen_items WHERE scope = ?1 AND item_id = ?2;", -1, out stmt) != Sqlite.OK) return known;
            stmt.bind_text(1, scope);
            foreach (var id in item_ids) {
                stmt.bind_text(2, id);
                if (stmt.step() == Sqlite.ROW) known.set(id, stmt.column_int64(0));
                stmt.reset();
            }
            return known;
        }

        private bool exec(string sql) {
            string? errmsg;
            if (db.exec(sql, null, out errmsg) == Sqlite.OK) return true;
            GLib.warning("NotificationStore: %s", errmsg);
            return false;
        }

        // ?1 is the scope, ?2 the item id and ?3 a timestamp; unused ones are skipped.
        private bool run(string sql, string scope, string? item_id = null, int64 timestamp = -1) {
            Sqlite.Statement stmt;
            if (db.prepare_v2(sql, -1, out stmt) != Sqlite.OK) {
                GLib.warning("NotificationStore: %s", db.errmsg());
                return false;
            }
            stmt.bind_text(1, scope);
            if (item_id != null) stmt.bind_text(2, item_id);
            if (timestamp >= 0) stmt.bind_int64(3, timestamp);
            if (stmt.step() == Sqlite.DONE) return true;
            GLib.warning("NotificationStore: %s", db.errmsg());
            return false;
        }
    }
}
