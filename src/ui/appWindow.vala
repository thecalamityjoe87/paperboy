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
using Adw;
using Soup;


public class NewsWindow : Adw.ApplicationWindow {
    // Centralized source and category management
    public SourceManager source_manager;
    public CategoryManager category_manager;
    // Masonry layout is managed by LayoutManager
    public Managers.LayoutManager layout_manager;
    // Article management is handled by ArticleManager
    public Managers.ArticleManager article_manager;
    public Managers.NavigationManager navigation;
    // Hero container reference for responsive sizing
    private Gtk.Box hero_container;
    // Settings for persistent window geometry
    private GLib.Settings settings;
    public const int MAX_CONCURRENT_DOWNLOADS = 10;
    public const int INITIAL_PHASE_MAX_CONCURRENT_DOWNLOADS = 10;  // Match MAX to avoid retry delays on startup
    public const int INITIAL_MAX_WAIT_MS = 30000;  // Increased from 15s to 30s to allow more time for image downloads on startup

    // Track active downloads globally (used by ImageHandler)
    public static int active_downloads = 0;
    // Restored fields required by window logic (many are accessed from other modules)
    public NewsPreferences prefs;
    public LocationDialog location_dialog;
    public Managers.ViewStateManager? view_state;
    // Image caching moved to ImageCache (pixbuf-backed). Do not store
    // Gdk.Texture or Gdk.Pixbuf in window fields; use `image_cache`.
    // Download bookkeeping (pending downloads, deferred requests, requested
    // sizes, the local-placeholder flag map, and the download mutex) lives
    // on `image_manager`, not here - use `image_manager.pending_downloads`
    // etc. (See imageManager.vala; this window used to keep its own copies
    // of these maps, but they were never populated after that logic moved
    // into ImageManager, which left cleanup_old_content() clearing empty
    // maps instead of the real ones.)
    public MetaCache? meta_cache;
    public ArticleStateStore? article_state_store;
    public ImageCache? image_cache;
    public ImageManager image_manager;
    public Soup.Session session;
    public SidebarManager sidebar_manager;
    public SidebarView sidebar_view;
    // Tracks "is any sports game live" independent of the current category,
    // so the sidebar can show a Live pill next to the Sports badge at any
    // time; must exist before sidebar_view is constructed below since it
    // connects to this manager's live_state_changed signal at construction.
    public SportsLiveIndicatorManager? sports_live_indicator;
    // Same "any time, not just while viewing the category" idea as
    // sports_live_indicator above, for a Business sidebar "Open" pill.
    public MarketStatusManager? market_status;
    public Adw.OverlaySplitView split_view;
    public SidebarModeController sidebar_mode;
    // Dialogs are presented here so they center over the content column (see DialogUtils).
    public Gtk.Widget? content_dialog_host;
    public Adw.NavigationView nav_view;
    public Adw.OverlaySplitView article_preview_split;
    public Gtk.Box article_preview_content;
    public ArticlePane article_pane;
    public ArticleSheet article_sheet;
    // A video's page opened over the reader, while it's open.
    public ArticleSheet? standalone_sheet = null;
    public Gtk.Overlay root_overlay;
    public ToastManager? toast_manager;
    public Managers.NotificationManager? notification_manager;
    public Managers.TrayManager? tray_manager;

    // Background mode: the window is hidden but Paperboy keeps running.
    public bool in_background { get; private set; default = false; }
    // Emitted just before the window hides, so anything playing in it can stop.
    public signal void entering_background();
    // Away this long, the page on show is refreshed when the window comes back.
    private const int64 STALE_AFTER_SECONDS = 30 * 60;
    private int64 background_since = 0;
    // Podcasts: owned once for the whole app session (not per-page) so
    // playback and the mini-player bar persist across navigating away from
    // the Podcasts page - see Managers.PodcastPlaybackManager's doc comment.
    public Managers.PodcastPlaybackManager podcast_playback;
    public PodcastPlayerBar podcast_player_bar;
    public PodcastPane podcast_pane;
    public MagazineReaderSheet magazine_reader_sheet;
    public Managers.PodcastManager podcast_manager;
    public Managers.PodcastLibraryManager podcast_library_manager;
    public Managers.MagazineLibraryManager magazine_manager;
    private Gtk.Widget? current_toast_widget;
    public Gtk.Widget dim_overlay;
    private Gtk.Widget sidebar_dialog_dim;
    private GLib.WeakRef sidebar_dim_source;
    public Gtk.Box main_content_container;
    public Gtk.ScrolledWindow main_scrolled;
    public Gtk.Widget content_area;
    public Gtk.Box content_box;
    // ContentView-provided widgets (wired in constructor)
    public ContentView? content_view;
    public Gtk.Label category_label;
    public Gtk.Label category_subtitle;
    public Gtk.Box? category_icon_holder;
    public Gtk.Box featured_box_dummy;

    // Manager instance for header-related UI
    public HeaderManager header_manager;
    // Manager instance for loading/overlay UI
    public Managers.LoadingStateManager? loading_state;
    // Sidebar header refresh button's icon<->spinner Gtk.Stack, toggled by
    // loading_state.fetch_started/fetch_finished once loading_state exists.
    private Gtk.Stack? refresh_stack;
    private Adw.Spinner? refresh_spinner;
    // Manager instance for entrance/animation handling
    public Managers.AnimationManager? animation_manager;
    // Manager instance for RSS feed updates
    public FeedUpdateManager? feed_updater;
    private Managers.BreakingNewsWatcher? breaking_news_watcher;
    public Managers.CategoryUpdateManager? category_updater;
    public Managers.DailyBriefManager? daily_brief;
    private Managers.DailyBriefPage? daily_brief_page;
    // Manager instance for search with debouncing
    public Managers.SearchManager? search_manager;

    // Debug log path
    private string debug_log_path = "/tmp/paperboy-debug.log";

    // Deferred download check timeout
    public uint deferred_check_timeout_id = 0;

    // Determine if the system is currently using dark mode
    public bool is_dark_mode() {
        var sm = Adw.StyleManager.get_default();
        return sm != null ? sm.dark : false;
    }

    // Expose current search query for header manager access
    public string get_current_search_query() {
        return search_manager != null ? search_manager.get_query() : "";
    }

    // Append a line to the debug log path (safe wrapper)
    public void append_debug_log(string line) {
        AppDebugger.append_debug_log(debug_log_path, line);
    }

    // Delegate URL normalization to the ViewStateManager (which uses UrlUtils)
    public string normalize_article_url(string url) {
        if (view_state != null) return view_state.normalize_article_url(url);
        return UrlUtils.normalize_article_url(url);
    }

    

