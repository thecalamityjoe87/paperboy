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

using Gee;
using GLib;

// Data structures for sidebar representation
public enum SidebarItemType {
    CATEGORY,
    RSS_SOURCE,
    SPECIAL  // Front Page, My Feed, etc.
}

public struct SidebarItemData {
    public string id;              // category ID or "rssfeed:url"
    public string title;           // Display name
    public string? icon_key;       // For category icons (passed to CategoryIcons)
    public int unread_count;       // Badge count
    public bool is_selected;       // Currently active
    public SidebarItemType item_type;
    public string? image_url;      // Podcast show rows: cover art instead of an icon_key glyph
    public bool has_new;           // Feed and category rows: unread articles arrived since it was last opened.
                                   // Podcast show rows: it has new episodes
}

public struct RssSourceItemData {
    public string name;
    public string url;
    public string? display_name;
    public string? icon_path;      // Path to saved icon file
    public string? icon_url;       // Fallback icon URL
    public int unread_count;
    public bool is_selected;
}

public struct SidebarSectionData {
    public string section_id;      // "special", "followed_sources", "popular_categories"
    public string title;
    public bool is_expandable;
    public bool is_expanded;
    public Gee.ArrayList<SidebarItemData?> items;
}

public delegate void SidebarActivateHandler(string cat, string title);
public delegate void RssFeedAddedCallback(bool success, string discovered_name);
public delegate void PodcastRecheckDone();

/**
 * Logic-only sidebar manager - handles data and business logic without GTK widgets.
 * All UI building is delegated to SidebarView.
 */
public class SidebarManager : GLib.Object {
    private weak NewsWindow window;
    private SidebarActivateHandler? activate_cb;

    // Expandable sections state tracking (logic only)
    private bool followed_sources_expanded = true;
    private bool local_news_expanded = true;
    private bool popular_categories_expanded = true;
    private bool podcasts_expanded = true;
    // The "Shows" sub-list nested inside the Podcasts section.
    private bool podcast_shows_expanded = true;

    // Track currently selected item ID (data only)
    private string? currently_selected_id = null;

    // Track unread counts (data only - no widgets)
    private Gee.HashMap<string, int> category_unread_counts;
    private Gee.HashMap<string, int> source_unread_counts;
    // Ids of the unplayed (see PodcastPlaybackStateStore.is_episode_unplayed())
    // episodes of each subscribed show, keyed by feed_id - filled in lazily by
    // refresh_podcast_new_count() below since it needs a network fetch,
    // unlike article unread counts which are already known locally.
    // Explicit hash/equal funcs: Gee.HashMap<int64?, V> without them
    // defaults to pointer identity on the boxed key, not value equality,
    // so has_key()/get() would never match a freshly-boxed int64 with the
    // same value as an existing key.
    private Gee.HashMap<int64?, Gee.HashSet<int64?>> podcast_unplayed_episodes =
        new Gee.HashMap<int64?, Gee.HashSet<int64?>>((v) => { return (uint) v; }, (a, b) => { return a == b; });
    // The ones that also count as new, and when each stops (see get_new_episodes()).
    // The dot and every "New" label come from this.
    private Gee.HashMap<int64?, Gee.HashMap<int64?, int64?>> podcast_new_episodes =
        new Gee.HashMap<int64?, Gee.HashMap<int64?, int64?>>((v) => { return (uint) v; }, (a, b) => { return a == b; });
    private const uint NEW_EXPIRY_CHECK_SECONDS = 60;
    // Periodic new-episode re-check, one show at a time; non-null while a sweep is running.
    private const uint PODCAST_RECHECK_SECONDS = 2 * 60 * 60;
    private Gee.ArrayList<Paperboy.PodcastSubscription>? podcast_recheck_queue = null;
    private const uint PODCAST_RECHECK_GAP_SECONDS = 2;
    // When some shows couldn't be checked, how long until they're tried again.
    private const uint PODCAST_RETRY_SECONDS = 5 * 60;
    private bool podcast_recheck_failed = false;
    private bool new_dots_update_queued = false;
    
    // Track which categories have been visited by the user
    // Popular categories show "--" until visited, then show actual count
    private Gee.HashSet<string> visited_categories;
    // Track which sources have been visited by the user
    // Sources show "--" until visited, then show actual count
    private Gee.HashSet<string> visited_sources;

    // Signals to notify SidebarView of changes
    public signal void sidebar_rebuild_requested(Gee.ArrayList<SidebarSectionData?> sections);
    public signal void category_selected(string category_id, string title);
    public signal void rss_source_added(RssSourceItemData source);
    public signal void rss_source_removed(string url);
    public signal void rss_source_updated(RssSourceItemData source);
    // Targeted single-row add/remove for the Podcasts section - unlike RSS
    // sources (which still trigger a full rebuild_sidebar() on add/remove),
    // subscribing/unsubscribing shouldn't visibly rebuild the whole sidebar
    // for one row.
    public signal void podcast_subscription_added(SidebarItemData item);
    public signal void podcast_subscription_removed(string item_id);
    public signal void badge_updated(string item_id, int count, bool is_source);
    public signal void badge_updated_force(string item_id, int count, bool is_source);
    public signal void new_dot_updated(string item_id, bool has_new);
    public signal void badge_placeholder_set(string item_id, bool is_source);
    public signal void all_badges_refresh_requested();
    public signal void expanded_state_changed(string section_name, bool expanded);
    public signal void selection_changed(string? item_id);
    // A subscribed show's latest episodes were fetched by the periodic check.
    public signal void podcast_episodes_checked(int64 feed_id, Gee.ArrayList<Paperboy.PodcastEpisode> episodes);

