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

using Sqlite;
using GLib;

/*
* RssSourceStore manages custom RSS sources in a SQLite database.
* Database location: ~/.local/share/paperboy/sources.db
*/

namespace Paperboy {

    public class RssSourceStore : GLib.Object {
        // Signals emitted when sources are added/removed/updated so UI can react
        public signal void source_added(Paperboy.RssSource source);
        public signal void source_removed(Paperboy.RssSource source);
        public signal void source_updated(Paperboy.RssSource source);
        // A followed feed was fetched and parsed, by any view or background refresh.
        // `in_feed_page` is true if it was the feed's own page that loaded it.
        public signal void items_loaded(Paperboy.RssSource source, Gee.List<ArticleItem> items, bool in_feed_page);
        private static RssSourceStore? instance = null;
        private Sqlite.Database? db = null;
        private string db_path;
        
        // Cache for get_all_sources() to prevent repeated database queries
        private Gee.ArrayList<RssSource>? cached_sources = null;

        private RssSourceStore() {
            db_path = get_database_path();
            init_database();
            
            // Invalidate cache when sources change
            source_added.connect(() => { cached_sources = null; });
            source_removed.connect(() => { cached_sources = null; });
            source_updated.connect(() => { cached_sources = null; });
        }

        public static RssSourceStore get_instance() {
            if (instance == null) {
                instance = new RssSourceStore();
            }
            return instance;
        }

        private string get_database_path() {
            var data_dir = GLib.Environment.get_user_data_dir();
            var paperboy_dir = GLib.Path.build_filename(data_dir, "paperboy");

            // Ensure directory exists
            GLib.DirUtils.create_with_parents(paperboy_dir, 0755);

            return GLib.Path.build_filename(paperboy_dir, "sources.db");
        }

        private void init_database() {
            int rc = Sqlite.Database.open(db_path, out db);
            if (rc != Sqlite.OK) {
                GLib.critical("Failed to open database: %s", db.errmsg());
                db = null;
                return;
            }
            SqliteUtils.use_wal(db);

            // Create the rss_sources table if it doesn't exist
            string create_table = """
                CREATE TABLE IF NOT EXISTS rss_sources (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    name TEXT NOT NULL,
                    url TEXT NOT NULL UNIQUE,
                    icon_filename TEXT,
                    favicon_url TEXT,
                    original_url TEXT,
                    created_at INTEGER NOT NULL,
                    last_fetched_at INTEGER DEFAULT 0
                );
            """;

            string errmsg;
            rc = db.exec(create_table, null, out errmsg);
            if (rc != Sqlite.OK) {
                GLib.critical("Failed to create rss_sources table: %s", errmsg);
            }

            // Add favicon_url column if it doesn't exist (for existing databases)
            string add_column = "ALTER TABLE rss_sources ADD COLUMN favicon_url TEXT;";
            rc = db.exec(add_column, null, out errmsg);
            // Only ignore "duplicate column" errors; log other errors
            if (rc != Sqlite.OK && errmsg != null && !errmsg.down().contains("duplicate column")) {
                GLib.warning("Failed to add favicon_url column: %s", errmsg);
            }

            // Add original_url column if it doesn't exist (for existing databases)
            string add_original_url = "ALTER TABLE rss_sources ADD COLUMN original_url TEXT;";
            rc = db.exec(add_original_url, null, out errmsg);
            // Only ignore "duplicate column" errors; log other errors
            if (rc != Sqlite.OK && errmsg != null && !errmsg.down().contains("duplicate column")) {
                GLib.warning("Failed to add original_url column: %s", errmsg);
            }

            // Add podcast_feed_url/podcast_checked_at columns if they don't
            // exist (for existing databases) - podcast_feed_url NULL means
            // "no separate podcast feed found (or not yet checked)" (see
            // set_podcast_feed_url()/FeedUpdateManager).
            string add_podcast_feed_url = "ALTER TABLE rss_sources ADD COLUMN podcast_feed_url TEXT;";
            rc = db.exec(add_podcast_feed_url, null, out errmsg);
            if (rc != Sqlite.OK && errmsg != null && !errmsg.down().contains("duplicate column")) {
                GLib.warning("Failed to add podcast_feed_url column: %s", errmsg);
            }

            string add_podcast_checked_at = "ALTER TABLE rss_sources ADD COLUMN podcast_checked_at INTEGER DEFAULT 0;";
            rc = db.exec(add_podcast_checked_at, null, out errmsg);
            if (rc != Sqlite.OK && errmsg != null && !errmsg.down().contains("duplicate column")) {
                GLib.warning("Failed to add podcast_checked_at column: %s", errmsg);
            }

            // How many candidate podcasts were found for this site (see
            // FeedUpdateManager.try_podcastindex_name_search()) - lets
            // HeaderManager label the button "Browse Podcasts" when there's
            // more than one, without a live PodcastIndex search on every
            // header refresh.
            string add_podcast_candidate_count = "ALTER TABLE rss_sources ADD COLUMN podcast_candidate_count INTEGER DEFAULT 1;";
            rc = db.exec(add_podcast_candidate_count, null, out errmsg);
            if (rc != Sqlite.OK && errmsg != null && !errmsg.down().contains("duplicate column")) {
                GLib.warning("Failed to add podcast_candidate_count column: %s", errmsg);
            }

            string add_custom_name = "ALTER TABLE rss_sources ADD COLUMN custom_name TEXT;";
            rc = db.exec(add_custom_name, null, out errmsg);
            if (rc != Sqlite.OK && errmsg != null && !errmsg.down().contains("duplicate column")) {
                GLib.warning("Failed to add custom_name column: %s", errmsg);
            }

            // Refresh-scheduling state (see FeedUpdateManager).
            string[] schedule_columns = {
                "last_changed_at INTEGER DEFAULT 0",
                "failure_count INTEGER DEFAULT 0",
                "last_failure_at INTEGER DEFAULT 0"
            };
            foreach (string column in schedule_columns) {
                rc = db.exec("ALTER TABLE rss_sources ADD COLUMN " + column + ";", null, out errmsg);
                if (rc != Sqlite.OK && errmsg != null && !errmsg.down().contains("duplicate column")) {
                    GLib.warning("Failed to add schedule column (%s): %s", column, errmsg);
                }
            }
        }