    public NewsWindow(Adw.Application app) {
        GLib.Object(application: app);
        title = "Paperboy";
        // Set the window icon
        set_icon_name("paperboy");
        // Initialize GSettings for persistent geometry
        settings = new GLib.Settings("io.github.thecalamityjoe87.Paperboy");

        // Restore saved window size (use defaults from schema when missing)
        int saved_w = 1400;
        int saved_h = 925;
        bool saved_max = false;
        if (settings != null) {
            saved_w = settings.get_int("window-width");
            saved_h = settings.get_int("window-height");
            saved_max = settings.get_boolean("window-maximized");
        }

        // Apply the saved size (use get_default_size()/set_default_size for Wayland correctness)
        set_default_size(saved_w, saved_h);
        // Initialize preferences early (needed for building sidebar selection state)
        prefs = NewsPreferences.get_instance();
        // Must exist before SidebarView is constructed below, since it connects
        // to live_state_changed at construction time.
        sports_live_indicator = new SportsLiveIndicatorManager(this);
        market_status = new MarketStatusManager(this);
        // Initialize source and category managers early (needed for all source/category logic)
        source_manager = new SourceManager(prefs);
        source_manager.set_window(this);

        source_manager.request_show_toast.connect((message, persistent) => {
            if (persistent) {
                show_persistent_toast(message);
            } else {
                show_toast(message);
            }
        });

        category_manager = new CategoryManager(prefs, source_manager);
        // Initialize ArticleManager early (before any article-related code)
        article_manager = new Managers.ArticleManager(this);
        navigation = new Managers.NavigationManager(this, prefs.category ?? "frontpage");
        // Initialize SearchManager for client-side article filtering
        search_manager = new Managers.SearchManager(this);

        // Connect ArticleManager signals for UI operations
        article_manager.request_show_load_more_button.connect(() => {
            if (content_view != null) {
                content_view.create_and_show_load_more_button();
            }
        });
        
        article_manager.request_hide_load_more_button.connect(() => {
            if (content_view != null) {
                content_view.hide_load_more_button();
            }
        });

        article_manager.request_reset_load_more_button.connect(() => {
            if (content_view != null) {
                content_view.reset_load_more_button();
            }
        });

        article_manager.request_remove_end_feed_message.connect(() => {
            if (content_view != null) {
                content_view.remove_end_of_feed_message();
            }
        });

        article_manager.request_show_toast.connect((message, persistent) => {
            if (persistent) {
                show_persistent_toast(message);
            } else {
                show_toast(message);
            }
        });

        // Instantiate view-state manager which owns URL/card mappings and viewed state
        view_state = new Managers.ViewStateManager(this);

        // Animation manager handles entrance/stagger animations for cards
        animation_manager = new Managers.AnimationManager(this);

        // Connect signal to update unread count badges when articles are viewed
        view_state.article_viewed.connect((url) => {
            if (sidebar_manager != null) {
                sidebar_manager.refresh_all_badge_counts();
            }
        });

        // Initialize in-memory cache and pending-downloads map
        // Capacity reduced to 30 (from 50) to prevent memory bloat with multiple sources
        // With all sources enabled, this prevents caching 200+ images in RAM
        // Use ImageCache for in-memory pixbuf caching; evictions/unrefs are
        // handled by ImageCache itself. The per-window `image_cache` is
        // instantiated below and will be set as the global ImageCache.
        // Initialize on-disk cache helper
        meta_cache = new MetaCache();
        article_state_store = new ArticleStateStore();
        image_cache = new ImageCache(256);
        // PreviewCacheManager and other legacy call sites reach the cache via
        // ImageCache.get_global() - without this, they operate on an unused
        // second singleton and calls like set_capacity() during category
        // switches silently do nothing to the cache that's actually in use.
        ImageCache.set_global(image_cache);
    // Initialize external image handler that owns download/cache logic
    image_manager = new ImageManager(this);        

    // Load CSS
    var css_provider = new Gtk.CssProvider();
        string? css_path = DataPathsUtils.find_data_file("style.css");
    if (css_path != null) {
        css_provider.load_from_path(css_path);
    }
    Gtk.StyleContext.add_provider_for_display(
        Gdk.Display.get_default(),
        css_provider,
        Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
    );

    // Build header bars for sidebar and content (will be added to NavigationPages)
    // Sidebar headerbar: refresh action leading, title centered, main menu
    // trailing - per GNOME HIG, a sidebar's own header carries the app-level
    // actions rather than the app icon.
    var sidebar_header = new Adw.HeaderBar();
    sidebar_header.add_css_class("flat");

    // Prefer our own vendored copy of an icon (app-id-prefixed, installed
    // under hicolor/scalable/actions - see meson.build) over the system
    // icon theme's version of the same name, since some distro icon
    // themes (e.g. Yaru) ship noticeably older glyphs for these than
    // current GNOME upstream. Falls back to the stock name if the
    // bundled one isn't installed yet (e.g. running straight from the
    // build dir without `ninja install`).
    string bundled_icon_name(string bare_name) {
        string prefixed = "io.github.thecalamityjoe87.Paperboy-" + bare_name;
        var theme = Gtk.IconTheme.get_for_display(Gdk.Display.get_default());
        if (theme != null && theme.has_icon(prefixed)) return prefixed;
        return bare_name;
    }

    // Refresh button shows a spinner in place of its icon while a fetch is
    // in flight (see loading_state.fetch_started/fetch_finished wiring
    // below, once loading_state exists) - matches the standard GNOME
    // pattern of a reload action becoming its own progress indicator
    // rather than just disabling.
    var refresh_icon = new Gtk.Image.from_icon_name(bundled_icon_name("view-refresh-symbolic"));
    refresh_spinner = SpinnerUtils.create();
    refresh_stack = new Gtk.Stack();
    refresh_stack.add_named(refresh_icon, "icon");
    refresh_stack.add_named(refresh_spinner, "spinner");
    refresh_stack.set_visible_child_name("icon");

    var refresh_btn = new Gtk.Button();
    refresh_btn.add_css_class("flat");
    refresh_btn.set_child(refresh_stack);
    refresh_btn.set_tooltip_text(_("Refresh news"));
    refresh_btn.clicked.connect (() => {
        // Reloads what's in front: an open article, else the page.
        if (standalone_sheet != null && standalone_sheet.is_open()) standalone_sheet.reload();
        else if (article_sheet != null && article_sheet.is_open()) article_sheet.reload();
        else fetch_news();
    });
    sidebar_header.pack_start(refresh_btn);

    // App title for sidebar (centered) - Adw.WindowTitle (not a plain
    // Gtk.Label) so it picks up the same bold title weight every other
    // libadwaita app's headerbar title uses.
    var sidebar_title = new Adw.WindowTitle("Paperboy", "");
    sidebar_header.set_title_widget(sidebar_title);

    // Main menu, on the sidebar's trailing (right) side
    var menu = new Menu();
    menu.append(_("Preferences"), "app.change-source");
    menu.append(_("Manage Locations"), "app.manage-locations");
    menu.append(_("Hide Sidebar"), "win.hide-sidebar");
    menu.append(_("Show Welcome Tour"), "app.show-onboarding");
    menu.append(_("About Paperboy"), "app.about");
    menu.append(_("Quit"), "app.quit");

    var menu_button = new Gtk.MenuButton();
    menu_button.set_icon_name(bundled_icon_name("open-menu-symbolic"));
    menu_button.set_menu_model(menu);
    menu_button.set_tooltip_text(_("Main Menu"));
    sidebar_header.pack_end(menu_button);

    // The compact sidebar's header only has room for the menu.
    var compact_menu_button = new Gtk.MenuButton();
    compact_menu_button.set_icon_name(bundled_icon_name("open-menu-symbolic"));
    compact_menu_button.set_menu_model(menu);
    compact_menu_button.set_tooltip_text(_("Main Menu"));
    var compact_header = new Adw.HeaderBar();
    compact_header.add_css_class("flat");
    compact_header.set_show_start_title_buttons(false);
    compact_header.set_show_end_title_buttons(false);
    compact_header.set_title_widget(compact_menu_button);

    // Content headerbar with search and window controls
    var content_header = new Adw.HeaderBar();

    // Sidebar button (see SidebarModeController). Not a Gtk.ToggleButton, whose
    // "checked" background would stay on while the sidebar is shown.
    var sidebar_toggle = new Gtk.Button();
    sidebar_toggle.add_css_class("flat");
    sidebar_toggle.set_icon_name(bundled_icon_name("sidebar-show-symbolic"));
    var sidebar_toggle_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
    sidebar_toggle_box.append(sidebar_toggle);
    content_header.pack_start(sidebar_toggle_box);

    // Back and Forward between pages, like a browser's.
    var back_button = new Gtk.Button.from_icon_name(bundled_icon_name("go-previous-symbolic"));
    back_button.add_css_class("flat");
    back_button.set_tooltip_text(_("Back"));
    var forward_button = new Gtk.Button.from_icon_name(bundled_icon_name("go-next-symbolic"));
    forward_button.add_css_class("flat");
    forward_button.set_tooltip_text(_("Forward"));
    content_header.pack_start(back_button);
    content_header.pack_start(forward_button);
    navigation.attach_buttons(back_button, forward_button);
    navigation.attach_shortcuts();

    // Search bar in the center
    var search_container = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);

    var search_entry = new Gtk.SearchEntry();
    search_entry.set_placeholder_text(_("Search news for keywords…"));
    search_entry.set_max_width_chars(40);
    search_container.append(search_entry);

    content_header.set_title_widget(search_container);

    // Connect search entry to search manager (with debouncing) - or, while
    // on the Podcasts page, to PodcastManager's own debounced live
    // PodcastIndex search instead (see PodcastManager.search()'s doc
    // comment for why this can't just be client-side filtering like news).
    ulong search_changed_handler_id = search_entry.search_changed.connect(() => {
        if (prefs.category == "podcasts") {
            if (podcast_manager != null) podcast_manager.search(search_entry.get_text());
            return;
        }
        if (prefs.category == Managers.PodcastLibraryManager.CATEGORY_ID) {
            if (podcast_library_manager != null) podcast_library_manager.search(search_entry.get_text());
            return;
        }
        if (prefs.category == "magazines") {
            if (magazine_manager != null) magazine_manager.search(search_entry.get_text());
            return;
        }
        if (search_manager != null) {
            search_manager.update_query(search_entry.get_text());
        }
    });

    // GtkSearchEntry's built-in clear (X) icon emits "stop-search" instead
    // of "search-changed", so clearing the box that way would otherwise
    // never reach the handler above and leave the search results showing.
    ulong stop_search_handler_id = search_entry.stop_search.connect(() => {
        if (prefs.category == "podcasts") {
            if (podcast_manager != null) podcast_manager.search(search_entry.get_text());
            return;
        }
        if (prefs.category == Managers.PodcastLibraryManager.CATEGORY_ID) {
            if (podcast_library_manager != null) podcast_library_manager.search(search_entry.get_text());
            return;
        }
        if (prefs.category == "magazines") {
            if (magazine_manager != null) magazine_manager.search(search_entry.get_text());
            return;
        }
        if (search_manager != null) {
            search_manager.update_query(search_entry.get_text());
        }
    });