    public SidebarManager(NewsWindow window, SidebarActivateHandler? activate_cb = null) {
        GLib.Object();
        this.window = window;
        this.activate_cb = activate_cb;
        this.category_unread_counts = new Gee.HashMap<string, int>();
        this.source_unread_counts = new Gee.HashMap<string, int>();
        this.visited_categories = new Gee.HashSet<string>();
        this.visited_sources = new Gee.HashSet<string>();

        // Load saved expanded states from preferences
        load_expanded_states();

        // Load visited categories and sources from ArticleStateStore cache
        // This allows popular category and source badges to show immediately on startup
        if (window.article_state_store != null) {
            var cached_visited_cats = window.article_state_store.get_visited_categories();
            visited_categories.add_all(cached_visited_cats);
            var cached_visited_srcs = window.article_state_store.get_visited_sources();
            visited_sources.add_all(cached_visited_srcs);
        }

        // Listen for changes to custom RSS sources
        var store = Paperboy.RssSourceStore.get_instance();
        store.source_added.connect((s) => {
            Idle.add(() => {
                handle_source_added(s);
                return false;
            });
        });
        store.source_removed.connect((s) => {
            Idle.add(() => {
                handle_source_removed(s);
                return false;
            });
        });
        store.source_updated.connect((s) => {
            Idle.add(() => {
                handle_source_updated(s);
                return false;
            });
        });

        // Listen for podcast subscription changes so the Podcasts section's
        // sub-item list stays in sync - no lighter-weight targeted-update
        // path exists yet for these rows (unlike RSS sources' icon-only
        // update), so mirror source_added/source_removed's own
        // full-rebuild behavior here too.
        var podcast_store = Paperboy.PodcastSubscriptionStore.get_instance();
        podcast_store.subscription_added.connect((sub) => {
            Idle.add(() => {
                podcast_subscription_added(create_podcast_subscription_item_data(sub));
                refresh_podcast_new_count(sub);
                return false;
            });
        });
        podcast_store.subscription_removed.connect((feed_id) => {
            Idle.add(() => {
                podcast_subscription_removed("podcastshow:" + feed_id.to_string());
                podcast_unplayed_episodes.unset(feed_id);
                podcast_new_episodes.unset(feed_id);
                Paperboy.PodcastPlaybackStateStore.get_instance().new_episodes_changed(feed_id, new_episode_set());
                update_library_badge();
                return false;
            });
        });

        // Opening a show's episode list (PodcastPane/PodcastDetailDialog) may
        // have turned up newer episodes than the last periodic check.
        var playback_state_store = Paperboy.PodcastPlaybackStateStore.get_instance();
        playback_state_store.show_opened.connect((feed_id, episodes) => {
            update_podcast_episodes(feed_id, episodes);
        });
        playback_state_store.show_played.connect((feed_id) => {
            Idle.add(() => {
                if (podcast_unplayed_episodes.has_key(feed_id)) set_podcast_episodes(feed_id, new_episode_set(), null);
                return false;
            });
        });
        playback_state_store.episode_played_changed.connect((episode_id) => {
            Idle.add(() => {
                remove_played_podcast_episode(episode_id);
                return false;
            });
        });

        // Badges start from the episodes saved last time, then each show is
        // checked in turn, so many shows don't mean a burst of requests.
        foreach (var sub in podcast_store.get_all_subscriptions()) show_saved_new_count(sub);
        start_podcast_recheck();
        GLib.Timeout.add_seconds(PODCAST_RECHECK_SECONDS, () => {
            if (window == null) return false;
            start_podcast_recheck();
            return true;
        });
        GLib.Timeout.add_seconds(NEW_EXPIRY_CHECK_SECONDS, () => {
            if (window == null) return false;
            expire_new_podcast_episodes();
            return true;
        });

        // Listen for article viewed/unviewed changes so badges update immediately
        if (window.article_state_store != null) {
            window.article_state_store.viewed_status_changed.connect((url, viewed) => {
                queue_new_dots_update();
                // Run in Idle to avoid contention with the emitter
                Idle.add(() => {
                        // Update categories containing this URL
                        var cats = window.article_state_store.get_categories_for_url(url);
                        foreach (var c in cats) {
                            update_badge_for_category(c);
                        }

                        // Update sources containing this URL
                        var srcs = window.article_state_store.get_sources_for_url(url);
                        foreach (var s in srcs) {
                            update_badge_for_source(s);
                        }

                        // If the article is saved, update the Saved badge as well
                            if (window.article_state_store.is_saved(url)) {
                                update_badge_for_category("saved");
                            }
                    return false;
                });
            });
        }
    }

    private void load_expanded_states() {
        var prefs = NewsPreferences.get_instance();
        followed_sources_expanded = prefs.sidebar_followed_sources_expanded;
        local_news_expanded = prefs.sidebar_local_news_expanded;
        popular_categories_expanded = prefs.sidebar_popular_categories_expanded;
        podcasts_expanded = prefs.sidebar_podcasts_expanded;
        podcast_shows_expanded = prefs.sidebar_podcast_shows_expanded;
    }

    private void save_followed_sources_state() {
        var prefs = NewsPreferences.get_instance();
        prefs.sidebar_followed_sources_expanded = followed_sources_expanded;
        prefs.save_config();
    }

    private void save_local_news_state() {
        var prefs = NewsPreferences.get_instance();
        prefs.sidebar_local_news_expanded = local_news_expanded;
        prefs.save_config();
    }

    private void save_popular_categories_state() {
        var prefs = NewsPreferences.get_instance();
        prefs.sidebar_popular_categories_expanded = popular_categories_expanded;
        prefs.save_config();
    }

    private void save_podcasts_expanded_state() {
        var prefs = NewsPreferences.get_instance();
        prefs.sidebar_podcasts_expanded = podcasts_expanded;
        prefs.save_config();
    }

    private void save_podcast_shows_expanded_state() {
        var prefs = NewsPreferences.get_instance();
        prefs.sidebar_podcast_shows_expanded = podcast_shows_expanded;
        prefs.save_config();
    }

    // Whether the nested "Shows" sub-list starts expanded - SidebarView
    // builds it inside the Podcasts section, so it isn't a section of its own.
    public bool get_podcast_shows_expanded() {
        return podcast_shows_expanded;
    }