        // Records the result of a homepage feed-autodiscovery pass (see
        // FeedUpdateManager.maybe_check_for_podcast_feed()) - always stamps
        // podcast_checked_at (even when nothing was found), so that
        // rate-limit actually skips re-checking every refresh cycle.
        // candidate_count is how many real matches were found in total (the
        // <link>-tag and Apple Podcasts id strategies only ever find one, so
        // they always pass 1; only the PodcastIndex name-search fallback can
        // find more).
        public void set_podcast_feed_url(string source_url, string? podcast_feed_url, int candidate_count = 1) {
            if (db == null) return;

            string sql = "UPDATE rss_sources SET podcast_feed_url = ?, podcast_checked_at = ?, podcast_candidate_count = ? WHERE url = ?;";
            Sqlite.Statement stmt;
            int rc = db.prepare_v2(sql, -1, out stmt);
            if (rc != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return;
            }
            if (podcast_feed_url != null) stmt.bind_text(1, podcast_feed_url); else stmt.bind_null(1);
            stmt.bind_int64(2, GLib.get_real_time() / 1000000);
            stmt.bind_int(3, candidate_count);
            stmt.bind_text(4, source_url);
            if (stmt.step() != Sqlite.DONE) {
                GLib.warning("Failed to update podcast_feed_url: %s", db.errmsg());
                return;
            }
            cached_sources = null;

            // May run off the main thread - safe to emit since listeners only schedule an Idle.add().
            var updated = get_source_by_url(source_url);
            if (updated != null) source_updated(updated);
        }