    // Create SidebarManager (logic only)
    sidebar_manager = new SidebarManager(this);
    notification_manager = new Managers.NotificationManager(this, app);

    // When saved articles finish loading, refresh badge counts so the
    // "Saved" badge appears promptly on startup.
    if (article_state_store != null) {
        article_state_store.saved_articles_loaded.connect(() => {
            if (sidebar_manager != null) sidebar_manager.refresh_all_badge_counts();

            // If the user was viewing Saved when the app started, the
            // saved articles may have been loaded after `fetch_news()`
            // ran. In that case, re-run `fetch_news()` so the Saved
            // view is populated now that saved articles are available.
            var p = NewsPreferences.get_instance();
            if (p != null && p.category == "saved") {
                Idle.add(() => {
                    update_content_header();
                    fetch_news();
                    return false;
                });
            }
        });

        // Same idea as saved_articles_loaded above, for History.
        article_state_store.history_loaded.connect(() => {
            var p = NewsPreferences.get_instance();
            if (p != null && p.category == "history") {
                Idle.add(() => {
                    update_content_header();
                    fetch_news();
                    return false;
                });
            }
        });
    }

    // Create SidebarView (UI only)
    sidebar_view = new SidebarView(this, sidebar_manager);

    // Podcast playback: constructed once for the app's whole lifetime,
    // before the sidebar/mini-player are built, so the bar can bind to its
    // signals unconditionally with no null-checks.
    podcast_playback = new Managers.PodcastPlaybackManager();
    podcast_player_bar = new PodcastPlayerBar(podcast_playback, prefs, this);
    podcast_pane = new PodcastPane(this, podcast_playback);

    // Restore whatever episode was loaded (playing or paused) the last time
    // the app closed, always coming back paused rather than auto-playing.
    var last_session = Paperboy.PodcastPlaybackStateStore.get_instance().get_last_session();
    if (last_session != null) {
        podcast_playback.load_paused(last_session.episode, last_session.position_ns, last_session.rate);
        podcast_playback.refresh_episode_queue(Paperboy.PodcastPlaybackStateStore.get_instance().get_last_queue());
        // Subscribed shows also get refreshed by the sidebar's startup new-episode check.
        int64 restored_feed_id = last_session.episode.feed_id;
        if (restored_feed_id > 0) {
            Paperboy.PodcastIndexService.get_instance().episodes_for_feed(restored_feed_id, 20, (episodes) => {
                podcast_playback.refresh_episode_queue(episodes);
            });
        }
    }

    // Listen for category selections and trigger fetch/update from the window
    sidebar_manager.category_selected.connect((category) => {
        // End the previous view's session now, not when the new view's (sometimes deferred) fetch starts.
        FetchContext.begin_new(this);

        // Podcasts/Magazines each return early below, before ever reaching
        // fetch_news() - hide_additive_feature_containers() has to run
        // here too, not just inside fetch_news(), or navigating to either
        // (including via a CategorySection's own "Go to" button, which
        // fires this same signal) leaves whatever additive container
        // (Sports scores, Stocks ticker, My Feed's extra rows) was showing
        // on the previous page stuck visible underneath it.
        hide_additive_feature_containers();

        // The magazine reader is a root-level overlay, independent of the
        // page underneath - same as the podcast pane below, it wouldn't
        // otherwise close itself when navigating to another view.
        if (category != "magazines" && magazine_reader_sheet != null && magazine_reader_sheet.is_open()) {
            magazine_reader_sheet.close();
        }

        // Every navigation starts at the top of the new page, regardless
        // of how far down the previous one was scrolled - content just
        // being rebuilt in place (as Podcasts/Magazines/fetch_news() all
        // do) doesn't reset main_scrolled's own scroll position on its
        // own. Most noticeable now that My Feed's own extra preview rows
        // can push it tall enough to be mid-scroll when you tap a "Go to"
        // button, but this applies to every category switch.
        if (content_view != null && content_view.main_scrolled != null) {
            content_view.forget_user_scroll();
            content_view.main_scrolled.get_vadjustment().set_value(0);
        }

        // Clearing the search box here is just resetting UI/state before
        // this handler does its own rebuild (podcast_manager.show() or
        // fetch_news() below) - letting search_entry.set_text("") fire the
        // normal search-changed/stop-search handlers would run the search
        // pipeline's OWN restore path (which itself now calls fetch_news(),
        // see ContentView.filter_by_query's RESTORE MODE) right before this
        // handler's rebuild, i.e. two full fetch_news() calls back to back
        // for one navigation. Block those signals around the programmatic
        // clear and reset SearchManager's state directly instead, so only
        // this handler's own rebuild actually runs.
        GLib.SignalHandler.block(search_entry, search_changed_handler_id);
        GLib.SignalHandler.block(search_entry, stop_search_handler_id);
        if (category == "podcasts") {
            // Podcasts renders into ContentView's own hero_container/
            // category_sections_container - the exact containers Top
            // Ten/Front Page already use - instead of a separate page, so
            // it inherits the same header, margins, scroll-fade chrome,
            // and hero-card layout. See PodcastManager.show(). Leaving
            // podcasts back to any news category runs through fetch_news()
            // below as normal, whose LayoutManager.prepare_for_new_fetch()
            // already clears these same containers unconditionally, so no
            // podcast-specific teardown is needed here.
            search_entry.set_placeholder_text(_("Search podcasts…"));
            search_entry.set_text("");
            if (search_manager != null) search_manager.reset_query_state();
            GLib.SignalHandler.unblock(search_entry, search_changed_handler_id);
            GLib.SignalHandler.unblock(search_entry, stop_search_handler_id);
            if (magazine_manager != null) magazine_manager.set_header_buttons_visible(false);
            if (podcast_manager != null) podcast_manager.show();
            return;
        }
        if (category == Managers.PodcastLibraryManager.CATEGORY_ID) {
            // Same containers and same reasoning as Discover Podcasts above.
            search_entry.set_placeholder_text(_("Search your library…"));
            search_entry.set_text("");
            if (search_manager != null) search_manager.reset_query_state();
            GLib.SignalHandler.unblock(search_entry, search_changed_handler_id);
            GLib.SignalHandler.unblock(search_entry, stop_search_handler_id);
            if (magazine_manager != null) magazine_manager.set_header_buttons_visible(false);
            if (podcast_library_manager != null) podcast_library_manager.show();
            return;
        }
        // Leaving Podcasts for a news category - the detail pane is an
        // overlay independent of ContentView's containers, so it wouldn't
        // otherwise close itself when the underlying page changes.
        if (podcast_pane != null) podcast_pane.close();
        if (category != "magazines" && magazine_manager != null) magazine_manager.set_header_buttons_visible(false);
        if (content_view != null && content_view.clear_history_button != null) {
            content_view.clear_history_button.set_visible(category == "history");
        }
        search_entry.set_placeholder_text(category == "magazines" ? _("Search magazines…") : _("Search news for keywords…"));
        search_entry.set_text("");
        if (search_manager != null) search_manager.reset_query_state();
        GLib.SignalHandler.unblock(search_entry, search_changed_handler_id);
        GLib.SignalHandler.unblock(search_entry, stop_search_handler_id);
        // Magazines is the same "renders into ContentView's own containers
        // instead of a separate page" idea as Podcasts above, just with its
        // own dedicated magazine_library_flow grid rather than the hero/
        // category rows.
        if (category == "magazines") {
            if (magazine_manager != null) magazine_manager.show();
            return;
        }
        if (category == "frontpage") {
            fetch_news();
            return;
        }
        Idle.add(() => {
            fetch_news();
            update_personalization_ui();
            return false;
        });
    });

    // Build sidebar immediately (not in Idle) to ensure widgets exist before fetch_news()
    sidebar_manager.rebuild_sidebar();

    // Manually trigger badge refresh BEFORE fetch_news() sets initial_phase = true
    // rebuild_sidebar() calls refresh_all_badge_counts() which defers to Idle and checks initial_phase
    // So we need to call all_badges_refresh_requested() directly here to show cached counts immediately
    sidebar_manager.all_badges_refresh_requested();

    // Request the completed navigation page from the view (use the
    // `sidebar_header` built earlier above), with the podcast mini-player
    // pinned to the sidebar's bottom edge.
    Adw.NavigationPage sidebar_page = sidebar_view.build_navigation_page(sidebar_header, compact_header, SidebarModeController.FULL_WIDTH, podcast_player_bar);

    // Wrap content in a NavigationPage for NavigationSplitView
    // We need to create the content page after setting up root_overlay
    