    /**
     * Save a section's expanded state. No-op when unchanged, so the view's
     * own programmatic set_expanded() calls don't write anything.
     */
    public void set_section_expanded(string section_id, bool expanded) {
        if (section_id == "followed_sources") {
            if (followed_sources_expanded == expanded) return;
            followed_sources_expanded = expanded;
            save_followed_sources_state();
        } else if (section_id == "local_news_entry") {
            if (local_news_expanded == expanded) return;
            local_news_expanded = expanded;
            save_local_news_state();
        } else if (section_id == "popular_categories") {
            if (popular_categories_expanded == expanded) return;
            popular_categories_expanded = expanded;
            save_popular_categories_state();
        } else if (section_id == "podcasts_entry") {
            if (podcasts_expanded == expanded) return;
            podcasts_expanded = expanded;
            save_podcasts_expanded_state();
        } else if (section_id == "podcast_shows") {
            if (podcast_shows_expanded == expanded) return;
            podcast_shows_expanded = expanded;
            save_podcast_shows_expanded_state();
        } else {
            return;
        }
        expanded_state_changed(section_id, expanded);
    }

    /**
     * Get all sidebar sections with their items as data structures
     */
    public Gee.ArrayList<SidebarSectionData?> get_sidebar_sections() {
        var sections = new Gee.ArrayList<SidebarSectionData?>();

        // Section 1: Special items (Front Page, My Feed, Saved, ...)
        var special_section = SidebarSectionData();
        special_section.section_id = "special";
        special_section.title = "";
        special_section.is_expandable = false;
        special_section.is_expanded = true;
        special_section.items = new Gee.ArrayList<SidebarItemData?>();

        var brief_item = create_item_data(_("Daily Brief"), Managers.DailyBriefPage.CATEGORY_ID, SidebarItemType.SPECIAL);
        brief_item.has_new = brief_has_new();
        special_section.items.add(brief_item);
        special_section.items.add(create_item_data(_("Front Page"), "frontpage", SidebarItemType.SPECIAL));
        special_section.items.add(create_item_data(_("My Feed"), "myfeed", SidebarItemType.SPECIAL));
        special_section.items.add(create_item_data(_("Magazine Rack"), "magazines", SidebarItemType.SPECIAL));
        special_section.items.add(create_item_data(_("Saved"), "saved", SidebarItemType.SPECIAL));
        special_section.items.add(create_item_data(_("History"), "history", SidebarItemType.SPECIAL));

        sections.add(special_section);

        // Local News: one row per saved city. The active city keeps the
        // "local_news" routing id; the others switch to it when clicked.
        var local_section = SidebarSectionData();
        local_section.section_id = "local_news_entry";
        local_section.title = _("Local News");
        local_section.is_expandable = true;
        local_section.is_expanded = local_news_expanded;
        local_section.items = new Gee.ArrayList<SidebarItemData?>();

        var prefs = NewsPreferences.get_instance();
        var active_area = prefs.get_active_local_area();
        foreach (var area in prefs.get_local_areas()) {
            bool is_active = active_area != null && area.key == active_area.key;
            var item = create_item_data(area.name,
                is_active ? "local_news" : area.id, SidebarItemType.SPECIAL);
            item.icon_key = "local_news";
            local_section.items.add(item);
        }

        sections.add(local_section);

        // Section 2: Categories
        var categories_section = SidebarSectionData();
        categories_section.section_id = "popular_categories";
        categories_section.title = _("Categories");
        categories_section.is_expandable = true;
        categories_section.is_expanded = popular_categories_expanded;
        categories_section.items = new Gee.ArrayList<SidebarItemData?>();

        // Add categories based on selected sources
        add_categories_for_sources(categories_section.items);

        sections.add(categories_section);

        // Section 3: Followed Sources (RSS feeds)
        var followed_section = SidebarSectionData();
        followed_section.section_id = "followed_sources";
        followed_section.title = _("Feeds");
        followed_section.is_expandable = true;
        followed_section.is_expanded = followed_sources_expanded;
        followed_section.items = new Gee.ArrayList<SidebarItemData?>();

        var store = Paperboy.RssSourceStore.get_instance();
        var sources = store.get_all_sources();
        foreach (var source in sources) {
            if (!window.prefs.preferred_source_enabled("custom:" + source.url)) continue;
            followed_section.items.add(create_rss_item_data(source));
        }

        sections.add(followed_section);

        // Section 4: Podcasts - "My Library" (subscribed shows' page, badged
        // with the total of unplayed episodes), "Discover Podcasts" (the discovery
        // page), then one row per subscribed show - SidebarView nests
        // those "podcastshow:" rows in their own collapsible "Shows" list.
        var podcasts_section = SidebarSectionData();
        podcasts_section.section_id = "podcasts_entry";
        podcasts_section.title = _("Podcasts");
        podcasts_section.is_expandable = true;
        podcasts_section.is_expanded = podcasts_expanded;
        podcasts_section.items = new Gee.ArrayList<SidebarItemData?>();
        var library_item = create_item_data(_("My Library"), Managers.PodcastLibraryManager.CATEGORY_ID, SidebarItemType.SPECIAL);
        library_item.unread_count = total_podcast_unplayed_count();
        podcasts_section.items.add(library_item);
        // id stays "podcasts" (the routing key) - only title/icon change.
        var discover_item = create_item_data(_("Discover Podcasts"), "podcasts", SidebarItemType.SPECIAL);
        discover_item.icon_key = "podcasts_discover";
        podcasts_section.items.add(discover_item);

        var podcast_store = Paperboy.PodcastSubscriptionStore.get_instance();
        foreach (var sub in podcast_store.get_all_subscriptions()) {
            podcasts_section.items.add(create_podcast_subscription_item_data(sub));
        }

        sections.add(podcasts_section);

        return sections;
    }

    /**
     * Build the sidebar rows according to currently selected source
     */
    public void rebuild_sidebar() {
        // Update currently selected ID from preferences
        currently_selected_id = window.prefs.category;

        // Get all sections with data
        var sections = get_sidebar_sections();

        // Emit signal for SidebarView to rebuild UI
        sidebar_rebuild_requested(sections);

        // Refresh badge counts after rebuild
        refresh_all_badge_counts();
    }