        // `fetch_logo` is false when the caller looks up a better logo itself.
        public bool add_source(string name, string url, string? icon_filename = null, bool fetch_logo = true) {
            if (db == null) {
                GLib.warning("Database not initialized");
                return false;
            }

            // Normalize URL for comparison
            string normalized_url = normalize_feed_url(url);

            // Check if source already exists by normalized URL
            if (source_exists_normalized(normalized_url)) {
                GLib.warning("RSS source with URL already exists: %s", url);
                return false;
            }

            // Check if source with same name already exists
            if (source_exists_by_name(name)) {
                GLib.warning("RSS source with name already exists: %s", name);
                return false;
            }

            string sql = """
                INSERT INTO rss_sources (name, url, icon_filename, created_at)
                VALUES (?, ?, ?, ?);
            """;

            Sqlite.Statement stmt;
            int rc = db.prepare_v2(sql, -1, out stmt);
            if (rc != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return false;
            }

            stmt.bind_text(1, name);
            stmt.bind_text(2, url);
            if (icon_filename != null) {
                stmt.bind_text(3, icon_filename);
            } else {
                stmt.bind_null(3);
            }
            stmt.bind_int64(4, GLib.get_real_time() / 1000000); // Convert to seconds

            rc = stmt.step();
            if (rc != Sqlite.DONE) {
                GLib.warning("Failed to insert RSS source: %s", db.errmsg());
                return false;
            }

            // Fetch the inserted source and emit a signal so UI can update
            var added = get_source_by_url(url);
            if (added != null) {
                source_added(added); 
            }
            if (!fetch_logo) return true;

            // Best-effort: write per-source metadata so user-provided display
            // names appear in `source_info/*.json`. We attempt to derive a host
            // key from the feed URL and use a favicon fallback for logo_url.
            // However, avoid persisting domain-only fallbacks: if the provided
            // `name` equals the host (or host without www) then it was likely
            // an inferred fallback and we should not write metadata here. The
            // discovery flow (caller) will write proper metadata when available.
            try {
                string? host = UrlUtils.extract_host_from_url(url);
                string? logo_url = null;
                if (host != null && host.length > 0) {
                    string host_no_www = host.replace("www.", "");
                    bool name_is_host_fallback = (name == host) || (name == host_no_www) || (name == url);
                    if (!name_is_host_fallback) {
                        logo_url = "https://" + host + "/favicon.ico";
                        try {
                            SourceMetadata.update_index_and_fetch(host, name, logo_url, "https://" + host, null, url);
                        } catch (GLib.Error e) { }
                    }
                } else {
                    // Fallback: still write metadata keyed by sanitized display name
                    try {
                        SourceMetadata.update_index_and_fetch(name, name, "", null, null, url);
                    } catch (GLib.Error e) { }
                }
            } catch (GLib.Error e) { }

            return true;
        }

        /**
         * Add a source with original_url (for generated feeds)
         * @param name Display name for the source
         * @param url The feed URL (file:// for generated feeds)
         * @param original_url The original website URL (e.g., https://example.com)
         * @param icon_filename Optional icon filename
         */
        public bool add_source_with_original_url(string name, string url, string? original_url, string? icon_filename = null) {
            if (db == null) {
                GLib.warning("Database not initialized");
                return false;
            }

            // Normalize URL for comparison
            string normalized_url = normalize_feed_url(url);

            // Check if source already exists by normalized URL
            if (source_exists_normalized(normalized_url)) {
                GLib.warning("RSS source with URL already exists: %s", url);
                return false;
            }

            // Check if source with same name already exists
            if (source_exists_by_name(name)) {
                GLib.warning("RSS source with name already exists: %s", name);
                return false;
            }

            string sql = """
                INSERT INTO rss_sources (name, url, icon_filename, original_url, created_at)
                VALUES (?, ?, ?, ?, ?);
            """;

            Sqlite.Statement stmt;
            int rc = db.prepare_v2(sql, -1, out stmt);
            if (rc != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return false;
            }

            stmt.bind_text(1, name);
            stmt.bind_text(2, url);
            if (icon_filename != null) {
                stmt.bind_text(3, icon_filename);
            } else {
                stmt.bind_null(3);
            }
            if (original_url != null) {
                stmt.bind_text(4, original_url);
            } else {
                stmt.bind_null(4);
            }
            stmt.bind_int64(5, GLib.get_real_time() / 1000000); // Convert to seconds

            rc = stmt.step();
            if (rc != Sqlite.DONE) {
                GLib.warning("Failed to insert RSS source: %s", db.errmsg());
                return false;
            }

            // Fetch the inserted source and emit a signal so UI can update
            var added = get_source_by_url(url);
            if (added != null) {
                source_added(added); 
            }

            // Best-effort metadata write for generated feeds: prefer original_url host
            try {
                string? host_key = null;
                if (original_url != null && original_url.length > 0) {
                    host_key = UrlUtils.extract_host_from_url(original_url);
                }
                if (host_key == null || host_key.length == 0) {
                    host_key = UrlUtils.extract_host_from_url(url);
                }

                string? logo_url = null;
                if (host_key != null && host_key.length > 0) {
                    logo_url = "https://" + host_key + "/favicon.ico";
                }

                string key_for_meta = host_key != null && host_key.length > 0 ? host_key : name;
                // Avoid persisting a domain-only display name if `name` is just the host
                bool skip_meta = false;
                if (host_key != null && host_key.length > 0) {
                    string host_no_www = host_key.replace("www.", "");
                    if (name == host_key || name == host_no_www || name == url) skip_meta = true;
                }
                if (!skip_meta) {
                    try {
                        SourceMetadata.update_index_and_fetch(key_for_meta, name, logo_url, original_url != null ? original_url : (host_key != null ? "https://" + host_key : null), null, url);
                    } catch (GLib.Error e) { }
                }
            } catch (GLib.Error e) { }

            return true;
        }