    // Build main content UI in a separate helper object so the window
    // constructor stays concise. ContentView constructs the widgets and
    // exposes them; we then wire them into the existing NewsWindow fields.
    content_view = new ContentView(prefs);
    content_view.set_window(this);
    category_label = content_view.category_label;
    category_subtitle = content_view.category_subtitle;
    category_icon_holder = content_view.category_icon_holder;
    content_box = content_view.content_box;
    main_scrolled = content_view.main_scrolled;
    // Instantiate LayoutManager and wire container refs
    layout_manager = new Managers.LayoutManager(this);
    layout_manager.main_content_container = content_view.main_content_container;
    // Also keep the legacy `main_content_container` field set so other
    // managers (like LoadingStateManager) that still reference
    // `window.main_content_container` continue to work during refactor.
    this.main_content_container = content_view.main_content_container;
    layout_manager.hero_container = content_view.hero_container;
    layout_manager.hero_trending_separator = content_view.hero_trending_separator;
    layout_manager.trending_section_wrapper = content_view.trending_section_wrapper;
    layout_manager.trending_label = content_view.trending_label;
    layout_manager.trending_hero_container = content_view.trending_hero_container;
    layout_manager.podcasts_hero_title = content_view.podcasts_hero_title;
    layout_manager.podcast_search_flow = content_view.podcast_search_flow;
    layout_manager.featured_box = content_view.featured_box;
    layout_manager.columns_row = content_view.columns_row;
    layout_manager.category_sections_container = content_view.category_sections_container;
    layout_manager.hero_frontpage_separator = content_view.hero_frontpage_separator;
    layout_manager.content_area = content_view.content_area;
    // Ensure UI containers are visible after wiring
    layout_manager.hero_container?.set_visible(true);
    layout_manager.columns_row?.set_visible(true);
    content_box?.set_visible(true);
    // Ensure hero container visibility via helper
    layout_manager.ensure_hero_container_visible();
    // Wire loading/overlay widgets into LoadingStateManager (manager owns these now)
    loading_state = new Managers.LoadingStateManager(this);
    loading_state.fetch_started.connect(() => {
        if (refresh_stack != null) refresh_stack.set_visible_child_name("spinner");
    });
    loading_state.fetch_finished.connect(() => {
        if (refresh_stack != null) refresh_stack.set_visible_child_name("icon");
    });
    loading_state.loading_container = content_view.loading_container;
    loading_state.loading_spinner = content_view.loading_spinner;
    loading_state.loading_label = content_view.loading_label;
    loading_state.personalized_message_box = content_view.personalized_message_box;
    loading_state.personalized_message_label = content_view.personalized_message_label;
    loading_state.personalized_message_sub_label = content_view.personalized_message_sub_label;
    loading_state.personalized_message_action = content_view.personalized_message_action;
    loading_state.local_news_message_box = content_view.local_news_message_box;
    loading_state.local_news_title = content_view.local_news_title;
    loading_state.local_news_hint = content_view.local_news_hint;
    loading_state.local_news_button = content_view.local_news_button;
    loading_state.error_message_box = content_view.error_message_box;
    loading_state.error_icon = content_view.error_icon;
    loading_state.error_message_label = content_view.error_message_label;
    loading_state.error_retry_button = content_view.error_retry_button;

    // Ensure all overlay widgets are initially hidden
    if (loading_state.loading_container != null) loading_state.loading_container.set_visible(false);
    if (loading_state.personalized_message_box != null) loading_state.personalized_message_box.set_visible(false);
    if (loading_state.local_news_message_box != null) loading_state.local_news_message_box.set_visible(false);
    if (loading_state.error_message_box != null) loading_state.error_message_box.set_visible(false);

    // Ensure local-news UI is updated once widgets are wired. This makes
    // our debug logging in LoadingStateManager visible during startup.
    if (loading_state != null) loading_state.update_local_news_ui();

    // Initialize HeaderManager and wire its widget references
    header_manager = new HeaderManager(this);
    header_manager.category_label = category_label;
    header_manager.category_subtitle = category_subtitle;
    header_manager.category_icon_holder = category_icon_holder;

    // LoadingStateManager already initialized and wired above

    // Split view: sidebar + content
    split_view = new Adw.OverlaySplitView();
    split_view.set_sidebar_position(Gtk.PackType.START);
    split_view.show_sidebar = true; // Start with sidebar shown
    // Podcasts renders directly into ContentView's own containers
    // (hero_container, category_sections_container - the same ones Top
    // Ten/Front Page use) rather than a separate page, so it shares the
    // exact same header/margins/scroll-fade chrome and hero-card layout.
    // See PodcastManager.show(). Not routed through
    // FetchNewsController/ArticleManager/LayoutManager themselves, but
    // deliberately reuses fetch_news()'s existing LayoutManager cleanup
    // (prepare_for_new_fetch clears these same containers unconditionally)
    // to tear down podcast content when the user navigates to a news
    // category - see the category_selected handler above.
    podcast_manager = new Managers.PodcastManager(this, content_view, podcast_playback, podcast_pane);
    // My Library - same containers/approach as Discover Podcasts above.
    podcast_library_manager = new Managers.PodcastLibraryManager(this, content_view, podcast_playback);
    magazine_manager = new Managers.MagazineLibraryManager(this, content_view);
    magazine_reader_sheet = new MagazineReaderSheet(this);

    // Wrap content in a NavigationView so we can slide in a preview page
    nav_view = new Adw.NavigationView();
    // Swiping the page area goes Back and Forward (NavigationManager).
    var page_swipe = new PageSwipeArea(content_view.main_scroll_overlay);
    navigation.attach_swipe(page_swipe);
    var main_page = new Adw.NavigationPage(page_swipe, "Main");
    nav_view.push(main_page);

    // Create a root overlay that wraps the NavigationView so we can
    // overlay the personalized-message box across the entire visible
    // viewport (not just the inner scrolled content). This makes centering
    // reliable regardless of scroll/content size.
    root_overlay = new Gtk.Overlay();
    root_overlay.set_child(nav_view);
    
    // Create article preview overlay split view (slides in from right)
    article_preview_split = new Adw.OverlaySplitView();
    article_preview_split.set_show_sidebar(false);
    article_preview_split.set_sidebar_position(Gtk.PackType.END); // Right side
    // Make the slide-out preview slightly wider (+5% from the trimmed size)
    // User requested a small increase for better legibility.
    article_preview_split.set_max_sidebar_width(420);
    article_preview_split.set_min_sidebar_width(294);
    article_preview_split.set_sidebar_width_fraction(0.29);
    article_preview_split.set_collapsed(true); // Always overlay, never push content
    article_preview_split.set_enable_show_gesture(false); // Disable swipe to prevent accidental opens
    article_preview_split.set_enable_hide_gesture(true);  // Allow swipe to close

    // Defensive: if the OverlaySplitView hides the sidebar via a gesture
    // or internal handler (e.g. built-in Escape handling), ensure the
    // dim overlay is also cleared and preview_closed is invoked so the
    // main view is restored consistently.
    article_preview_split.notify["show-sidebar"].connect(() => {
        if (!article_preview_split.get_show_sidebar()) {
            if (view_state != null && view_state.last_previewed_url != null && view_state.last_previewed_url.length > 0) {
                preview_closed(view_state.last_previewed_url);
            } else {
                if (dim_overlay != null) dim_overlay.set_visible(false);
            }
        }
    });
    
    // Create article preview content container
    article_preview_content = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
    var preview_scrolled = new Gtk.ScrolledWindow();
    preview_scrolled.set_child(article_preview_content);
    preview_scrolled.set_vexpand(true);
    preview_scrolled.set_hexpand(false);
    preview_scrolled.set_propagate_natural_width(false);

    // Wrap scrolled window in a box for proper rounded corner rendering
    var preview_wrapper = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
    preview_wrapper.append(preview_scrolled);
    preview_wrapper.set_vexpand(true);
    preview_wrapper.set_hexpand(false);
    preview_wrapper.add_css_class("article-preview-panel");
    
    article_preview_split.set_sidebar(preview_wrapper);
    
    // Create dim overlay to disable main area when article preview is open
    dim_overlay = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
    dim_overlay.set_vexpand(true);
    dim_overlay.set_hexpand(true);
    dim_overlay.set_visible(false);
    dim_overlay.add_css_class("dim-overlay");
    