    // The categories the user follows, in their order. Every one has
    // articles regardless of which built-in sources are enabled, since the
    // Paperboy API fills them too.
    private void add_categories_for_sources(Gee.ArrayList<SidebarItemData?> items) {
        foreach (var cat in window.prefs.categories) {
            items.add(create_item_data(window.category_display_name_for(cat), cat, SidebarItemType.CATEGORY));
        }
    }

    private SidebarItemData create_item_data(string title, string id, SidebarItemType type) {
        var item = SidebarItemData();
        item.id = id;
        item.title = title;
        item.icon_key = id;  // Use ID as icon key for CategoryIcons
        item.item_type = type;
        item.is_selected = (currently_selected_id == id);
        item.unread_count = get_unread_count_for_item(id, type);
        item.has_new = type == SidebarItemType.CATEGORY && category_has_new(id);
        return item;
    }

    private SidebarItemData create_rss_item_data(Paperboy.RssSource source) {
        var item = SidebarItemData();
        item.id = "rssfeed:" + source.url;
        item.title = source.get_display_name();
        item.icon_key = "rss:" + source.url;  // Special prefix for RSS sources
        item.item_type = SidebarItemType.RSS_SOURCE;
        item.is_selected = (currently_selected_id == item.id);
        item.unread_count = get_unread_count_for_source(source.name);
        item.has_new = feed_has_new(source);
        return item;
    }

    // Reading the new articles elsewhere, e.g. in My Feed, counts too.
    private bool scope_has_new(string scope) {
        var article_store = window.article_state_store;
        foreach (var url in Paperboy.NotificationStore.get_instance().get_unopened(scope)) {
            if (article_store == null || !article_store.is_viewed(url)) return true;
        }
        return false;
    }

    private bool feed_has_new(Paperboy.RssSource source) {
        return scope_has_new(Managers.NotificationManager.feed_scope(source));
    }

    public bool category_has_new(string category) {
        return scope_has_new(Managers.NotificationManager.category_scope(category));
    }

    private bool brief_has_new() {
        return window.daily_brief != null && window.daily_brief.has_unseen();
    }

    public void update_brief_new_dot() {
        new_dot_updated(Managers.DailyBriefPage.CATEGORY_ID, brief_has_new());
    }

    public void update_feed_new_dot(Paperboy.RssSource source) {
        new_dot_updated("rssfeed:" + source.url, feed_has_new(source));
    }

    public void update_category_new_dot(string category) {
        new_dot_updated(category, category_has_new(category));
    }

    private void clear_feed_new_dot(Paperboy.RssSource source) {
        Paperboy.NotificationStore.get_instance().clear_unopened(Managers.NotificationManager.feed_scope(source));
        new_dot_updated("rssfeed:" + source.url, false);
    }

    // Marking a whole feed as read changes many articles at once, so this runs once for all of them.
    private void queue_new_dots_update() {
        if (new_dots_update_queued) return;
        new_dots_update_queued = true;
        Idle.add(() => {
            new_dots_update_queued = false;
            if (window == null) return false;
            foreach (var source in Paperboy.RssSourceStore.get_instance().get_all_sources()) update_feed_new_dot(source);
            foreach (var category in window.prefs.categories) update_category_new_dot(category);
            return false;
        });
    }

    // A subscribed show's sidebar row. icon_key is the fixed "podcasts"
    // glyph (not per-show artwork - keeps this simple/consistent with the
    // rest of the sidebar rather than replicating RSS rows' per-favicon
    // loading), item_type SPECIAL since it's not a real news category and
    // doesn't participate in category-badge logic (see get_unread_count_
    // for_item, which only handles CATEGORY/RSS_SOURCE).
    private SidebarItemData create_podcast_subscription_item_data(Paperboy.PodcastSubscription sub) {
        var item = SidebarItemData();
        // Keyed by feed_id, not feed_url: PodcastSubscriptionStore.
        // subscription_removed only hands back a feed_id, so this id
        // scheme lets that signal map straight to a sidebar item id with
        // no lookup needed (see the constructor's wiring above).
        item.id = "podcastshow:" + sub.feed_id.to_string();
        item.title = sub.title;
        item.icon_key = "podcasts";
        item.image_url = sub.image_url;
        item.item_type = SidebarItemType.SPECIAL;
        item.is_selected = (currently_selected_id == item.id);
        item.unread_count = podcast_unplayed_episodes.has_key(sub.feed_id) ? podcast_unplayed_episodes.get(sub.feed_id).size : 0;
        item.has_new = podcast_has_new(sub.feed_id);
        return item;
    }

    // Fetches this show's episodes to find the unplayed and new ones, then
    // updates the sidebar's number and dot once they're known. A synthetic
    // (negative) feed_id means the show was added by direct feed URL
    // rather than discovered via PodcastIndex, so it has no real
    // PodcastIndex id to query episodes_for_feed() with - re-parse its own
    // feed directly instead (PodcastFeedResolver.fetch_episodes), same as
    // PodcastPane/PodcastDetailDialog already do for these shows. Needs a
    // Soup.Session, so this path is skipped (badge stays 0) if `window` or
    // its session isn't available yet.
    private void refresh_podcast_new_count(Paperboy.PodcastSubscription sub, owned PodcastRecheckDone? done = null) {
        int64 feed_id = sub.feed_id;

        if (feed_id > 0) {
            var service = Paperboy.PodcastIndexService.get_instance();
            service.episodes_for_feed(feed_id, Paperboy.PodcastIndexService.ALL_EPISODES, (episodes, fresh) => {
                apply_new_count(feed_id, episodes, fresh);
                if (done != null) done();
            });
        } else if (window != null && window.session != null) {
            var resolver = Paperboy.PodcastFeedResolver.get_instance();
            resolver.fetch_episodes(sub.feed_url, sub.title, sub.image_url, window.session, (episodes, fresh) => {
                apply_new_count(feed_id, episodes, fresh);
                if (done != null) done();
            });
        } else if (done != null) {
            done();
        }
    }