        // Normalize a feed URL for comparison
        // Removes trailing slashes, fragments, and converts to lowercase
        private string normalize_feed_url(string url) {
            string normalized = url.strip();

            // Remove trailing slash
            if (normalized.has_suffix("/")) {
                if (normalized.length > 1)
                    normalized = normalized.substring(0, normalized.length - 1);
            }

            // Remove URL fragments (#...)
            int fragment_pos = normalized.index_of("#");
            if (fragment_pos >= 0 && normalized.length > fragment_pos) {
                normalized = normalized.substring(0, fragment_pos);
            }

            // Remove query parameters for feed URLs (optional - can be disabled if needed)
            // Some feeds use query params, so we'll keep them for now

            // Convert to lowercase for case-insensitive comparison
            return normalized.down();
        }


        // Check if a source exists by normalized URL
        private bool source_exists_normalized(string normalized_url) {
            if (db == null) return false;

            // Get all sources and check normalized URLs
            var sources = get_all_sources();
            foreach (var source in sources) {
                if (normalize_feed_url(source.url) == normalized_url) {
                    return true;
                }
            }
            return false;
        }

        // Check if a source exists by name (case-insensitive)
        private bool source_exists_by_name(string name) {
            if (db == null) return false;

            string sql = "SELECT COUNT(*) FROM rss_sources WHERE LOWER(name) = LOWER(?);";            Sqlite.Statement stmt;
            int rc = db.prepare_v2(sql, -1, out stmt);
            if (rc != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return false;
            }

            stmt.bind_text(1, name);
            rc = stmt.step();
            if (rc == Sqlite.ROW) {
                return stmt.column_int(0) > 0;
            }

            return false;
        }

        public bool source_exists(string url) {
            if (db == null) return false;

            string sql = "SELECT COUNT(*) FROM rss_sources WHERE url = ?;";
            Sqlite.Statement stmt;
            int rc = db.prepare_v2(sql, -1, out stmt);
            if (rc != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return false;
            }

            stmt.bind_text(1, url);
            rc = stmt.step();
            if (rc == Sqlite.ROW) {
                return stmt.column_int(0) > 0;
            }

            return false;
        }

        public bool remove_source(string url) {
            if (db == null) {
                GLib.warning("Database not initialized");
                return false;
            }

            // Get source details before deletion
            var source = get_source_by_url(url);
            if (source == null) {
                GLib.warning("Source not found for deletion: %s", url);
                return false;
            }

            // Delete from database
            string sql = "DELETE FROM rss_sources WHERE url = ?;";
            Sqlite.Statement stmt;
            int rc = db.prepare_v2(sql, -1, out stmt);
            if (rc != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return false;
            }

            stmt.bind_text(1, url);
            rc = stmt.step();
            if (rc != Sqlite.DONE) {
                GLib.warning("Failed to delete RSS source: %s", db.errmsg());
                return false;
            }

            // Clean up associated files and metadata
            cleanup_source_files(source);

            // Clear cached articles for this feed
            var article_cache = Paperboy.RssArticleCache.get_instance();
            article_cache.clear_feed_cache(url);

            // Emit removal signal so UI can update
            source_removed(source); 

            GLib.print("Successfully removed RSS source: %s\n", source.name);
            return true;
        }