    // Add click handler to close preview when clicking the dim overlay
    var dim_click = new Gtk.GestureClick();
    // Only treat clicks on the dim overlay as a request to close the
    // preview when they occur outside the preview sidebar itself. If the
    // user clicks inside the sidebar (the preview panel), ignore the
    // click so the preview's internal controls can handle it.
    dim_click.pressed.connect((n_press, x, y) => {
            // If the sidebar is visible, compute its approximate left edge
            // and ignore clicks that fall inside it. Use the window width
            // and the preview wrapper width to compute the sidebar region.
            if (article_preview_split.get_show_sidebar()) {
                int win_w = this.get_width();
                int sidebar_w = preview_wrapper.get_width();
                if (win_w > 0 && sidebar_w > 0) {
                    double sidebar_left = (double)(win_w - sidebar_w);
                    if (x >= sidebar_left) {
                        // Click occurred inside the preview panel — ignore it
                        return;
                    }
                }
            }

            article_preview_split.set_show_sidebar(false);
            // Call preview_closed with the last URL to properly mark viewed and restore scroll
            if (view_state != null && view_state.last_previewed_url != null && view_state.last_previewed_url.length > 0) {
                preview_closed(view_state.last_previewed_url);
            } else {
                if (dim_overlay != null) dim_overlay.set_visible(false);
            }
    });
    dim_overlay.add_controller(dim_click);
    
    root_overlay.add_overlay(dim_overlay);
    
    // Add the personalized message overlay on top of the root overlay
    if (loading_state.personalized_message_box != null) root_overlay.add_overlay(loading_state.personalized_message_box);

    // Reparent the initial loading spinner overlay from the inner
    // `main_overlay` to `root_overlay` so it truly centers within the
    // visible viewport (not just the scrolled content area).
    if (loading_state.loading_container != null) {
        content_view.main_overlay.remove_overlay(loading_state.loading_container);
        root_overlay.add_overlay(loading_state.loading_container);
    }

    // Local News overlay: wire its button to open the Set Location prefs dialog.
    if (loading_state.local_news_button != null) {
        loading_state.local_news_button.clicked.connect(() => {
            location_dialog.show(this);
        });
    }

    // My Feed and Daily Brief overlay: wire its button to open preferences
    // directly on the Personalization page.
    if (loading_state.personalized_message_action != null) {
        loading_state.personalized_message_action.clicked.connect(() => {
            bool is_brief = prefs.category == Managers.DailyBriefPage.CATEGORY_ID;
            PrefsDialog.show_preferences_dialog(this, true, false, false, false, is_brief);
        });
    }

    if (loading_state.local_news_message_box != null) root_overlay.add_overlay(loading_state.local_news_message_box);

    // Add error message overlay and wire up retry button
    if (loading_state.error_retry_button != null) {
        loading_state.error_retry_button.clicked.connect(() => {
            if (loading_state.error_message_box != null) loading_state.error_message_box.set_visible(false);
            fetch_news();
        });
    }
    if (loading_state.error_message_box != null) root_overlay.add_overlay(loading_state.error_message_box);

    // Create the in-app article sheet overlay (WebKit-based) and add it
    this.article_sheet = new ArticleSheet(this);
    root_overlay.add_overlay(this.article_sheet.get_widget());
    this.article_sheet.enable_article_navigation();
    this.article_sheet.open_changed.connect(() => {
        refresh_btn.set_tooltip_text(article_sheet.is_open() ? _("Reload article") : _("Refresh news"));
    });

    // Podcast detail pane: slides up from the bottom edge of the content
    // view specifically (full width of this column, not the whole window
    // or the sidebar) - added as a root_overlay overlay the same way
    // article_sheet is above, so it's scoped to exactly the same content
    // area article_preview_split's right-side preview covers. See
    // PodcastPane's doc comment for why this is a plain Gtk.Revealer
    // rather than Adw.BottomSheet.
    root_overlay.add_overlay(podcast_pane.revealer);
    root_overlay.add_overlay(magazine_reader_sheet.revealer);

    // Wrap root_overlay with article preview split
    article_preview_split.set_content(root_overlay);
    
    // Wrap content in ToolbarView with headerbar
    var content_toolbar = new Adw.ToolbarView();
    content_toolbar.add_top_bar(content_header);
    content_toolbar.set_content(article_preview_split);
    
    content_dialog_host = DialogUtils.create_host(content_toolbar);
    if (content_dialog_host != null) {
        // The window-level host blocked the sidebar while a dialog was up; keep that.
        unowned Adw.NavigationPage sidebar_ref = sidebar_page;

        // Mirrors the dialog's own backdrop dimming over the sidebar.
        sidebar_dialog_dim = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        sidebar_dialog_dim.add_css_class("sidebar-dialog-dim");
        sidebar_dialog_dim.set_can_target(false);
        sidebar_dialog_dim.set_opacity(0);
        var sidebar_child = sidebar_page.get_child();
        var sidebar_overlay = new Gtk.Overlay();
        sidebar_page.set_child(sidebar_overlay);
        sidebar_overlay.set_child(sidebar_child);
        sidebar_overlay.add_overlay(sidebar_dialog_dim);

        content_dialog_host.notify["visible-dialog"].connect((obj, pspec) => {
            Adw.Dialog? visible = null;
            obj.get("visible-dialog", out visible);
            sidebar_ref.set_can_target(visible == null);
            if (visible != null) bind_sidebar_dim(visible);
        });
    }

    // Create NavigationPage for main content
    var content_page = new Adw.NavigationPage(content_dialog_host ?? content_toolbar, "Content");

    // Set sidebar and content pages for NavigationSplitView
    split_view.set_sidebar(sidebar_page);
    split_view.set_content(content_page);

    sidebar_mode = new SidebarModeController(this, sidebar_view, sidebar_toggle, sidebar_header, content_header, refresh_btn);

    split_view.notify["show-sidebar"].connect(() => {
        update_main_content_size(split_view.show_sidebar);
    });

    // Initialize main content container size for initial state
    update_main_content_size(true);

    // Set the constructed split view as the window content
    set_content(split_view);

        // Initialize toast manager with root_overlay so custom toasts
        // can be positioned in the content area without blocking scrolling
        toast_manager = new ToastManager();
        current_toast_widget = null;
        
        // Connect toast manager signals to handle GTK overlay manipulation
        toast_manager.request_show_toast.connect((message, persistent) => {
            // Dismiss any existing toast
            if (current_toast_widget != null) {
                root_overlay.remove_overlay(current_toast_widget);
                current_toast_widget = null;
            }
            
            // Create and show new toast
            current_toast_widget = ToastWidget.create_toast_widget(message, true, () => {
                if (toast_manager != null) {
                    toast_manager.clear_persistent_toast();
                }
            });
            root_overlay.add_overlay(current_toast_widget);
        });
        
        toast_manager.request_dismiss_toast.connect(() => {
            if (current_toast_widget != null) {
                // Save scroll position before removing overlay to prevent jump
                double saved_scroll_pos = 0.0;
                if (content_view != null && content_view.main_scrolled != null) {
                    var vadj = content_view.main_scrolled.get_vadjustment();
                    saved_scroll_pos = vadj.get_value();
                }

                root_overlay.remove_overlay(current_toast_widget);
                current_toast_widget = null;

                // Restore scroll position after overlay removal
                if (content_view != null && content_view.main_scrolled != null) {
                    var vadj = content_view.main_scrolled.get_vadjustment();
                    vadj.set_value(saved_scroll_pos);
                }
            }
        });

        // Initialize feed update manager for automatic RSS feed updates
        feed_updater = new FeedUpdateManager(this);
        feed_updater.awaited_feed_generated.connect(on_awaited_feed_generated);
        feed_updater.request_show_toast.connect((message) => {
            show_toast(message);
        });

        breaking_news_watcher = new Managers.BreakingNewsWatcher(this);
        if (notification_manager != null) notification_manager.watch_breaking_news(breaking_news_watcher);
        breaking_news_watcher.start();

        category_updater = new Managers.CategoryUpdateManager(this);
        if (notification_manager != null) notification_manager.watch_categories(category_updater);

        daily_brief = new Managers.DailyBriefManager(this);
        daily_brief_page = new Managers.DailyBriefPage(this, content_view, daily_brief, podcast_playback);
        if (notification_manager != null) notification_manager.watch_daily_brief(daily_brief);
        daily_brief.unseen_changed.connect(() => { sidebar_manager.update_brief_new_dot(); });
        sidebar_manager.update_brief_new_dot();

        // Create session with timeout (max_conns properties are read-only in libsoup3)
        session = new Soup.Session() {
            timeout = 10 // Default timeout in seconds (reduced for faster failure recovery)
        };

        // Initialize article window with image handler for loading preview images
        article_pane = new ArticlePane(nav_view, this, image_manager);
        article_pane.set_preview_overlay(article_preview_split, article_preview_content);

        // Add keyboard event controller for closing article preview with Escape
        var key_controller = new Gtk.EventControllerKey();
        key_controller.key_pressed.connect((keyval, keycode, state) => {
            // Escape: close preview
            if (keyval == Gdk.Key.Escape && article_preview_split.get_show_sidebar()) {
                // Close the preview pane visually first
                article_preview_split.set_show_sidebar(false);
                if (view_state != null && view_state.last_previewed_url != null && view_state.last_previewed_url.length > 0) {
                    preview_closed(view_state.last_previewed_url);
                } else {
                    if (dim_overlay != null) dim_overlay.set_visible(false);
                }

                // Defensive: always ensure the dim overlay is hidden after handling Escape.
                if (dim_overlay != null) dim_overlay.set_visible(false);

                return true;
            }
            return false;
        });
        nav_view.add_controller(key_controller);

