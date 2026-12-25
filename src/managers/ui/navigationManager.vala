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

    // Back and Forward between pages, like a browser: going to a page from the
    // sidebar starts it at the top, and Back takes you to the spot you left.
    // Every page change goes through SidebarManager.handle_item_activation(),
    // which calls leaving_page() first and arrived() after.
    public class NavigationManager : GLib.Object {
        // How long the restore keeps looking for the card once the page is ready.
        private const int64 RESTORE_TIMEOUT_MS = 6000;
        private const uint MOUSE_BACK = 8;
        private const uint MOUSE_FORWARD = 9;

        private weak NewsWindow window;
        public NavigationHistory history = new NavigationHistory();
        // The entry Back or Forward is taking you to, until its page arrives.
        private NavigationEntry? restoring = null;
        // The session the page being put back starts as it builds (see open_entry()).
        private uint page_session = 0;
        // Bumped on every page change, so a restore still running for an older one stops.
        private uint restore_generation = 0;
        // The articles to show again for the page Back or Forward is opening; taken by fetch_news().
        private Gee.ArrayList<RecordedArticle>? pending_replay = null;
        private string? pending_replay_page = null;
        // A page can stay hidden behind the loading spinner this long before the restore gives up.
        private const int64 RESTORE_HIDDEN_TIMEOUT_MS = 20000;
        // A replayed page is kept out of sight at most this long, whatever happens.
        private const int64 REPLAY_HIDDEN_MAX_MS = 2000;

        // Where a Back/Forward replay is: none, waiting for fetch_news(), placing cards, done.
        private enum ReplayState { NONE, PENDING, PLACING, DONE }
        private ReplayState replay_state = ReplayState.NONE;
        // The whole scrolled page (header included) is out of sight from a Back or
        // Forward press until the replayed page is back at your spot, so it never
        // shows at the top first.
        private bool page_hidden = false;
        // The restored page fades in from its first frame at your spot; it adds no wait.
        private const uint FADE_IN_MS = 150;
        // How long a page put back waits for the pictures in view before showing anyway.
        private const int64 IMAGE_WAIT_MS = 1000;
        // The picture leaving_page() just took of the page being left, if it took one.
        private Gdk.Paintable? just_captured = null;
        // When you last scrolled, clicked or typed on the page.
        private int64 user_input_at = 0;
        private Gtk.Button? back_button = null;
        private Gtk.Button? forward_button = null;

        // The page area's swipe (PageSwipeArea), which this tells when the page is back.
        private PageSwipeArea? swipe_area = null;
        // The page being shown came from a swipe: the swipe's picture covers it until it's ready.
        private bool from_swipe = false;
        // Pages within this many steps keep their picture for swiping.
        private const int IMAGE_DISTANCE = 2;

        // The page is under a picture while Back or Forward puts it back.
        public bool is_covering {
            get { return page_hidden; }
        }

        public bool is_restoring {
            get { return restoring != null; }
        }

        public NavigationManager(NewsWindow window, string start_page) {
            this.window = window;
            history.visit(new NavigationEntry(start_page, area_key_for(start_page)));
            history.changed.connect(update_buttons);
            history.changed.connect(() => { history.forget_images_beyond(IMAGE_DISTANCE); });
        }

        public void attach_swipe(PageSwipeArea area) {
            swipe_area = area;
            area.navigation = this;
        }

        // Scrolling, clicking or typing on the page ends a restore's hold on your spot.
        // Capture phase, never claiming: these only watch. Alt+arrows and the mouse's
        // back and forward buttons are navigation, not you scrolling.
        private void watch_user_input() {
            var scrolled = window != null ? window.main_scrolled : null;
            if (scrolled == null) return;
            var scroll = new Gtk.EventControllerScroll(Gtk.EventControllerScrollFlags.BOTH_AXES);
            scroll.set_propagation_phase(Gtk.PropagationPhase.CAPTURE);
            scroll.scroll_begin.connect(note_user_input);
            scroll.scroll.connect(() => {
                note_user_input();
                return false;
            });
            scrolled.add_controller(scroll);

            var press = new Gtk.GestureClick();
            press.set_button(0);
            press.set_propagation_phase(Gtk.PropagationPhase.CAPTURE);
            unowned Gtk.GestureClick p = press;
            press.pressed.connect(() => {
                uint button = p.get_current_button();
                if (button != MOUSE_BACK && button != MOUSE_FORWARD) note_user_input();
            });
            scrolled.add_controller(press);

            var keys = new Gtk.EventControllerKey();
            keys.set_propagation_phase(Gtk.PropagationPhase.CAPTURE);
            keys.key_pressed.connect((keyval, keycode, state) => {
                if ((state & Gdk.ModifierType.ALT_MASK) == 0) note_user_input();
                return false;
            });
            scrolled.add_controller(keys);
        }

        private void note_user_input() {
            user_input_at = GLib.get_monotonic_time();
        }

        // For PageSwipeArea, as a swipe starts.
        public bool can_swipe(int step) {
            if (restoring != null || page_hidden || from_swipe || window == null) return false;
            if (window.article_sheet != null && window.article_sheet.is_open()) return false;
            if (window.get_visible_dialog() != null) return false;
            var entry = history.peek(step);
            return entry != null && is_usable(entry);
        }

        // The one the whole page scrolls in, as opposed to a row on it.
        public bool is_page_scroller(Gtk.ScrolledWindow scroller) {
            return window != null && scroller == window.main_scrolled;
        }

        public Gdk.Paintable? image_for(int step) {
            var entry = history.peek(step);
            return entry != null ? entry.image : null;
        }

        // A swipe that went all the way: its picture already covers the page.
        public void go_from_swipe(int step) {
            from_swipe = true;
            if (go(step)) return;
            // Nowhere to go after all (a button got there first): just drop the picture.
            from_swipe = false;
            if (swipe_area != null) swipe_area.release();
        }

        public void attach_buttons(Gtk.Button back, Gtk.Button forward) {
            back_button = back;
            forward_button = forward;
            back.clicked.connect(() => { go(-1); });
            forward.clicked.connect(() => { go(1); });
            update_buttons();
        }

        // Alt+Left/Right and the mouse's back and forward buttons. While the reader
        // is open those move between articles instead (ArticleSheet handles the keys).
        public void attach_shortcuts() {
            watch_user_input();
            var keys = new Gtk.EventControllerKey();
            keys.set_propagation_phase(Gtk.PropagationPhase.CAPTURE);
            keys.key_pressed.connect((keyval, keycode, state) => {
                if ((state & Gdk.ModifierType.ALT_MASK) == 0) return false;
                if ((state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK | Gdk.ModifierType.SUPER_MASK)) != 0) return false;
                int step = keyval == Gdk.Key.Left ? -1 : (keyval == Gdk.Key.Right ? 1 : 0);
                if (step == 0 || window.get_visible_dialog() != null) return false;
                if (window.article_sheet != null && window.article_sheet.is_open()) return false;
                go(step);
                return true;
            });
            ((Gtk.Widget) window).add_controller(keys);

            var mouse = new Gtk.GestureClick();
            mouse.set_button(0);
            mouse.set_propagation_phase(Gtk.PropagationPhase.CAPTURE);
            mouse.pressed.connect((n_press, x, y) => {
                uint button = mouse.get_current_button();
                if (button != MOUSE_BACK && button != MOUSE_FORWARD) return;
                if (window.get_visible_dialog() != null) return;
                int step = button == MOUSE_BACK ? -1 : 1;
                if (window.article_sheet != null && window.article_sheet.is_open()) window.article_sheet.step_article(step);
                else go(step);
                mouse.set_state(Gtk.EventSequenceState.CLAIMED);
            });
            ((Gtk.Widget) window).add_controller(mouse);
        }

        // False if there was nowhere to go, or a page is still being put back.
        public bool go(int step) {
            if (restoring != null || page_hidden || window == null || window.sidebar_manager == null) return false;
            leaving_page();
            var entry = history.go(step, is_usable);
            if (entry == null) return false;
            set_entrances(false);
            if (window.image_manager != null) {
                window.image_manager.restore_waits = new Gee.HashSet<Gtk.Picture>();
                window.image_manager.replay_pictures = entry.pictures;
            }
            // Every page, whatever builds it, the same way: under its picture until it's
            // built and back on your spot.
            hide_page(entry.image);
            open_entry(entry);
            return true;
        }

        private void open_entry(NavigationEntry entry) {
            if (window == null || window.sidebar_manager == null) return;
            string id = entry.page_id;
            if (id == "local_news" && entry.local_area_key != null && entry.local_area_key.length > 0) {
                id = LocalArea.ID_PREFIX + entry.local_area_key;
            }
            restoring = entry;
            pending_replay = entry.articles;
            pending_replay_page = entry.articles != null ? entry.page_id : null;
            replay_state = entry.articles != null ? ReplayState.PENDING : ReplayState.NONE;
            // Picking the page starts a session (the window's), then whatever builds it
            // starts its own as it does (fetch_news(), the Daily Brief, Podcasts, ...):
            // until then, what's on screen is still the old page.
            var before = FetchContext.current_context();
            page_session = (before != null ? before.seq : 0) + 2;
            window.sidebar_manager.handle_item_activation(id, window.category_display_name_for(entry.page_id));
            // Already consumed by arrived(), unless the page didn't open.
            if (restoring != null) {
                restoring = null;
                replay_state = ReplayState.NONE;
                // Nothing to put back: let go of what was held for it.
                pending_replay = null;
                pending_replay_page = null;
                set_entrances(true);
                stop_image_waits();
                show_page();
            }
        }

        // Before the page changes: remember the spot on the one being left.
        public void leaving_page() {
            if (restoring != null || window == null) return;
            just_captured = null;
            remember_page();
            // Its images are kept (or not) now: let go of its pictures.
            if (window.image_manager != null) window.image_manager.forget_page_pictures();
        }

        private void remember_page() {
            var current = history.current;
            if (current == null) return;
            // Settings can move you off a page without the sidebar (a feed turned off).
            string page = window.prefs.category ?? "";
            if (current.page_id != page) {
                current.page_id = page;
                current.local_area_key = area_key_for(page);
                current.forget_position();
                return;
            }
            capture_position(current);
        }

        // After the page changed.
        public void arrived(string page_id) {
            if (window == null) return;
            restore_generation++;
            if (restoring != null) {
                var entry = restoring;
                restoring = null;
                begin_restore(entry, restore_generation);
                return;
            }
            pending_replay = null;
            pending_replay_page = null;
            replay_state = ReplayState.NONE;
            set_entrances(true);
            stop_image_waits();
            show_page();
            cover_until_rebuilt();
            history.visit(new NavigationEntry(page_id, area_key_for(page_id)));
        }

        // For fetch_news(): the articles to show again instead of fetching, if Back
        // or Forward is opening this page. Once only.
        public Gee.ArrayList<RecordedArticle>? take_replay(string page_id) {
            if (pending_replay == null || pending_replay_page != page_id) return null;
            var articles = pending_replay;
            pending_replay = null;
            pending_replay_page = null;
            replay_state = ReplayState.PLACING;
            return articles;
        }

        // From fetch_news(), once every replayed article is placed.
        public void replay_finished() {
            if (replay_state == ReplayState.PLACING) replay_state = ReplayState.DONE;
        }

        // Covers the page while it's put back, with the picture of it as you left it,
        // so you never see it empty or half built. After a button or key the picture
        // fades in over a frozen one of the page you're leaving; after a swipe it's
        // already up. The page itself stays underneath and takes your scrolling: it's
        // covered, never hidden (GTK gives no input to a widget at opacity 0).
        private void hide_page(Gdk.Paintable? image) {
            var left = just_captured;
            just_captured = null;
            if (swipe_area == null) return;
            if (image != null) swipe_area.cover(image, left, from_swipe ? 0 : FADE_IN_MS);
            else if (left != null) swipe_area.cover(left);   // No picture of it: hold the old one.
            page_hidden = swipe_area.covered;
            if (page_hidden) show_overlays(false);
        }

        // The spinner and the page messages sit above the page area, out of the cover's
        // reach: hidden with it while the page is covered, whichever view shows them.
        // (Their own visibility is left alone, so it still says what the page wants.)
        private void show_overlays(bool shown) {
            var loading = window != null ? window.loading_state : null;
            if (loading == null) return;
            Gtk.Widget?[] overlays = { loading.loading_container, loading.error_message_box, loading.personalized_message_box, loading.local_news_message_box };
            foreach (var overlay in overlays) {
                if (overlay != null) overlay.set_child_visible(shown);
            }
        }

        // Whether the page shows something: its content, or its own message (empty, failed).
        private bool page_shows_something() {
            var loading = window.loading_state;
            if (window.main_content_container != null && window.main_content_container.get_visible()) return true;
            if (loading == null) return true;
            return (loading.error_message_box != null && loading.error_message_box.get_visible())
                || (loading.personalized_message_box != null && loading.personalized_message_box.get_visible())
                || (loading.local_news_message_box != null && loading.local_news_message_box.get_visible());
        }

        // Shows the page once it's ready. After a swipe it swaps in under the swipe's
        // picture at once (they look the same); after a button or key it fades in.
        private void show_page() {
            bool swiped = from_swipe;
            from_swipe = false;
            if ((swiped || page_hidden) && swipe_area != null) swipe_area.release();
            if (page_hidden) show_overlays(true);
            page_hidden = false;
        }

        // A page picked from the sidebar starts changing at once (scrolled to the top,
        // extras hidden) but is built on the next idle, after a frame has been drawn:
        // the picture of it as you left it covers that frame, until the new page has begun.
        private void cover_until_rebuilt() {
            var image = just_captured;
            just_captured = null;
            if (swipe_area == null || image == null) return;
            swipe_area.cover(image);
            // After the page change's own idle (same priority, queued first).
            var area = swipe_area;
            GLib.Idle.add(() => {
                area.release();
                return false;
            });
        }

        // Pages built from what's stored here, not fetched, rebuild the same anyway.
        private static bool is_replayable(string page_id) {
            switch (page_id) {
                case "saved":
                case "history":
                case "podcasts":
                case "magazines":
                case PodcastLibraryManager.CATEGORY_ID:
                case DailyBriefPage.CATEGORY_ID:
                    return false;
                default:
                    return page_id.length > 0;
            }
        }

        private string? area_key_for(string page_id) {
            if (page_id != "local_news" || window == null || window.prefs == null) return null;
            string key = window.prefs.active_local_area_key ?? "";
            return key.length > 0 ? key : null;
        }

        // A feed you've since unfollowed can't be gone back to.
        private static bool is_usable(NavigationEntry entry) {
            if (!entry.page_id.has_prefix("rssfeed:")) return true;
            return Paperboy.RssSourceStore.get_instance().get_source_by_url(entry.page_id.substring("rssfeed:".length)) != null;
        }

        private void update_buttons() {
            if (back_button != null) back_button.set_sensitive(history.can_go_back);
            if (forward_button != null) forward_button.set_sensitive(history.can_go_forward);
        }

        // Where a card's top sits within the scrolled content, as a scroll offset.
        public static bool card_top(Gtk.ScrolledWindow scrolled, Gtk.Widget card, out double top) {
            top = 0;
            if (!card.get_mapped() || card.get_height() <= 0) return false;
            Gtk.Widget? content = scrolled.get_child();
            if (content is Gtk.Viewport) content = ((Gtk.Viewport) content).get_child();
            if (content == null) return false;
            Graphene.Point point;
            if (!card.compute_point(content, Graphene.Point() { x = 0, y = 0 }, out point)) return false;
            top = point.y;
            return true;
        }

        private void capture_position(NavigationEntry entry) {
            var image = entry.image;
            var pictures = entry.pictures;
            entry.forget_position();
            // A picture of the page as it looks now, unless it's out of sight mid-restore:
            // what covers the page change (cover_until_rebuilt, hide_page). Kept for swiping
            // back to it only if the page was fully shown, not still loading or with cards
            // fading in (it would slide in near empty); otherwise the last good one stays.
            just_captured = null;
            if (swipe_area != null && !page_hidden) {
                finish_animations();
                var now = new Gtk.WidgetPaintable(swipe_area.page).get_current_image();
                just_captured = now;
                if (page_settled()) image = now;
            }
            entry.image = image;
            // Out of sight mid-restore, the cards may not have theirs yet: keep the last set.
            entry.pictures = page_hidden || window.image_manager == null ? pictures : window.image_manager.capture_page_pictures();
            var scrolled = window.main_scrolled;
            if (scrolled == null) return;
            var adj = scrolled.get_vadjustment();
            double view_top = adj.get_value();
            entry.scroll_value = view_top;
            if (window.article_manager != null) {
                entry.load_more_presses = window.article_manager.load_more_presses;
                // Search results aren't the page; Back shows the page without the search.
                if (is_replayable(entry.page_id) && window.get_current_search_query().length == 0) {
                    var articles = window.article_manager.copy_page_record();
                    if (articles.size > 0) entry.articles = articles;
                }
            }
            if (view_top <= 0 || window.view_state == null) return;

            // The topmost card still showing, even partly.
            double best_top = double.MAX;
            foreach (var cards in window.view_state.url_to_card.entries) {
                foreach (var card in cards.value) {
                    double top;
                    if (!card_top(scrolled, card, out top)) continue;
                    if (top + card.get_height() <= view_top) continue;
                    if (top < best_top) {
                        best_top = top;
                        entry.anchor_url = cards.key;
                    }
                }
            }
            if (entry.anchor_url != null) entry.anchor_offset = best_top - view_top;
        }

        // Waits for the page to fill in, then scrolls back to the spot and shows it,
        // checking every frame so it shows the first frame it's there. Gives up if you
        // scroll first or the card never comes back (the feed has moved on), leaving
        // the page at the top. A newer page change takes over the page.
        private void begin_restore(NavigationEntry entry, uint generation) {
            var scrolled = window.main_scrolled;
            if (scrolled == null) {
                show_page();
                return;
            }
            int64 started = GLib.get_monotonic_time();
            int64 ready_at = 0;
            int64 positioned_at = 0;
            // Where this last put the scroll: it opens at the top. Anywhere else is you.
            double last_set = 0;
            bool more_loaded = false;
            // The page's height, and for how many frames running it's stayed put.
            double last_upper = -1;
            int still_frames = 0;

            // Runs until the page is shown, never after: once it's showing, the
            // scrolling is yours alone.
            Gtk.TickCallback step = (widget, clock) => {
                if (window == null || generation != restore_generation) return false;
                int64 now = GLib.get_monotonic_time();
                var adj = scrolled.get_vadjustment();
                // You've scrolled (or clicked or typed): show it as it is, hands off.
                if (user_input_at > started || Math.fabs(adj.get_value() - last_set) >= 1) {
                    show_page();
                    return false;
                }
                if (page_hidden && (now - started) / 1000 >= REPLAY_HIDDEN_MAX_MS) {
                    show_page();
                    return false;
                }

                // Built, the same test for every view: begun (its own session), any replay
                // placed, no spinner, something showing, a category done deciding its
                // layout (it can switch to big cards), and its layout still for two frames
                // (views that build over several idles have finished).
                double upper = adj.get_upper();
                if (Math.fabs(upper - last_upper) > 0.5) still_frames = 0;
                else still_frames++;
                last_upper = upper;
                var current = FetchContext.current_context();
                var loading = window.loading_state;
                bool not_ready = current == null || current.seq < page_session
                    || replay_state == ReplayState.PENDING || replay_state == ReplayState.PLACING
                    || (loading != null && loading.loading_container != null && loading.loading_container.get_visible())
                    || !page_shows_something()
                    || (replay_state == ReplayState.DONE && loading != null && loading.awaiting_adaptive_layout)
                    || still_frames < 2;
                if (not_ready) {
                    if ((now - started) / 1000 < RESTORE_HIDDEN_TIMEOUT_MS) return true;
                    show_page();
                    return false;
                }
                if (ready_at == 0) ready_at = now;
                if ((now - ready_at) / 1000 > RESTORE_TIMEOUT_MS) {
                    show_page();
                    return false;
                }

                // In place: shown once the pictures in view are in (most are handed
                // straight back), so the cards don't change after it appears.
                if (positioned_at != 0) {
                    if (pictures_loading_in_view(scrolled) && (now - positioned_at) / 1000 < IMAGE_WAIT_MS) return true;
                    show_page();
                    return false;
                }

                var manager = window.article_manager;
                if (!more_loaded && entry.load_more_presses > 0 && manager != null && manager.can_load_more) {
                    more_loaded = true;
                    manager.restore_load_more(entry.load_more_presses);
                    return true;
                }

                double target;
                if (entry.anchor_url != null) {
                    if (!find_anchor(entry.anchor_url, out target)) return true;
                    target -= entry.anchor_offset;
                } else {
                    // No cards to go by: wait until the page is tall enough to reach the old offset.
                    target = entry.scroll_value;
                    if (adj.get_upper() - adj.get_page_size() < target) return true;
                }

                adj.set_value(target);
                last_set = adj.get_value();
                if (Math.fabs(last_set - target) < 2) positioned_at = now;
                return true;
            };
            scrolled.add_tick_callback((widget, clock) => {
                bool more = step(widget, clock);
                // Put back: what loads from here on (Load More, say) fades in as usual.
                if (!more && generation == restore_generation) {
                    set_entrances(true);
                    stop_image_waits();
                }
                return more;
            });
        }

        // Showing, loaded and still: worth a picture.
        private bool page_settled() {
            if (page_hidden || window == null) return false;
            // Still under a cover (a page change just begun): what's underneath is mid-change.
            if (swipe_area != null && swipe_area.covered) return false;
            var loading = window.loading_state;
            if (loading != null) {
                if (loading.initial_phase) return false;
                if (loading.loading_container != null && loading.loading_container.get_visible()) return false;
            }
            if (window.main_content_container != null && !window.main_content_container.get_visible()) return false;
            return true;
        }

        // The page being left, finished: card fade-ins done (including cards still
        // hidden, waiting for theirs to start) and the carousel on one slide, so its
        // picture is the whole page, not caught mid-animation. Invisible: it's being
        // covered or replaced this same moment.
        private void finish_animations() {
            if (window.animation_manager != null) window.animation_manager.finish_entrances();
            if (window.article_manager != null && window.article_manager.hero_carousel != null) {
                window.article_manager.hero_carousel.force_settle();
            }
            var scrolled = window.main_scrolled;
            if (scrolled == null || window.view_state == null || swipe_area == null) return;
            foreach (var cards in window.view_state.url_to_card.values) {
                foreach (var card in cards) {
                    if (card == null || !card.get_mapped()) continue;
                    // The card and what holds it; never its own parts (hover-only buttons are see-through on purpose).
                    for (Gtk.Widget? w = card; w != null && w != swipe_area.page; w = w.get_parent()) {
                        if (w.get_opacity() < 1) w.set_opacity(1);
                    }
                }
            }
        }

        private void stop_image_waits() {
            if (window == null || window.image_manager == null) return;
            window.image_manager.restore_waits = null;
            window.image_manager.replay_pictures = null;
        }



        // Whether a picture in sight is still loading.
        private bool pictures_loading_in_view(Gtk.ScrolledWindow scrolled) {
            var waits = window.image_manager != null ? window.image_manager.restore_waits : null;
            if (waits == null || waits.size == 0) return false;
            float height = scrolled.get_height();
            foreach (var pic in waits) {
                Graphene.Rect bounds;
                if (!pic.get_mapped()) continue;
                if (!pic.compute_bounds(scrolled, out bounds)) continue;
                if (bounds.get_y() < height && bounds.get_y() + bounds.get_height() > 0) return true;
            }
            return false;
        }

        // Cards fade in when a page loads, but not when Back or Forward puts one back.
        private void set_entrances(bool on) {
            if (window != null && window.animation_manager != null) window.animation_manager.skip_entrances = !on;
        }

        private bool find_anchor(string normalized_url, out double top) {
            top = 0;
            var cards = window.view_state != null ? window.view_state.get_cards_for_url(normalized_url) : null;
            if (cards == null) return false;
            foreach (var card in cards) {
                if (card_top(window.main_scrolled, card, out top)) return true;
            }
            return false;
        }
    }
}