        /**
         * Clean up files and metadata associated with a deleted source
         */
        private void cleanup_source_files(Paperboy.RssSource source) {
            var data_dir = GLib.Environment.get_user_data_dir();
            var logos_dir = GLib.Path.build_filename(data_dir, "paperboy", "source_logos");

            // Delete generated XML file if it's a file:// URL
            if (source.url.has_prefix("file://")) {
                string file_path = "";
                if (source.url.length > 7) file_path = source.url.substring(7); // Remove "file://" prefix

                if (file_path.length > 0) {
                    // Security: Only allow deletion of files within our data directory
                    // to prevent path traversal attacks
                    string allowed_dir = GLib.Path.build_filename(data_dir, "paperboy");
                    string? real_path = null;
                    try {
                        var file_for_path = GLib.File.new_for_path(file_path);
                        var file_info = file_for_path.query_info("standard::*", GLib.FileQueryInfoFlags.NONE);
                        real_path = file_for_path.get_path();
                    } catch (Error e) {
                        real_path = file_path;
                    }

                    if (real_path != null && real_path.has_prefix(allowed_dir)) {
                        try {
                            var xml_file = GLib.File.new_for_path(file_path);
                            if (xml_file.query_exists()) {
                                xml_file.delete();
                                GLib.print("  ✓ Deleted generated feed: %s\n", GLib.Path.get_basename(file_path));
                            }
                        } catch (Error e) {
                            GLib.warning("  ✗ Failed to delete generated feed file: %s", e.message);
                        }
                    } else {
                        GLib.warning("  ✗ Refusing to delete file outside paperboy data directory: %s", file_path);
                    }
                }
            }

            // Delete icon file if it exists
            if (source.icon_filename != null && source.icon_filename.length > 0) {
                string icon_path = GLib.Path.build_filename(logos_dir, source.icon_filename);
                try {
                    var file = GLib.File.new_for_path(icon_path);
                    if (file.query_exists()) {
                        file.delete();
                        GLib.print("  ✓ Deleted icon: %s\n", source.icon_filename);
                    }
                } catch (Error e) {
                    GLib.warning("  ✗ Failed to delete icon file: %s", e.message);
                }
            }

            // Clean up SourceMetadata cache
            // The SourceMetadata system uses source names as keys, so we attempt to remove by name
            try {
                // Try to extract host from URL for metadata cleanup
                string? host = UrlUtils.extract_host_from_url(source.url);
                if (host != null && host.length > 0) {
                    // Clean up metadata files
                    var meta_dir = GLib.Path.build_filename(data_dir, "paperboy", "source_meta");
                    string meta_filename = SourceMetadata.sanitize_filename(host) + ".meta";
                    string meta_path = GLib.Path.build_filename(meta_dir, meta_filename);
                    
                    var meta_file = GLib.File.new_for_path(meta_path);
                    if (meta_file.query_exists()) {
                        meta_file.delete();
                        GLib.print("  ✓ Deleted metadata: %s\n", meta_filename);
                    }
                }
            } catch (Error e) {
                GLib.warning("  ✗ Failed to clean up source metadata: %s", e.message);
            }
        }

        public Gee.ArrayList<RssSource> get_all_sources() {
            // Return cached results if available
            if (cached_sources != null) {
                return cached_sources;
            }
            
            var sources = new Gee.ArrayList<RssSource>();

            if (db == null) {
                GLib.warning("Database not initialized");
                return sources;
            }

            string sql = "SELECT id, name, url, icon_filename, favicon_url, original_url, created_at, last_fetched_at, podcast_feed_url, podcast_checked_at, podcast_candidate_count, custom_name, last_changed_at, failure_count, last_failure_at FROM rss_sources;";
            Sqlite.Statement stmt;
            int rc = db.prepare_v2(sql, -1, out stmt);
            if (rc != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return sources;
            }

            while (stmt.step() == Sqlite.ROW) {
                sources.add(source_from_row(stmt));
            }

            // SQL's ORDER BY name ASC would put "The Verge" under "T" -
            // sort here instead so it lands under "V".
            sources.sort((a, b) => { return SortUtils.compare_titles(a.custom_name ?? a.name, b.custom_name ?? b.name); });

            // Cache the results
            cached_sources = sources;
            return sources;
        }