        // Add click event controller to main content area to close preview when clicking outside
        var main_click_controller = new Gtk.GestureClick();
        // Similar to the dim overlay, ignore clicks that occur inside the
        // preview sidebar area so interactions within the preview don't
        // immediately close it.
        main_click_controller.pressed.connect((n_press, x, y) => {
            // Only close if article preview is open
            if (!article_preview_split.get_show_sidebar()) return;
            if (article_preview_split.get_show_sidebar()) {
                int win_w = this.get_width();
                int sidebar_w = preview_wrapper.get_width();
                if (win_w > 0 && sidebar_w > 0) {
                    double sidebar_left = (double)(win_w - sidebar_w);
                    if (x >= sidebar_left) {
                        // Click is inside the preview panel — ignore it
                        return;
                    }
                }
            }

            article_preview_split.set_show_sidebar(false);
            // Call preview_closed to properly mark viewed and restore scroll
            if (view_state != null && view_state.last_previewed_url != null && view_state.last_previewed_url.length > 0) {
                preview_closed(view_state.last_previewed_url);
            } else {
                if (dim_overlay != null) dim_overlay.set_visible(false);
            }
        });
        split_view.add_controller(main_click_controller);

        // Listen for theme changes to live-switch custom icons
        var sm = Adw.StyleManager.get_default();
        if (sm != null) {
            // When the theme's dark property changes, update sidebar icons
            // and the category icon in the header so bundled mono icons can
            // be swapped for their white variants or back to the original
            // variant as appropriate.
            sm.notify["dark"].connect(() => {
                if (sidebar_view != null) sidebar_view.update_icons_for_theme();
                // Update the category icon in the header so bundled
                // mono icons can swap to their white variants in dark
                // mode as well.
                update_category_icon();
                // Same idea for the Stocks ticker's "Markets Today" header
                // icon - it's built once and reused across polls (see
                // StocksTickerController), so it's never otherwise
                // re-resolved after the theme changes.
                StocksTickerController.refresh_icon_for_theme();
                // And the centered empty state (History/Saved/Magazines),
                // which may be on screen during the switch.
                if (loading_state != null) loading_state.refresh_empty_icon_for_theme();
            });
        }

        // initial state and fetch
        update_sidebar_for_source();
        var prefs_local = NewsPreferences.get_instance();
        // Front Page comes from the backend, so first run can load it behind onboarding.
        if (prefs_local != null && prefs_local.first_run) {
            fetch_news();
        } else {
            // If viewing "saved" category, check if saved articles are already loaded
            // (they load synchronously in ArticleStateStore constructor, so signal may have
            // already fired before we connected the handler at line 333)
            if (prefs_local != null && prefs_local.category == "podcasts") {
                // Podcasts isn't a FetchNewsController category - it renders
                // directly into ContentView's containers via PodcastManager
                // (see the sidebar's category_selected handler above).
                // Calling fetch_news() here instead would leave the loading
                // spinner stuck forever, since nothing in that pipeline
                // recognizes "podcasts" or ever calls fetch_finished().
                search_entry.set_placeholder_text(_("Search podcasts…"));
                if (podcast_manager != null) podcast_manager.show();
            } else if (prefs_local != null && prefs_local.category == Managers.PodcastLibraryManager.CATEGORY_ID) {
                search_entry.set_placeholder_text(_("Search your library…"));
                if (podcast_library_manager != null) podcast_library_manager.show();
            } else if (prefs_local != null && prefs_local.category == "magazines") {
                // Same reasoning as the podcasts branch above - Magazines
                // isn't a FetchNewsController category either.
                search_entry.set_placeholder_text(_("Search magazines…"));
                if (magazine_manager != null) magazine_manager.show();
            } else if (prefs_local != null && prefs_local.category == "saved") {
                // Check if saved articles are already loaded (get_saved_count() always works)
                if (article_state_store != null && article_state_store.get_saved_count() >= 0) {
                    // Articles already loaded, fetch immediately
                    Idle.add(() => {
                        update_content_header();
                        fetch_news();
                        return false;
                    });
                }
                // Otherwise, the saved_articles_loaded handler will trigger fetch when ready
            } else {
                fetch_news();
            }
        }

        // Debug-only: PAPERBOY_LEAK_TEST=1 headlessly drives repeated
        // search->clear cycles and logs RSS, for reproducing memory issues
        // without a rendered window - see run_leak_test().
        string? leak_test = GLib.Environment.get_variable("PAPERBOY_LEAK_TEST");
        if (leak_test == "views") {
            run_view_cycle_test();
        } else if (leak_test != null) {
            run_leak_test();
        }

        // Background feed refresh starts after launch content has loaded.
        if (feed_updater != null && GLib.Environment.get_variable("PAPERBOY_LEAK_TEST") == null) {
            GLib.Timeout.add_seconds(45, () => {
                feed_updater.start();
                if (category_updater != null) category_updater.start();
                if (daily_brief != null) daily_brief.start();
                return false; // One-shot
            });
        }

        // Start the sports live-game poller (if enabled) with a short delay -
        // it's a lightweight score fetch, so it only waits for initial content to load.
        if (sports_live_indicator != null && prefs.sports_live_indicator_enabled && prefs.sports_scores_enabled) {
            GLib.Timeout.add_seconds(5, () => {
                sports_live_indicator.start();
                return false; // One-shot
            });
        }

        // Market status is a pure clock check (no network call), so it can
        // just start immediately rather than waiting like the pollers above.
        if (market_status != null) {
            market_status.start();
        }

    // Ensure the personalized message visibility is correct at startup
    update_personalization_ui();

        // If the saved state requested maximized, maximize now (do not treat maximized geometry as normal size)
            if (settings != null) {
                bool want_max = false;
                want_max = settings.get_boolean("window-maximized");
                if (want_max) {
                    maximize();
                }
            }

        // Geometry is saved on close (not on resize) so transient states
        // (like maximized) don't become stored as normal sizes.
        this.close_request.connect(() => {
            if (prefs.run_in_background) {
                enter_background();
                return true;
            }
            clean_up_for_quit();
            return false; // allow default handler to run
        });

        // However the window comes back: tray, notification, media controls or a second launch.
        this.notify["visible"].connect(() => {
            if (in_background && get_visible()) leave_background();
        });

        tray_manager = new Managers.TrayManager(this, app);

