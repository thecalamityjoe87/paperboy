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

/**
 * One visit to one view. Closing it cancels its network requests, drops
 * anything its fetchers still deliver, removes its scheduled callbacks, and
 * undoes whatever the view put on screen outside its own containers.
 */
public class ViewSession : GLib.Object {
    public delegate void CleanupFunc();

    private class Cleanup : GLib.Object {
        public CleanupFunc fn;
        public Cleanup(owned CleanupFunc fn) { this.fn = (owned) fn; }
    }

    public string? category { get; private set; }
    public GLib.Cancellable cancellable { get; private set; default = new GLib.Cancellable(); }

    private int _closed = 0;
    private Gee.HashSet<uint> sources = new Gee.HashSet<uint>();
    private Gee.HashMap<string, Cleanup> cleanups = new Gee.HashMap<string, Cleanup>();
    private Gee.ArrayList<string> cleanup_order = new Gee.ArrayList<string>();
    private static ViewSession? _detached = null;

    public ViewSession(string? category) {
        this.category = category;
    }

    // The session of the view on screen. Before any view exists, a stand-in session that
    // closes when the first real one begins (see close_detached()).
    public static ViewSession current() {
        var ctx = FetchContext.current_context();
        if (ctx != null) return ctx.session;
        if (_detached == null) _detached = new ViewSession(null);
        return _detached;
    }

    // Per-view deferred work for code that doesn't hold a session itself.
    public static uint view_idle(owned GLib.SourceFunc fn) {
        return current().idle((owned) fn);
    }

    public static uint view_timeout(uint ms, owned GLib.SourceFunc fn) {
        return current().timeout(ms, (owned) fn);
    }

    // Main thread only. Called as the first real session begins.
    public static void close_detached() {
        if (_detached == null) return;
        _detached.close();
        _detached = null;
    }

    // Main thread only. Registers the undo for something this view put on screen outside
    // its own containers (a message, the spinner, a load-more button); it runs when the
    // session closes. One entry per key, so showing the same thing twice registers once.
    // Cleanups must not capture the session or the view's own widgets.
    public void on_close(string key, owned CleanupFunc fn) {
        if (is_closed()) { fn(); return; }
        if (!cleanups.has_key(key)) cleanup_order.add(key);
        cleanups.set(key, new Cleanup((owned) fn));
    }

    // Safe for an ID whose source a closed session already removed.
    public static void remove_source(ref uint id) {
        if (id > 0 && GLib.MainContext.default().find_source_by_id(id) != null) GLib.Source.remove(id);
        id = 0;
    }

    // Safe from any thread.
    public bool is_closed() {
        return AtomicInt.get(ref _closed) == 1;
    }

    // Main thread only.
    public void close() {
        if (AtomicInt.get(ref _closed) == 1) return;
        AtomicInt.set(ref _closed, 1);
        cancellable.cancel();
        // Some may already have been removed by their owner via remove_source().
        var ctx = GLib.MainContext.default();
        foreach (var sid in sources) {
            if (ctx.find_source_by_id(sid) != null) GLib.Source.remove(sid);
        }
        sources.clear();
        // After the timers are gone, so nothing of this session can put its chrome back.
        foreach (var key in cleanup_order) cleanups.get(key).fn();
        cleanups.clear();
        cleanup_order.clear();
    }

    // Main thread only. Never runs once the session is closed. Returns 0 if already closed.
    public uint idle(owned GLib.SourceFunc fn) {
        if (is_closed()) return 0;
        uint sid = 0;
        sid = GLib.Idle.add(() => {
            if (is_closed()) return false;
            bool again = fn();
            if (!again) sources.remove(sid);
            return again;
        });
        sources.add(sid);
        return sid;
    }

    // Main thread only. Never runs once the session is closed. Returns 0 if already closed.
    public uint timeout_seconds(uint seconds, owned GLib.SourceFunc fn) {
        if (is_closed()) return 0;
        uint sid = 0;
        sid = GLib.Timeout.add_seconds(seconds, () => {
            if (is_closed()) return false;
            bool again = fn();
            if (!again) sources.remove(sid);
            return again;
        });
        sources.add(sid);
        return sid;
    }

    // Main thread only. Never runs once the session is closed. Returns 0 if already closed.
    public uint timeout(uint ms, owned GLib.SourceFunc fn) {
        if (is_closed()) return 0;
        uint sid = 0;
        sid = GLib.Timeout.add(ms, () => {
            if (is_closed()) return false;
            bool again = fn();
            if (!again) sources.remove(sid);
            return again;
        });
        sources.add(sid);
        return sid;
    }
}

public delegate void SinkItemHandler(ArticleItem item);
// is_error marks a failure (set_error), so the view can show it without
// matching words in text that may be translated.
public delegate void SinkLabelHandler(string text, bool is_error);
public delegate void SinkVoidHandler();

/**
 * What fetchers report into. Callable from any thread; handlers always run
 * on the main loop, and never once the owning session has closed.
 */
public class FetchSink : GLib.Object {


    private ViewSession? session;
    private SinkItemHandler? on_item;
    private SinkLabelHandler? on_label;
    private SinkVoidHandler? on_clear;
    private SinkVoidHandler? on_done;

    // A null session means the sink is never closed (background work not tied to a view).
    public FetchSink(ViewSession? session,
                     owned SinkItemHandler? on_item,
                     owned SinkLabelHandler? on_label = null,
                     owned SinkVoidHandler? on_clear = null,
                     owned SinkVoidHandler? on_done = null) {
        this.session = session;
        this.on_item = (owned) on_item;
        this.on_label = (owned) on_label;
        this.on_clear = (owned) on_clear;
        this.on_done = (owned) on_done;
    }

    public GLib.Cancellable? cancellable {
        get { return session != null ? session.cancellable : null; }
    }

    public bool is_closed() {
        return session != null && session.is_closed();
    }

    // Whether items end up on a page that's still open, rather than in a background refresh.
    public bool is_on_screen() {
        return session != null && !session.is_closed();
    }

    public void add_item(string title, string url, string? thumbnail_url, string category_id, string? source_name, string? published = null, string? snippet = null) {
        if (on_item == null || is_closed()) return;
        var item = new ArticleItem(title, url, thumbnail_url, category_id, source_name, published);
        item.snippet = snippet;
        GLib.Idle.add(() => {
            if (!is_closed()) on_item(item);
            return false;
        });
    }

    public void set_label(string text) {
        emit_label(text, false);
    }

    // A user-facing failure message, e.g. "Error loading feed".
    public void set_error(string text) {
        emit_label(text, true);
    }

    private void emit_label(string text, bool is_error) {
        if (on_label == null || is_closed()) return;
        GLib.Idle.add(() => {
            if (!is_closed()) on_label(text, is_error);
            return false;
        });
    }

    public void clear_items() {
        if (on_clear == null || is_closed()) return;
        GLib.Idle.add(() => {
            if (!is_closed()) on_clear();
            return false;
        });
    }

    public void done() {
        if (on_done == null || is_closed()) return;
        GLib.Idle.add(() => {
            if (!is_closed()) on_done();
            return false;
        });
    }
}