        private RssSource source_from_row(Sqlite.Statement stmt) {
            var source = new RssSource.with_data(stmt.column_int64(0), stmt.column_text(1), stmt.column_text(2),
                stmt.column_text(3), stmt.column_int64(6), stmt.column_int64(7));
            source.favicon_url = stmt.column_text(4);
            source.original_url = stmt.column_text(5);
            source.podcast_feed_url = stmt.column_text(8);
            source.podcast_checked_at = stmt.column_int64(9);
            source.podcast_candidate_count = stmt.column_int(10);
            source.custom_name = stmt.column_text(11);
            source.last_changed_at = stmt.column_int64(12);
            source.failure_count = stmt.column_int(13);
            source.last_failure_at = stmt.column_int64(14);
            return source;
        }

        // Fresh read for the refresh scheduler - bypasses cached_sources, whose schedule fields go stale.
        public Gee.ArrayList<RssSource> get_sources_for_scheduling() {
            var sources = new Gee.ArrayList<RssSource>();
            if (db == null) return sources;

            Sqlite.Statement stmt;
            if (db.prepare_v2("SELECT id, name, url, icon_filename, favicon_url, original_url, created_at, last_fetched_at, podcast_feed_url, podcast_checked_at, podcast_candidate_count, custom_name, last_changed_at, failure_count, last_failure_at FROM rss_sources;", -1, out stmt) != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return sources;
            }
            while (stmt.step() == Sqlite.ROW) {
                sources.add(source_from_row(stmt));
            }
            return sources;
        }

        // Schedule bookkeeping only: no source_updated, since that rebuilds the sidebar row.
        // A no-op for URLs that aren't followed sources (built-in category feeds).
        public void record_fetch_success(string url, bool content_changed) {
            if (db == null) return;
            string sql = content_changed
                ? "UPDATE rss_sources SET last_fetched_at = ?1, last_changed_at = ?1, failure_count = 0, last_failure_at = 0 WHERE url = ?2;"
                : "UPDATE rss_sources SET last_fetched_at = ?1, failure_count = 0, last_failure_at = 0 WHERE url = ?2;";
            run_schedule_update(sql, url);
        }

        public void record_fetch_failure(string url) {
            if (db == null) return;
            run_schedule_update("UPDATE rss_sources SET failure_count = failure_count + 1, last_failure_at = ?1 WHERE url = ?2;", url);
        }

        // Emits items_loaded. Main thread only; a no-op for URLs that aren't followed sources.
        public void report_items(string url, Gee.List<ArticleItem> items, bool in_feed_page) {
            var source = get_source_by_url(url);
            if (source != null) items_loaded(source, items, in_feed_page);
        }

        private void run_schedule_update(string sql, string url) {
            Sqlite.Statement stmt;
            if (db.prepare_v2(sql, -1, out stmt) != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return;
            }
            stmt.bind_int64(1, GLib.get_real_time() / 1000000);
            stmt.bind_text(2, url);
            if (stmt.step() != Sqlite.DONE) {
                GLib.warning("Failed to update refresh schedule for %s: %s", url, db.errmsg());
            }
        }

        // True if a followed source's feed or site is on this article's domain.
        public bool is_article_host_followed(string article_url) {
            string host = UrlUtils.extract_host_from_url(article_url);
            if (host.length == 0) return false;
            foreach (var src in get_all_sources()) {
                if (hosts_match(host, UrlUtils.extract_host_from_url(src.url))) return true;
                if (hosts_match(host, UrlUtils.extract_host_from_url(src.original_url))) return true;
            }
            return false;
        }

        // A "feeds.example.com" feed matches articles on example.com and its subdomains,
        // but a feed on finance.yahoo.com doesn't claim all of yahoo.com.
        private static bool hosts_match(string article_host, string source_host) {
            string site = source_host;
            foreach (var prefix in new string[] { "feeds.", "feed.", "rss." }) {
                if (site.has_prefix(prefix)) {
                    site = site.substring(prefix.length);
                    break;
                }
            }
            if (article_host.length == 0 || site.length == 0) return false;
            return article_host == site || article_host.has_suffix("." + site);
        }