    private void show_saved_new_count(Paperboy.PodcastSubscription sub) {
        int64 feed_id = sub.feed_id;
        if (feed_id > 0) {
            Paperboy.PodcastIndexService.get_instance().saved_episodes_for_feed(feed_id, (episodes) => {
                show_saved_episodes(feed_id, episodes);
            });
        } else {
            Paperboy.PodcastFeedResolver.get_instance().saved_episodes(sub.feed_url, sub.title, sub.image_url, (episodes) => {
                show_saved_episodes(feed_id, episodes);
            });
        }
    }

    // Unless the show has been checked by now.
    private void show_saved_episodes(int64 feed_id, Gee.ArrayList<Paperboy.PodcastEpisode> episodes) {
        if (window != null && !podcast_unplayed_episodes.has_key(feed_id)) update_podcast_episodes(feed_id, episodes);
    }

    private void start_podcast_recheck() {
        if (podcast_recheck_queue != null) return;
        podcast_recheck_failed = false;
        podcast_recheck_queue = new Gee.ArrayList<Paperboy.PodcastSubscription>();
        podcast_recheck_queue.add_all(Paperboy.PodcastSubscriptionStore.get_instance().get_all_subscriptions());
        recheck_next_podcast();
    }

    private void recheck_next_podcast() {
        if (window == null || podcast_recheck_queue == null || podcast_recheck_queue.size == 0) {
            podcast_recheck_queue = null;
            // Shows that were checked don't ask the backend again this soon.
            if (window != null && podcast_recheck_failed) {
                GLib.Timeout.add_seconds(PODCAST_RETRY_SECONDS, () => {
                    if (window != null) start_podcast_recheck();
                    return false;
                });
            }
            return;
        }
        var sub = podcast_recheck_queue.remove_at(0);
        bool asks_backend = sub.feed_id > 0 && !Paperboy.PodcastIndexService.get_instance().has_recent_episodes(sub.feed_id);
        refresh_podcast_new_count(sub, () => {
            if (!asks_backend) {
                recheck_next_podcast();
                return;
            }
            GLib.Timeout.add_seconds(PODCAST_RECHECK_GAP_SECONDS, () => {
                recheck_next_podcast();
                return false;
            });
        });
    }

    private void apply_new_count(int64 feed_id, Gee.ArrayList<Paperboy.PodcastEpisode> episodes, bool fresh) {
        if (!fresh && feed_id > 0) podcast_recheck_failed = true;
        if (window != null && window.podcast_playback != null) window.podcast_playback.refresh_episode_queue(episodes);
        if (fresh) podcast_episodes_checked(feed_id, episodes);
        update_podcast_episodes(feed_id, episodes);
    }

    public void update_podcast_episodes(int64 feed_id, Gee.ArrayList<Paperboy.PodcastEpisode> episodes) {
        // Nothing at all means the download failed, so what's known still stands.
        if (episodes.size == 0 || find_subscription_by_feed_id(feed_id) == null) return;
        var state_store = Paperboy.PodcastPlaybackStateStore.get_instance();
        state_store.note_episodes(feed_id, episodes);
        var unplayed_ids = new_episode_set();
        foreach (var episode in episodes) {
            if (state_store.is_episode_unplayed(feed_id, episode)) unplayed_ids.add(episode.episode_id);
        }
        set_podcast_episodes(feed_id, unplayed_ids, state_store.get_new_episodes(feed_id, episodes));
    }

    private static Gee.HashSet<int64?> new_episode_set() {
        return new Gee.HashSet<int64?>((v) => { return (uint) v; }, (a, b) => { return a == b; });
    }

    private void set_podcast_episodes(int64 feed_id, Gee.HashSet<int64?> unplayed_ids, Gee.HashMap<int64?, int64?>? new_episodes) {
        string item_id = "podcastshow:" + feed_id.to_string();
        bool same_count = podcast_unplayed_episodes.has_key(feed_id) && podcast_unplayed_episodes.get(feed_id).size == unplayed_ids.size;
        podcast_unplayed_episodes.set(feed_id, unplayed_ids);
        if (new_episodes != null) podcast_new_episodes.set(feed_id, new_episodes);
        else podcast_new_episodes.unset(feed_id);
        announce_new_podcast_episodes(feed_id);
        if (same_count) return;
        badge_updated(item_id, unplayed_ids.size, false);
        update_library_badge();
    }

    // An episode can be played without opening its show, e.g. from My Library.
    private void remove_played_podcast_episode(int64 episode_id) {
        foreach (var entry in podcast_unplayed_episodes.entries) {
            if (!entry.value.remove(episode_id)) continue;
            int64 feed_id = (int64) entry.key;
            string item_id = "podcastshow:" + feed_id.to_string();
            badge_updated(item_id, entry.value.size, false);
            update_library_badge();
            if (podcast_new_episodes.has_key(feed_id) && podcast_new_episodes.get(feed_id).unset(episode_id)) {
                announce_new_podcast_episodes(feed_id);
            }
            return;
        }
    }

    public bool podcast_has_new(int64 feed_id) {
        return podcast_new_episodes.has_key(feed_id) && podcast_new_episodes.get(feed_id).size > 0;
    }

    public bool podcast_episode_is_new(int64 feed_id, int64 episode_id) {
        return podcast_new_episodes.has_key(feed_id) && podcast_new_episodes.get(feed_id).has_key(episode_id);
    }

    // Updates a show's dot and its "New" labels together.
    private void announce_new_podcast_episodes(int64 feed_id) {
        new_dot_updated("podcastshow:" + feed_id.to_string(), podcast_has_new(feed_id));
        var new_ids = new_episode_set();
        if (podcast_new_episodes.has_key(feed_id)) new_ids.add_all(podcast_new_episodes.get(feed_id).keys);
        Paperboy.PodcastPlaybackStateStore.get_instance().new_episodes_changed(feed_id, new_ids);
    }

    // Episodes also stop being new just by getting old.
    private void expire_new_podcast_episodes() {
        int64 now = GLib.get_real_time() / 1000000;
        var changed = new Gee.ArrayList<int64?>();
        foreach (var show in podcast_new_episodes.entries) {
            var expired = new Gee.ArrayList<int64?>();
            foreach (var episode in show.value.entries) {
                if (now >= (int64) episode.value) expired.add(episode.key);
            }
            foreach (var id in expired) show.value.unset(id);
            if (expired.size > 0) changed.add(show.key);
        }
        foreach (var feed_id in changed) announce_new_podcast_episodes(feed_id);
    }

