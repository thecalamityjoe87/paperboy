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

// glibc-specific: malloc_trim() forces freed heap pages back to the OS
// immediately instead of waiting on glibc's own heuristics.
[CCode (cname = "malloc_trim", cheader_filename = "malloc.h")]
private static extern int memory_utils_malloc_trim(size_t pad);

public class MemoryUtils {
    // Long enough for a view to finish loading after the switch that asked for a trim.
    private const uint QUIET_SECONDS = 10;

    private static GLib.Mutex mutex;
    private static uint timer_id = 0;
    private static int64 requested_at = 0;

    // Returns freed heap to the OS. Call right after dropping the last
    // references to a large batch of objects (card widget trees and their
    // textures, a finished WebView), so RSS drops with them rather than
    // staying elevated even though everything was properly freed.
    //
    // Trims once nothing has asked for QUIET_SECONDS, on a worker thread: it walks the
    // whole heap, and doing it right away froze the UI, loading spinner included, on
    // every view switch. Safe to call from any thread.
    public static void trim_heap() {
        // The leak tests log memory right after their view switches.
        if (GLib.Environment.get_variable("PAPERBOY_LEAK_TEST") != null) {
            memory_utils_malloc_trim(0);
            return;
        }
        mutex.lock();
        requested_at = GLib.get_monotonic_time();
        if (timer_id == 0) timer_id = GLib.Timeout.add_seconds_full(GLib.Priority.LOW, QUIET_SECONDS, on_timer);
        mutex.unlock();
    }

    private static bool on_timer() {
        mutex.lock();
        bool quiet = GLib.get_monotonic_time() - requested_at >= (int64) QUIET_SECONDS * 1000000;
        if (quiet) timer_id = 0;
        mutex.unlock();
        if (!quiet) return GLib.Source.CONTINUE;
        // glibc's malloc_trim() is thread-safe.
        new GLib.Thread<void*>("trim-heap", () => {
            memory_utils_malloc_trim(0);
            return null;
        });
        return GLib.Source.REMOVE;
    }
}