        // The hero carousel's crossfade animation can get stuck (blank
        // card) if the window is minimized/unfocused while a slide
        // transition is in flight, since the frame clock stops ticking but
        // the carousel's timer keeps firing regardless - see
        // HeroCarousel.force_settle(). Recover as soon as the window is
        // active (and thus painting) again.
        this.notify["is-active"].connect(() => {
            if (this.is_active && article_manager != null && article_manager.hero_carousel != null) {
                article_manager.hero_carousel.force_settle();
            }
        });
    }

    // A feed opened with no generated file yet: show it once generated, or say why it can't be.
    private void on_awaited_feed_generated(string old_url, string new_url, bool success) {
        if (prefs.category != "rssfeed:" + old_url && prefs.category != "rssfeed:" + new_url) return;
        GLib.debug("Feed refresh: awaited feed %s generated (success=%s), updating view", new_url, success.to_string());
        if (success) {
            prefs.category = "rssfeed:" + new_url;
            fetch_news();
        } else {
            hide_loading_spinner();
            show_error_message(_("Couldn't build a feed for this site right now. Paperboy will try again later."));
        }
    }

    // Public helper so external callers (e.g., dialogs) can close an open article preview
    public void close_article_preview() {
        if (article_preview_split != null && article_preview_split.get_show_sidebar()) {
            article_preview_split.set_show_sidebar(false);
        }
    }

    public void update_category_icon() {
        if (header_manager != null) header_manager.update_category_icon();
    }

    public void update_content_header() {
        if (header_manager != null) header_manager.update_content_header();
    }

    public void update_content_header_now() {
        if (header_manager != null) header_manager.update_content_header_now();
    }

    // Delegate personalization UI updates to the LoadingStateManager
    public void update_personalization_ui() {
        if (loading_state != null) loading_state.update_personalization_ui();
    }

    // Show or hide the Local News guidance overlay depending on whether
    // the user has configured a location and whether Local News is active.
    // Delegate local-news UI updates to the LoadingStateManager
    public void update_local_news_ui() {
        if (loading_state != null) loading_state.update_local_news_ui();
    }

    public void update_sidebar_for_source() {
        if (sidebar_manager != null) sidebar_manager.update_for_source_change();
    }

    public string category_display_name_for(string cat) {
        if (header_manager != null) {
            return header_manager.category_display_name_for(cat);
        }
        // Fallback to CategoryManager's static lookup if header_manager not ready
        return CategoryManager.get_category_display_name(cat);
    }

    public string category_chip_text(string category_id) {
        return CardBuilder.category_display_text(this, category_id);
    }

    public string get_source_name(NewsSource source) {
        return BuiltinSources.short_name(source);
    }

    public NewsSource infer_source_from_url(string? url) {
        return BuiltinSources.from_url(url);
    }

    public NewsSource resolve_source(string? source_name, string url) {
        return SourceManager.resolve_source(source_name, url);
    }

    // Build a source badge using the provided arbitrary source name (often
    // provided by external APIs) and article URL. This attempts to map the
    // name to a known NewsSource first; if that fails, it looks for a local
    // icon file derived from the source name. If no icon is found it falls
    // back to a text-only badge using the provided name.
    public Gtk.Widget build_source_badge_dynamic(string? source_name, string url, string? category_id) {
        return CardBuilder.build_source_badge_dynamic(this, source_name, url, category_id);
    }

    // Delegate marking an article viewed to the ViewStateManager
    public void mark_article_viewed(string url) {
        if (view_state != null) view_state.mark_article_viewed(url);
    }

    // Delegate preview-opened handling to the ViewStateManager
    public void preview_opened(string url, string? title = null, string? thumbnail_url = null, string? source_name = null, string? published = null, string? category_id = null) {
        if (view_state != null) view_state.preview_opened(url, title, thumbnail_url, source_name, published, category_id);
    }

    // Delegate preview-closed handling to the ViewStateManager
    public void preview_closed(string url) {
        if (view_state != null) view_state.preview_closed(url);
    }

    public void show_toast(string message) {
        if (toast_manager != null) {
            toast_manager.show_toast(message);
        }
    }

    public void show_persistent_toast(string message) {
        if (toast_manager != null) {
            toast_manager.show_persistent_toast(message);
        }
    }

    public void clear_persistent_toast() {
        if (toast_manager != null) {
            toast_manager.clear_persistent_toast();
        }
    }

    public void show_share_dialog(string url) {
        if (article_pane != null) {
            article_pane.show_share_dialog(url);
        }
    }

    // Branded placeholder for a specific article's built-in source.
    public void set_placeholder_image_for_source(Gtk.Picture image, int width, int height, NewsSource source) {
        PlaceholderBuilder.set_placeholder_image_for_source(image, width, height, source);
    }

    // Local-news specific placeholder: delegate to PlaceholderBuilder which
    // implements the shared drawing logic so both NewsWindow and ArticlePane
    // can reuse the same visuals.
    public void set_local_placeholder_image(Gtk.Picture image, int width, int height) {
        PlaceholderBuilder.set_local_placeholder_image(image, width, height);
    }

    // RSS feed specific placeholder: use the RSS feed's source logo from source_logos directory
    public void set_rss_placeholder_image(Gtk.Picture image, int width, int height, string source_name) {
        PlaceholderBuilder.set_rss_placeholder_image(image, width, height, source_name);
    }

    // Layout-related logic has been moved to LayoutManager; delegate to it.
    public int estimate_content_width() {
        if (layout_manager != null) return layout_manager.estimate_content_width();
        return 1280;
    }

    private void bind_sidebar_dim(Adw.Dialog dialog) {
        // A stacked dialog keeps following the one already dimming.
        var current = sidebar_dim_source.get() as Gtk.Widget;
        if (current != null && current.get_mapped()) return;

        var dimming = DialogUtils.find_dimming(dialog);
        if (dimming == null) return;
        sidebar_dim_source.set(dimming);
        dimming.bind_property("opacity", sidebar_dialog_dim, "opacity", GLib.BindingFlags.SYNC_CREATE);
        unowned Gtk.Widget dim_ref = sidebar_dialog_dim;
        dimming.unmap.connect(() => dim_ref.set_opacity(0));
    }

    private void update_main_content_size(bool sidebar_visible) {
        if (layout_manager != null) layout_manager.update_main_content_size(sidebar_visible);
    }

    public void maybe_refetch_hero_for(Gtk.Picture pic, HeroRequest info) {
        if (layout_manager != null) layout_manager.maybe_refetch_hero_for(pic, info);
    }

    public void show_loading_spinner() {
        if (loading_state != null) loading_state.show_loading_spinner();
    }
    
    public void hide_loading_spinner() {
        if (loading_state != null) loading_state.hide_loading_spinner();
    }

    // Show the global error overlay. If `msg` is provided it will be shown
    // in the overlay label; otherwise we use a generic "no articles" text.
    public void show_error_message(string? msg = null) {
        if (loading_state != null) loading_state.show_error_message(msg);

        // Also show a user-visible toast for immediate feedback
        string toast_msg = msg != null && msg.length > 0 ? msg : _("Failed to load articles. Please try again.");
        show_toast(toast_msg);
    }

    // Reveal main content (stop showing the loading spinner)
    public void reveal_initial_content() {
        if (loading_state != null) loading_state.reveal_initial_content();
    }

    // Helper to form memory cache keys that include requested size
    public string make_cache_key(string url, int w, int h) {
        // Use deterministic pixbuf keys: origin=url, include size
        return "pixbuf::url:%s::%dx%d".printf(url, w, h);
    }

    // Helper to mark that initial items have been added to the UI. If there are
    // no pending image loads, reveal the UI immediately.
    public void mark_initial_items_populated() {
        if (loading_state != null) loading_state.mark_initial_items_populated();
    }

    // Clean up memory by releasing old textures and widget references
    public void cleanup_old_content() {
        // Force clear all Picture widgets to release texture references
        foreach (var pic in view_state != null ? view_state.url_to_picture.values : new Gee.ArrayList<Gtk.Picture>()) {
            pic.set_paintable(null);
        }
        
        // Clear URL-to-widget mappings (these should auto-cleanup via destroy signals, but ensure)
        if (view_state != null) view_state.url_to_picture.clear();
        if (view_state != null) view_state.url_to_card.clear();
        if (view_state != null) view_state.normalized_to_url.clear();
        
        // Clear download bookkeeping on image_manager - these are keyed by
        // Gtk.Picture or hold onto them (pending_downloads, deferred_downloads,
        // pending_local_placeholder, hero_requests); leaving stale entries here
        // after a view/category switch would hold widgets alive forever and
        // let requested_image_sizes grow without bound for the life of the
        // window (this used to happen: cleanup_old_content() cleared its own
        // now-removed copies of these maps instead of image_manager's real ones).
        // Context-free requests (sidebar podcast covers, the mini player's
        // cover) are kept - see ImageManager.clear_view_requests().
        if (image_manager != null) image_manager.clear_view_requests();
        
        // Clear the centralized ImageCache (pixbufs) and preview cache.
        // Suppress clearing here to avoid excessive eviction when switching
        // categories; rely on the LRU policy instead. Window-close still
        // frees widget-held textures elsewhere.
    }

    // Debug-only: PAPERBOY_LEAK_TEST=views cycles views through the same path as a
    // sidebar click, PAPERBOY_LEAK_ROUNDS times, then quits. PAPERBOY_LEAK_VIEWS is a
    // comma-separated list of view ids and PAPERBOY_LEAK_DWELL_MS the time on each.
    private void run_view_cycle_test() {
        string? views_env = GLib.Environment.get_variable("PAPERBOY_LEAK_VIEWS");
        string[] ids = views_env != null ? views_env.split(",") : new string[] { "frontpage", "myfeed", "sports" };
        string[] titles = ids;
        string? rounds_env = GLib.Environment.get_variable("PAPERBOY_LEAK_ROUNDS");
        int total = (rounds_env != null ? int.parse(rounds_env) : 6) * ids.length;
        string? dwell_env = GLib.Environment.get_variable("PAPERBOY_LEAK_DWELL_MS");
        uint dwell = dwell_env != null ? (uint) int.parse(dwell_env) : 8000;
        int step = 0;
        Timeout.add(dwell, () => {
            if (step >= total) {
                AppDebugger.log_if_enabled("/tmp/paperboy_mem_trace.log", "view_cycle_test: done");
                this.close();
                return false;
            }
            int k = step % ids.length;
            log_view_chrome("end-of-dwell");
            if (sidebar_manager != null) sidebar_manager.handle_item_activation(ids[k], titles[k]);
            Timeout.add(150, () => { log_view_chrome("+150ms"); return false; });
            step++;
            return true;
        });
    }

    // Debug-only: which view-level chrome is on screen, for run_view_cycle_test().
    private void log_view_chrome(string when) {
        if (loading_state == null || content_view == null) return;
        bool load_more = false, end_of_feed = false;
        for (var c = content_box.get_first_child(); c != null; c = c.get_next_sibling()) {
            if (c.has_css_class("load-more-button")) load_more = true;
            var label = c as Gtk.Label;
            if (label != null && label.get_label() == _("<b>No more articles</b>")) end_of_feed = true;
        }
        AppDebugger.log_if_enabled("/tmp/paperboy_mem_trace.log",
            "chrome %s on=%s message=%s myfeed_prompt=%s local_prompt=%s spinner=%s load_more=%s end_of_feed=%s".printf(
                when, prefs.category,
                (loading_state.error_message_box != null && loading_state.error_message_box.get_visible()).to_string(),
                (loading_state.personalized_message_box != null && loading_state.personalized_message_box.get_visible()).to_string(),
                (loading_state.local_news_message_box != null && loading_state.local_news_message_box.get_visible()).to_string(),
                (loading_state.loading_container != null && loading_state.loading_container.get_visible()).to_string(),
                load_more.to_string(), end_of_feed.to_string()));
    }

    // Debug-only headless leak repro - see PAPERBOY_LEAK_TEST above.
    private void run_leak_test() {
        // Force Front Page specifically - a fresh/isolated profile may
        // default to a different category, which may not reproduce this bug.
        prefs.category = "frontpage";
        fetch_news();

        int cycles_left = 25;
        Timeout.add(5000, () => {
            AppDebugger.log_if_enabled("/tmp/paperboy_mem_trace.log", "leak_test: initial load settled, category=%s".printf(prefs.category));
            do_leak_cycle(cycles_left);
            return false;
        });
    }

    private void do_leak_cycle(int cycles_left) {
        if (cycles_left <= 0) {
            AppDebugger.log_if_enabled("/tmp/paperboy_mem_trace.log", "leak_test: done, quitting");
            Timeout.add(500, () => { quit_app(); return false; });
            return;
        }
        AppDebugger.log_if_enabled("/tmp/paperboy_mem_trace.log", "leak_test: cycle start, %d left".printf(cycles_left));
        if (search_manager != null) search_manager.update_query("trump");
        Timeout.add(1200, () => {
            if (search_manager != null) search_manager.update_query("");
            Timeout.add(3500, () => {
                do_leak_cycle(cycles_left - 1);
                return false;
            });
            return false;
        });
    }

    // Sports scores, the Stocks ticker, and My Feed's extra preview rows
    // are all containers additively layered on top of whatever their own
    // category already shows (see SportsScoresController/
    // StocksTickerController/MyFeedExtrasController) - hiding whichever
    // one doesn't match the *current* prefs.category has to be callable
    // from every navigation path, not just fetch_news(), since Podcasts
    // and Magazines both bypass fetch_news() entirely (they render via
    // PodcastManager/MagazineLibraryManager directly - see both the
    // category_selected handler above and fetch_news() below). Without
    // this being called from both places, navigating to Podcasts/Magazines
    // left whichever of these was previously showing stuck visible
    // underneath the new page's own content.
    private void hide_additive_feature_containers() {
        if (prefs.category != "sports") {
            SportsScoresController.stop_polling();
            SportsScoresController.hide(this);
        }
        if (!(prefs.category == "business" && prefs.market_cards_enabled)) {
            StocksTickerController.stop_polling();
            StocksTickerController.hide(this);
        }
        if (prefs.category != "myfeed") {
            MyFeedExtrasController.hide(this);
        }
    }

    // Thin wrapper delegating to FetchNewsController. Keeps public API stable
    // while the heavy implementation lives in `fetch_news_impl` for easier
    // staged extraction.
    public void fetch_news() {
        hide_additive_feature_containers();

        // Podcasts isn't a FetchNewsController category - it renders
        // directly into ContentView's containers via PodcastManager (see
        // the sidebar's category_selected handler). Guarded centrally here
        // (rather than at each of fetch_news()'s several call sites -
        // refresh button, retry button, startup, etc.) so nothing can call
        // into FetchNewsController while on Podcasts and get stuck on the
        // loading spinner, since that pipeline has no notion of this
        // category and never resolves it.
        if (prefs.category == "podcasts") {
            if (podcast_manager != null) podcast_manager.show();
            return;
        }
        if (prefs.category == Managers.PodcastLibraryManager.CATEGORY_ID) {
            if (podcast_library_manager != null) podcast_library_manager.show();
            return;
        }
        if (prefs.category == "magazines") {
            if (magazine_manager != null) magazine_manager.show();
            return;
        }
        if (prefs.category == Managers.DailyBriefPage.CATEGORY_ID) {
            if (daily_brief_page != null) daily_brief_page.show();
            return;
        }

        FetchNewsController.fetch_news(this);

        // Additive only: live scores render underneath whatever the Sports
        // category already shows above (RSS hero + article grid, untouched
        // by this call). See SportsScoresController for details.
        if (prefs.category == "sports") {
            SportsScoresController.load(this);
        }

        // Additive only: the Stocks ticker renders underneath whatever the
        // Business category already shows above. See StocksTickerController.
        if (prefs.category == "business" && prefs.market_cards_enabled) {
            StocksTickerController.load(this);
        }

        // Additive only: opt-in preview rows render above whatever My Feed
        // already shows below. See MyFeedExtrasController.
        if (prefs.category == "myfeed" && prefs.personalized_feed_enabled) {
            MyFeedExtrasController.load(this);
        }
    }

    // Fetch article metadata for all *regular* categories and RSS sources in background
    // to populate unread counts. Special categories like myfeed, local_news, and saved
    // are handled separately and must not be treated as normal fetchable categories here.
    private void fetch_all_category_metadata_for_counts() {
        UnreadFetchService.fetch_all_category_metadata_for_counts(this);
    }

    // Refresh from outside the window (the tray): gets new Front Page articles and
    // checks followed feeds and categories, without reloading whatever other page is open.
    public void refresh_quietly() {
        bool searching = search_manager != null && search_manager.get_query().length > 0;
        if (!in_background && prefs.category == "frontpage" && !searching) fetch_news();
        else UnreadFetchService.refresh_front_page(this);
        if (feed_updater != null) feed_updater.check_all_soon();
        if (category_updater != null) category_updater.check_all_soon();
    }

    // ---- Closing and background mode ----

    // Really quits, where closing the window may only hide it.
    public void quit_app() {
        clean_up_for_quit();
        destroy();
    }

    private void clean_up_for_quit() {
        // Already saved when the window was hidden, and it has no geometry now.
        if (!in_background) save_state();
        stop_page_pollers();
        SportsScoresController.reset();
        StocksTickerController.reset();
        if (podcast_playback != null) podcast_playback.flush_progress();
        if (notification_manager != null) notification_manager.withdraw_all();
        if (tray_manager != null) tray_manager.hide();
    }

    private void enter_background() {
        save_state();
        entering_background();
        in_background = true;
        background_since = GLib.get_real_time() / 1000000;
        stop_page_pollers();
        if (podcast_playback != null) podcast_playback.flush_progress();
        set_visible(false);
        GLib.Idle.add(() => {
            MemoryUtils.trim_heap();
            return GLib.Source.REMOVE;
        });
    }

    private void leave_background() {
        in_background = false;
        if (sports_live_indicator != null) {
            // A check in flight when the window hid may have left a long timer behind.
            sports_live_indicator.stop();
            if (prefs.sports_live_indicator_enabled && prefs.sports_scores_enabled) sports_live_indicator.start();
        }
        if (market_status != null) market_status.start();

        bool stale = GLib.get_real_time() / 1000000 - background_since >= STALE_AFTER_SECONDS;
        bool searching = search_manager != null && search_manager.get_query().length > 0;
        if (stale && !searching && prefs.update_interval != "manual") {
            fetch_news();
        } else if (prefs.category == "sports") {
            SportsScoresController.load(this);
        } else if (prefs.category == "business" && prefs.market_cards_enabled) {
            StocksTickerController.load(this);
        }
    }

    // Scores, quotes and the sidebar's live pills: only worth fetching when visible.
    private void stop_page_pollers() {
        SportsScoresController.stop_polling();
        StocksTickerController.stop_polling();
        if (sports_live_indicator != null) sports_live_indicator.stop();
        if (market_status != null) market_status.stop();
    }

    private void save_state() {
        if (magazine_reader_sheet != null && magazine_reader_sheet.is_open()) magazine_reader_sheet.save_position();

        // Clean up old cached articles (frontpage and RSS feeds)
        Paperboy.RssArticleCache.get_instance().cleanup();

        // Persist maximized state and size (only when not maximized)
        if (settings != null) {
            bool is_max = this.is_maximized();
            settings.set_boolean("window-maximized", is_max);

            if (!is_max) {
                int cw = 1400;
                int ch = 925;
                this.get_default_size(out cw, out ch);
                if (cw > 0 && ch > 0) {
                    settings.set_int("window-width", cw);
                    settings.set_int("window-height", ch);
                }
            }
        }

        // Only the in-memory images; per-article metadata (e.g. viewed flags) stays on disk.
        if (image_cache != null) image_cache.clear();
    }
}