    private int total_podcast_unplayed_count() {
        int total = 0;
        foreach (var episode_ids in podcast_unplayed_episodes.values) total += episode_ids.size;
        return total;
    }

    private void update_library_badge() {
        badge_updated(Managers.PodcastLibraryManager.CATEGORY_ID, total_podcast_unplayed_count(), false);
    }

    private Paperboy.PodcastSubscription? find_subscription_by_feed_id(int64 feed_id) {
        var store = Paperboy.PodcastSubscriptionStore.get_instance();
        foreach (var sub in store.get_all_subscriptions()) {
            if (sub.feed_id == feed_id) return sub;
        }
        return null;
    }

    private int get_unread_count_for_item(string id, SidebarItemType type) {
        if (window.article_state_store == null) {
            return 0;
        }

        if (type == SidebarItemType.RSS_SOURCE) {
            // Extract name from "rssfeed:url" format
            if (id.has_prefix("rssfeed:")) {
                string url = id.substring(8);
                var store = Paperboy.RssSourceStore.get_instance();
                var source = store.get_source_by_url(url);
                if (source != null) {
                    return window.article_state_store.get_unread_count_for_source(source.name);
                }
            }
            return 0;
        }

        // Saved: badge shows total number of saved articles (bookmarks)
        // This is more useful than "unread saved" since saved articles are
        // meant to be a user's reading list, not an unread queue.
        if (id == "saved") {
            // Show number of unread saved items rather than total saved count
            // so the badge reflects items still to read.
            return window.article_state_store.get_unread_saved_count();
        }

        // Frontpage: populated by startup metadata fetch and its own
        // fetcher, so use category-based unread count
        if (id == "frontpage") {
            return window.article_state_store.get_unread_count_for_category(id);
        }

        // My Feed: Articles fetched for My Feed are registered under the
        // "myfeed" category_id, so we can use category-based unread count.
        // This includes articles from personalized categories and custom
        // RSS sources that the user has configured for My Feed.
        // IMPORTANT: Only show badge if personalized_feed_enabled is true
        // Also filter by currently enabled sources only
        if (id == "myfeed") {
            if (!window.prefs.personalized_feed_enabled) {
                return 0;
            }
            var displayed = window.article_manager != null ? window.article_manager.get_myfeed_displayed_urls() : null;
            // Placeholder until My Feed has been built at least once.
            if (displayed == null || displayed.size == 0) {
                return -1;
            }
            return window.article_state_store.get_unread_count_for_myfeed(displayed);
        }

        // Local News cities: the active row is "local_news", the rest use their own id.
        if (id == "local_news") {
            var local_area = window.prefs.get_active_local_area();
            return local_area != null ? get_unread_count_for_local_area(local_area.id) : 0;
        }
        if (id.has_prefix(LocalArea.ID_PREFIX)) {
            return get_unread_count_for_local_area(id);
        }

        // Popular categories (CATEGORY type only): return -1 (placeholder) until user visits them
        if (type == SidebarItemType.CATEGORY) {
            if (is_popular_category(id) && !is_category_visited(id)) {
                return -1;
            }
        }

        // All other categories
        return window.article_state_store.get_unread_count_for_category(id);
    }

    // Same rules as a feed: "--" until first opened, then that city's own count.
    private int get_unread_count_for_local_area(string area_id) {
        if (!is_category_visited(area_id)) return -1;
        return window.article_state_store.get_unread_count_for_category(area_id);
    }

    private int get_unread_count_for_source(string source_name) {
            if (window.article_state_store == null) {
                return 0;
            }
            // Show placeholder "--" until user visits this source for the first time
            if (!is_source_visited(source_name)) {
                return -1;
            }
            return window.article_state_store.get_unread_count_for_source(source_name);
    }

    /**
     * Handle category/item activation
     */
    public void handle_item_activation(string id, string title) {
        // A subscribed show's row just opens its detail pane - PodcastPane
        // is a floating overlay (Gtk.Revealer on root_overlay, independent
        // of whichever page is showing underneath), not something tied to
        // being on the Podcasts page. So this deliberately does NOT
        // navigate there or touch prefs.category/selection state - if
        // you're reading a news article and click a subscription, you stay
        // exactly where you are and the pane just slides up over it.
        if (id.has_prefix("podcastshow:")) {
            int64 feed_id = int64.parse(id.substring("podcastshow:".length));
            var subscription = find_subscription_by_feed_id(feed_id);
            if (subscription != null && window.podcast_pane != null) {
                window.podcast_pane.open_for_show(subscription.to_show());
            }
            return;
        }

        if (window.navigation != null) window.navigation.leaving_page();

        // Switching cities: make it active, then open Local News for it.
        if (id.has_prefix(LocalArea.ID_PREFIX)) {
            window.prefs.active_local_area_key = id.substring(LocalArea.ID_PREFIX.length);
            id = "local_news";
            Idle.add(() => {
                rebuild_sidebar();
                return false;
            });
        }

        if (id == "local_news") {
            var opened_area = window.prefs.get_active_local_area();
            if (opened_area != null) mark_category_visited(opened_area.id);
        }

        window.prefs.category = id;
        window.update_category_icon();
        window.update_local_news_ui();
        window.prefs.save_config();

        // Mark category as visited so badge can update from placeholder
        mark_category_visited(id);

        if (window.prefs.categories.contains(id)) {
            Paperboy.NotificationStore.get_instance().clear_unopened(Managers.NotificationManager.category_scope(id));
            new_dot_updated(id, false);
        }

        // If this is an RSS source, also mark the source as visited
        if (id.has_prefix("rssfeed:")) {
            string url = id.substring(8);
            var store = Paperboy.RssSourceStore.get_instance();
            var source = store.get_source_by_url(url);
            if (source != null) {
                mark_source_visited(source.name);
                // The page labels these "New" for this visit; the dot goes off as before.
                // Back to the feed you just left keeps that visit's labels.
                bool returning = window.navigation != null && window.navigation.is_restoring && window.view_state != null && window.view_state.is_visiting_feed(id);
                if (window.view_state != null && !returning) {
                    string scope = Managers.NotificationManager.feed_scope(source);
                    window.view_state.begin_feed_visit(id, Paperboy.NotificationStore.get_instance().get_unopened(scope));
                }
                clear_feed_new_dot(source);
            }
        }

        // Update selection state
        currently_selected_id = id;
        selection_changed(id);

        // Notify listeners
        category_selected(id, title);
        if (activate_cb != null) {
            activate_cb(id, title);
        }
        if (window.navigation != null) window.navigation.arrived(id);
    }

