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

public class SqliteUtils {
    // Call right after opening a database. With the default journal each write waited
    // for the disk, over a millisecond apiece, and the stores write on the main thread:
    // a view caching a few hundred articles froze the UI, loading spinner included.
    // Write-ahead logging doesn't wait. A crash or power cut can lose the last writes,
    // but never corrupts the file.
    public static void use_wal(Sqlite.Database db) {
        db.exec("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;");
    }
}