        public RssSource? get_source_by_url(string url) {
            if (db == null) {
                GLib.warning("Database not initialized");
                return null;
            }

            string sql = "SELECT id, name, url, icon_filename, favicon_url, original_url, created_at, last_fetched_at, podcast_feed_url, podcast_checked_at, podcast_candidate_count, custom_name, last_changed_at, failure_count, last_failure_at FROM rss_sources WHERE url = ?;";
            Sqlite.Statement stmt;
            int rc = db.prepare_v2(sql, -1, out stmt);
            if (rc != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return null;
            }

            stmt.bind_text(1, url);
            rc = stmt.step();
            if (rc == Sqlite.ROW) {
                return source_from_row(stmt);
            }

            return null;
        }

        public bool update_source_icon(string url, string? icon_filename) {
            if (db == null) {
                GLib.warning("Database not initialized");
                return false;
            }

            string sql = "UPDATE rss_sources SET icon_filename = ? WHERE url = ?;";
            Sqlite.Statement stmt;
            int rc = db.prepare_v2(sql, -1, out stmt);
            if (rc != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return false;
            }

            if (icon_filename != null) {
                stmt.bind_text(1, icon_filename);
            } else {
                stmt.bind_null(1);
            }
            stmt.bind_text(2, url);

            rc = stmt.step();
            if (rc != Sqlite.DONE) {
                GLib.warning("Failed to update icon filename: %s", db.errmsg());
                return false;
            }

            // Emit an update notification for UI so icons can refresh
            var updated = get_source_by_url(url);
            if (updated != null) {
                source_updated(updated); 
            }

            return true;
        }

        public bool update_favicon_url(string url, string? favicon_url) {
            if (db == null) {
                GLib.warning("Database not initialized");
                return false;
            }

            string sql = "UPDATE rss_sources SET favicon_url = ? WHERE url = ?;";
            Sqlite.Statement stmt;
            int rc = db.prepare_v2(sql, -1, out stmt);
            if (rc != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return false;
            }

            if (favicon_url != null) {
                stmt.bind_text(1, favicon_url);
            } else {
                stmt.bind_null(1);
            }
            stmt.bind_text(2, url);

            rc = stmt.step();
            if (rc != Sqlite.DONE) {
                GLib.warning("Failed to update favicon URL: %s", db.errmsg());
                return false;
            }

            return true;
        }

        // null/empty clears the override and falls back to the default name.
        public bool set_custom_name(string url, string? custom_name) {
            if (db == null) {
                GLib.warning("Database not initialized");
                return false;
            }

            string sql = "UPDATE rss_sources SET custom_name = ? WHERE url = ?;";
            Sqlite.Statement stmt;
            int rc = db.prepare_v2(sql, -1, out stmt);
            if (rc != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return false;
            }

            string? trimmed = custom_name != null ? custom_name.strip() : null;
            if (trimmed != null && trimmed.length > 0) {
                stmt.bind_text(1, trimmed);
            } else {
                stmt.bind_null(1);
            }
            stmt.bind_text(2, url);

            if (stmt.step() != Sqlite.DONE) {
                GLib.warning("Failed to update custom name: %s", db.errmsg());
                return false;
            }

            var updated = get_source_by_url(url);
            if (updated != null) {
                source_updated(updated);
            }

            return true;
        }

        /**
         * Update the URL for an existing source (used when regenerating feeds)
         * @param old_url The current URL
         * @param new_url The new URL to set
         */
        public bool update_source_url(string old_url, string new_url) {
            if (db == null) {
                GLib.warning("Database not initialized");
                return false;
            }

            string sql = "UPDATE rss_sources SET url = ? WHERE url = ?;";
            Sqlite.Statement stmt;
            int rc = db.prepare_v2(sql, -1, out stmt);
            if (rc != Sqlite.OK) {
                GLib.warning("Failed to prepare statement: %s", db.errmsg());
                return false;
            }

            stmt.bind_text(1, new_url);
            stmt.bind_text(2, old_url);

            rc = stmt.step();
            if (rc != Sqlite.DONE) {
                GLib.warning("Failed to update source URL: %s", db.errmsg());
                return false;
            }

            // Emit a source_updated signal for the UI to pick up the new URL
            // and refresh any references to this source (sidebar, badges, etc.).
            var updated = get_source_by_url(new_url);
            if (updated != null) {
                source_updated(updated); 
            }

            return true;
        }
    }
}