    /**
     * Handle RSS source added
     */
    private void handle_source_added(Paperboy.RssSource source) {
        var item_data = create_rss_source_item_data(source);
        rss_source_added(item_data);
    }

    /**
     * Handle RSS source removed
     */
    private void handle_source_removed(Paperboy.RssSource source) {
        rss_source_removed(source.url);

        // If this removed source was selected, fall back to Front Page
        if (currently_selected_id == "rssfeed:" + source.url) {
            handle_item_activation("frontpage", _("Front Page"));
        }
    }

    /**
     * Handle RSS source updated
     */
    private void handle_source_updated(Paperboy.RssSource source) {
        var item_data = create_rss_source_item_data(source);
        rss_source_updated(item_data);
    }

    private RssSourceItemData create_rss_source_item_data(Paperboy.RssSource source) {
        var item = RssSourceItemData();
        item.name = source.name;
        item.url = source.url;
        item.display_name = source.get_display_name();
        item.icon_path = get_icon_path_for_source(source);
        item.icon_url = get_icon_url_for_source(source);
        item.unread_count = get_unread_count_for_source(source.name);
        item.is_selected = (currently_selected_id == "rssfeed:" + source.url);
        return item;
    }

    public string? get_icon_path_for_source(Paperboy.RssSource source) {
        // Use SourceMetadata.get_valid_saved_filename_for_source (validates file exists)
        string? icon_filename = SourceMetadata.get_valid_saved_filename_for_source(source.name, CategoryIconsUtils.SIDEBAR_SOURCE_ICON_SIZE, CategoryIconsUtils.SIDEBAR_SOURCE_ICON_SIZE);
        if (icon_filename != null && icon_filename.length > 0) {
            var data_dir = GLib.Environment.get_user_data_dir();
            var icon_path = GLib.Path.build_filename(data_dir, "paperboy", "source_logos", icon_filename);
            if (GLib.FileUtils.test(icon_path, GLib.FileTest.EXISTS)) {
                return icon_path;
            }
        }
        return null;
    }

    private string? get_icon_url_for_source(Paperboy.RssSource source) {
        return SourceMetadata.pick_logo_url(SourceMetadata.get_logo_url_for_source(source.name), source.url, source.favicon_url);
    }

    /**
     * Update for source change (rebuilds sidebar)
     */
    public void update_for_source_change() {
        rebuild_sidebar();
    }

    /**
     * Check if a category is a "popular category" (not special)
     * Popular categories show "--" until visited by the user
     */
    private bool is_popular_category(string category_id) {
        // Special categories always show their count
        if (category_id == "frontpage" ||
            category_id == "myfeed" || category_id == "local_news" ||
            category_id == "saved" || category_id == "history" ||
            category_id == "podcasts" || category_id == "podcasts_library" ||
            category_id == "magazines" || category_id == Managers.DailyBriefPage.CATEGORY_ID) {
            return false;
        }
        // RSS feeds are not categories
        if (category_id.has_prefix("rssfeed:")) {
            return false;
        }
        // Everything else is a popular category
        return true;
    }

    /**
     * Mark a category as visited by the user
     * This enables badge updates for categories
     */
    public void mark_category_visited(string category_id) {
        visited_categories.add(category_id);
        // Persist to ArticleStateStore so it's cached and available on next startup
        if (window != null && window.article_state_store != null) {
            window.article_state_store.mark_category_visited(category_id);
        }
    }

    /**
     * Check if a category has been visited
     */
    public bool is_category_visited(string category_id) {
        return visited_categories.contains(category_id);
    }

    /**
     * Mark a source as visited by the user
     * This enables badge updates for sources
     */
    public void mark_source_visited(string source_name) {
        visited_sources.add(source_name);
        // Persist to ArticleStateStore so it's cached and available on next startup
        if (window != null && window.article_state_store != null) {
            window.article_state_store.mark_source_visited(source_name);
        }
    }

    /**
     * Check if a source has been visited
     */
    public bool is_source_visited(string source_name) {
        return visited_sources.contains(source_name);
    }

    /**
     * Update unread count badge for a specific category
     */
    public void update_badge_for_category(string category_id) {
        int unread_count = 0;
        // My Feed keeps showing "--" until it's been built at least once.
        bool myfeed_has_data = false;
        if (category_id == "myfeed" && !window.prefs.personalized_feed_enabled) {
            category_unread_counts.set(category_id, 0);
            badge_updated_force(category_id, 0, false);
            return;
        }
        if (window.article_state_store != null) {
            if (category_id == "myfeed") {
                var displayed = window.article_manager != null ? window.article_manager.get_myfeed_displayed_urls() : null;
                myfeed_has_data = displayed != null && displayed.size > 0;
                unread_count = window.article_state_store.get_unread_count_for_myfeed(displayed);
            } else if (category_id == "local_news") {
                unread_count = get_unread_count_for_item(category_id, SidebarItemType.SPECIAL);
                if (unread_count < 0) return;
            } else {
                unread_count = window.article_state_store.get_unread_count_for_category(category_id);
            }
        }
        category_unread_counts.set(category_id, unread_count);

        if (category_id == "myfeed") {
            if (!myfeed_has_data) {
                badge_placeholder_set(category_id, false);
                return;
            }
        } else if (is_popular_category(category_id) && !is_category_visited(category_id)) {
            // Don't update - keep placeholder
            return;
        }

        badge_updated_force(category_id, unread_count, false);
    }

    /**
     * Schedule a badge refresh for a category after a delay, dropped if the view is left first.
     *
     * @param category_id The category to refresh badge for
     * @param delay_ms Delay in milliseconds before refresh (default 1500)
     */
    public void schedule_badge_refresh(string category_id, uint delay_ms = 1500) {
        ViewSession.view_timeout(delay_ms, () => {
            update_badge_for_category(category_id);
            return false;
        });
    }

    /**
     * Schedule a badge refresh for an RSS source after a delay, dropped if the view is left first.
     *
     * @param source_name The source name to refresh badge for
     * @param delay_ms Delay in milliseconds before refresh (default 1500)
     */
    public void schedule_source_badge_refresh(string source_name, uint delay_ms = 1500) {
        ViewSession.view_timeout(delay_ms, () => {
            update_badge_for_source(source_name);
            return false;
        });
    }

    /**
     * Update unread count badge for a specific source
     */
    public void update_badge_for_source(string source_name) {
        int unread_count = 0;
        if (window.article_state_store != null) {
            unread_count = window.article_state_store.get_unread_count_for_source(source_name);
        }
        source_unread_counts.set(source_name, unread_count);
        
        // Convert source name to item ID format ("rssfeed:" + url)
        var store = Paperboy.RssSourceStore.get_instance();
        var sources = store.get_all_sources();
        foreach (var source in sources) {
            if (source.name == source_name) {
                string item_id = "rssfeed:" + source.url;
                badge_updated_force(item_id, unread_count, true);
                return;
            }
        }
    }

    /**
     * Refresh all unread count badges
     * Runs asynchronously to avoid blocking main thread with expensive count calculations
     */
    public void refresh_all_badge_counts() {
        // CRITICAL: Do NOT refresh badges during initial_phase
        // Modifying the sidebar widget tree (via badge.set_visible()) while images
        // are being loaded can cause GTK to invalidate or lose paintable references
        // on Picture widgets in the main content area
        if (window.loading_state != null && window.loading_state.initial_phase) {
            return;
        }

        // Run badge refresh in Idle to avoid blocking if called during startup
        // This prevents hanging when multiple RSS sources need unread counts calculated
        Idle.add(() => {
            all_badges_refresh_requested();
            return false;
        });
    }

    /**
     * Set badge to show loading placeholder for source
     */
    public void set_badge_placeholder_for_source(string source_name) {
        // Convert source name to item ID format ("rssfeed:" + url)
        var store = Paperboy.RssSourceStore.get_instance();
        var sources = store.get_all_sources();
        foreach (var source in sources) {
            if (source.name == source_name) {
                string item_id = "rssfeed:" + source.url;
                badge_placeholder_set(item_id, true);
                return;
            }
        }
    }

    /**
     * Mark all articles from a source as read
     */
    public void mark_all_read_for_source(string source_name) {
        if (window.article_state_store == null) {
            return;
        }
        
        var articles = window.article_state_store.get_articles_for_source(source_name);
        if (articles != null) {
            foreach (string url in articles) {
                window.article_state_store.mark_viewed(url);
            }
        }
        
        update_badge_for_source(source_name);
        foreach (var source in Paperboy.RssSourceStore.get_instance().get_all_sources()) {
            if (source.name == source_name) clear_feed_new_dot(source);
        }
        
        // Refresh the view to update viewed badges on cards
        if (window.view_state != null) {
            window.view_state.refresh_viewed_badges_for_source(source_name);
        }
    }

    /**
     * Mark all articles from a source as unread
     */
    public void mark_all_unread_for_source(string source_name) {
        if (window.article_state_store == null) {
            return;
        }
        
        var articles = window.article_state_store.get_articles_for_source(source_name);
        if (articles != null) {
            foreach (string url in articles) {
                window.article_state_store.mark_unviewed(url);
            }
        }
        
        update_badge_for_source(source_name);
        
        // Refresh the view to update viewed badges on cards
        if (window.view_state != null) {
            window.view_state.refresh_viewed_badges_for_source(source_name);
        }
    }

    /**
     * Remove an RSS source
     */
    public void remove_rss_source(string source_url) {
        var rss_store = Paperboy.RssSourceStore.get_instance();
        
        // Check if we're currently viewing this RSS source
        bool is_currently_viewing = false;
        if (window.prefs.category != null && window.prefs.category.has_prefix("rssfeed:")) {
            if (window.prefs.category.length > 8) {
                string current_url = window.prefs.category.substring(8);
                if (current_url == source_url) {
                    is_currently_viewing = true;
                }
            }
        }
        
        // Remove from database
        rss_store.remove_source(source_url);
        
        // Remove from preferences if enabled
        if (window.prefs.preferred_source_enabled("custom:" + source_url)) {
            window.prefs.set_preferred_source_enabled("custom:" + source_url, false);
            window.prefs.save_config();
        }
        
        // If we were viewing this source, navigate to Front Page
        if (is_currently_viewing) {
            GLib.Idle.add(() => {
                window.prefs.category = "frontpage";
                window.prefs.save_config();
                window.fetch_news();
                return false;
            });
        }
    }

    /**
     * Set badge to show loading placeholder for category
     */
    public void set_badge_placeholder_for_category(string category_id) {
        badge_placeholder_set(category_id, false);
    }

    /**
     * Add a new RSS feed with robust metadata discovery
     */
    public void add_rss_feed(string name, string url, owned RssFeedAddedCallback callback, string? site_url = null, string? logo_url = null) {
        window.source_manager.add_rss_feed_with_discovery(url, name, (success, discovered_name) => {
            // The row only shows once the feed is enabled, after its source_added signal.
            if (success) rebuild_sidebar();
            callback(success, discovered_name);
        }, site_url, logo_url);
    }

    /**
     * Get current selected item ID
     */
    public string? get_selected_item_id() {
        return currently_selected_id;
    }

    /**
     * Get RSS source icon data for a given source
     */
    public RssSourceItemData? get_rss_source_data(string url) {
        var store = Paperboy.RssSourceStore.get_instance();
        var source = store.get_source_by_url(url);
        if (source != null) {
            return create_rss_source_item_data(source);
        }
        return null;
    }
}
