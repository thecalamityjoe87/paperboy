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

public class ContentView : GLib.Object {
    private weak NewsWindow? window;
    
    public Gtk.ScrolledWindow main_scrolled;
    // Wraps main_scrolled so the vertical scroll edge-fades (see
    // update_vertical_scroll_fades) stay pinned to the viewport's actual
    // top/bottom regardless of scroll position - fade widgets placed inside
    // main_scrolled itself would scroll away with the content instead of
    // staying fixed. This, not main_scrolled directly, is what gets placed
    // into the window (see appWindow.vala's Adw.NavigationPage).
    public Gtk.Overlay main_scroll_overlay;
    public Gtk.Box content_area;
    public Gtk.Box content_box;
    // Limits how wide a page gets (see set_page_width()).
    private Adw.Clamp content_clamp;
    public Gtk.Box main_content_container;
    public Gtk.Label podcasts_hero_title;
    public Gtk.Box hero_container;
    public Gtk.Box featured_box;
    public Gtk.Separator hero_trending_separator;
    public Gtk.Box trending_section_wrapper;
    public Gtk.Label trending_label;
    public Gtk.Box trending_hero_container;
    public Gtk.FlowBox columns_row;
    public Gtk.FlowBox podcast_search_flow;
    public Gtk.Box magazine_library_header_actions;
    public Gtk.Button magazine_library_add_button;
    public Gtk.Button magazine_library_organize_button;
    // Shown only while viewing the History page - see HeaderManager.wire_clear_history_button().
    public Gtk.Button clear_history_button;
    public Gtk.Overlay date_overlay;
    public Gtk.Label date_label;
    public Gtk.FlowBox magazine_library_flow;
    public Gtk.Box magazine_library_trash_zone;
    public Gtk.Revealer magazine_library_trash_revealer;
    public Gtk.Revealer magazine_selection_revealer;
    public Gtk.Label magazine_selection_label;
    public Gtk.Button magazine_selection_all_button;
    public Gtk.Button magazine_selection_cancel_button;
    public Gtk.Button magazine_selection_delete_button;
    public Gtk.Box category_sections_container;
    // Opt-in preview rows for other app features shown at the top of My
    // Feed - see MyFeedExtrasController.
    public Gtk.Box myfeed_extras_container;
    public Gtk.Box sports_scores_container;
    public Gtk.Separator favorite_teams_separator;
    public Gtk.Label favorite_teams_label;
    public Gtk.Box favorite_teams_container;
    public Gtk.Separator highlights_separator;
    public Gtk.Box highlights_container;
    public LeagueBadgeCarousel league_badge_carousel;
    public Gtk.Separator hero_scores_separator;
    public Gtk.Separator scores_articles_separator;
    public Gtk.Box stocks_ticker_container;
    public Gtk.Separator hero_stocks_separator;
    public Gtk.Separator stocks_articles_separator;
    public Gtk.Separator hero_frontpage_separator;
    public Gtk.Box category_icon_holder;
    public Gtk.Label category_label;
    // Shown only for a followed RSS feed that also looks like a podcast
    // feed (see HeaderManager.update_podcast_button()) - hidden otherwise.
    public Gtk.Button rss_podcast_button;
    // Local-area weather, right side of the title/date rows (see HeaderManager.update_weather()).
    public Gtk.Box weather_box;
    public Gtk.Image weather_icon;
    public Gtk.Label weather_temp_label;
    public Gtk.Label weather_condition_label;
    public Gtk.Label weather_range_label;
    // The button's child is an icon + label box (not a plain label), so
    // HeaderManager updates this directly rather than via set_label().
    public Gtk.Label rss_podcast_button_label;
    public Gtk.Label category_subtitle;
    public Gtk.Overlay main_overlay;
    public Gtk.Box loading_container;
    public Gtk.Spinner loading_spinner;
    public Gtk.Label loading_label;
    public Gtk.Box personalized_message_box;
    public Gtk.Label personalized_message_label;
    public Gtk.Label personalized_message_sub_label;
    public Gtk.Button personalized_message_action;
    public Gtk.Box local_news_message_box;
    public Gtk.Label local_news_title;
    public Gtk.Label local_news_hint;
    public Gtk.Button local_news_button;
    public Gtk.Box error_message_box;
    public Gtk.Image error_icon;
    public Gtk.Label error_message_label;
    public Gtk.Button error_retry_button;
    
    private Gtk.Button? load_more_button_widget = null;
    private Gtk.Spinner? load_more_button_spinner = null;
    private Gtk.Label? load_more_button_label = null;

    public ContentView(NewsPreferences prefs) {
        // Scrolled viewport that will be pushed into the NavigationPage by the caller
        main_scrolled = new Gtk.ScrolledWindow();
        main_scrolled.set_vexpand(true);
        main_scrolled.set_hexpand(true);

        // Create a size-constraining container that responds to window size
        content_area = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        content_area.set_halign(Gtk.Align.FILL);
        content_area.set_hexpand(true);

        // Create a container for category label and grid
        content_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        content_box.set_hexpand(true);
        content_box.set_halign(Gtk.Align.FILL);

        // Create a container for category header (title + date)
        var header_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 4);
        // Matches main_content_container's own margin_start/end (see
        // Managers.LayoutManager.H_MARGIN) below, so the category
        // icon/label, source info, and date/subtitle all line up with the
        // hero cards and grid content instead of sitting inside their edges.
        header_box.set_margin_start(Managers.LayoutManager.H_MARGIN);
        header_box.set_margin_end(Managers.LayoutManager.H_MARGIN);
        header_box.set_margin_top(12);
        header_box.set_margin_bottom(6);

        // Create horizontal box for category label and source info
        var title_row = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 8);

        // Add category label (bigger size) - left aligned
        category_label = new Gtk.Label(_("World News"));
        category_label.set_xalign(0);
        category_label.set_hexpand(true);
        category_label.add_css_class("heading");
        category_label.add_css_class("title-1");
        var category_attrs = new Pango.AttrList();
        category_attrs.insert(Pango.attr_scale_new(1.3));
        category_attrs.insert(Pango.attr_weight_new(Pango.Weight.BOLD));
        category_label.set_attributes(category_attrs);

        // Create a small icon holder and a title container so we can
        // display a category icon to the left of the title text.
        category_icon_holder = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);

        var cat_title_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 8);
        cat_title_box.append(category_icon_holder);
        cat_title_box.append(category_label);
        title_row.append(cat_title_box);

        // History page action - lives in the title row since the date row is hidden there.
        clear_history_button = new Gtk.Button.with_label(_("Clear History"));
        clear_history_button.add_css_class("destructive-action");
        clear_history_button.add_css_class("pill");
        clear_history_button.set_halign(Gtk.Align.END);
        clear_history_button.set_valign(Gtk.Align.CENTER);
        clear_history_button.set_visible(false);
        title_row.append(clear_history_button);

        // Title and date rows share an overlay so the weather can span both.
        var header_rows = new Gtk.Box(Gtk.Orientation.VERTICAL, 4);
        var header_rows_overlay = new Gtk.Overlay();
        header_rows_overlay.set_child(header_rows);
        header_rows.append(title_row);

        // Add current date label - weekday + full month name/day, no year.
        // rss_podcast_button floats over this row as a Gtk.Overlay child
        // (same idiom as root_overlay/main_scroll_overlay elsewhere in this
        // codebase) rather than a plain Gtk.Box sibling: an overlay child's
        // size doesn't inflate the overlay's own measured height by default,
        // so the button (taller than the date text, once its icon + pill
        // padding are included) can sit bottom-aligned flush with the date
        // text without growing this row - keeping the separator below at a
        // constant position whether or not the current feed has a
        // discovered podcast (see rss_podcast_button's opacity/can_target
        // toggling below instead of set_visible(), for the same reason).
        date_overlay = new Gtk.Overlay();

        var date = new DateTime.now_local();
        var date_str = DateUtils.full_date(date);
        date_label = new Gtk.Label(date_str);
        date_label.set_xalign(0);
        date_label.add_css_class("dim-label");
        date_label.add_css_class("header-date-label");
        date_overlay.set_child(date_label);

        rss_podcast_button = new Gtk.Button();
        var podcast_button_content = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
        string[] podcast_candidates = {
            "icons/symbolic/podcast-mono-white.svg",
            "icons/podcast-mono-white.svg"
        };
        string? podcast_icon_path = null;
        foreach (var c in podcast_candidates) {
            podcast_icon_path = DataPathsUtils.find_data_file(c);
            if (podcast_icon_path != null) break;
        }
        if (podcast_icon_path != null) {
            var img = new Gtk.Image();
            img.set_from_file(podcast_icon_path);
            img.set_pixel_size(16);
            podcast_button_content.append(img);
        }
        rss_podcast_button_label = new Gtk.Label(_("Add podcast"));
        podcast_button_content.append(rss_podcast_button_label);
        rss_podcast_button.set_child(podcast_button_content);
        rss_podcast_button.add_css_class("pill");
        rss_podcast_button.set_halign(Gtk.Align.END);
        rss_podcast_button.set_valign(Gtk.Align.END);
        // Stays visible (reserving its overlay position) always - see
        // HeaderManager.update_podcast_button(), which toggles opacity/
        // can_target instead of visibility for the reason explained above.
        rss_podcast_button.set_opacity(0);
        rss_podcast_button.set_can_target(false);
        date_overlay.add_overlay(rss_podcast_button);

        // Magazines page actions - same floating-corner idiom as
        // rss_podcast_button right above, in the same date_overlay row
        // (the page's own in-content header area, not the OS window
        // titlebar). Plain set_visible() rather than opacity/can_target
        // toggling: unlike rss_podcast_button (which can appear/disappear
        // while staying on the same RSS category, and must not shift the
        // separator below when it does), this only ever changes when
        // navigating to or away from Magazines entirely, where the whole
        // page underneath is being rebuilt anyway.
        magazine_library_header_actions = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 8);
        magazine_library_header_actions.set_halign(Gtk.Align.END);
        magazine_library_header_actions.set_valign(Gtk.Align.END);
        magazine_library_organize_button = new Gtk.Button.with_label(_("Organize Rack"));
        magazine_library_organize_button.add_css_class("pill");
        magazine_library_header_actions.append(magazine_library_organize_button);
        magazine_library_add_button = new Gtk.Button.with_label(_("Add Magazines"));
        magazine_library_add_button.add_css_class("suggested-action");
        magazine_library_add_button.add_css_class("pill");
        magazine_library_header_actions.append(magazine_library_add_button);
        magazine_library_header_actions.set_visible(false);
        date_overlay.add_overlay(magazine_library_header_actions);

        header_rows.append(date_overlay);
        header_box.append(header_rows_overlay);

        // Sized to fit within the title + date rows (72px) without growing them.
        weather_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        weather_box.set_halign(Gtk.Align.END);
        weather_box.set_valign(Gtk.Align.CENTER);
        weather_icon = new Gtk.Image();
        weather_icon.set_pixel_size(44);
        weather_icon.set_valign(Gtk.Align.CENTER);
        weather_icon.set_margin_end(14);
        weather_box.append(weather_icon);

        var weather_text = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        weather_text.set_valign(Gtk.Align.CENTER);
        weather_temp_label = new Gtk.Label("");
        weather_temp_label.set_xalign(0);
        var temp_attrs = new Pango.AttrList();
        temp_attrs.insert(Pango.attr_scale_new(2.0));
        temp_attrs.insert(Pango.attr_weight_new(Pango.Weight.SEMIBOLD));
        weather_temp_label.set_attributes(temp_attrs);
        weather_text.append(weather_temp_label);
        weather_condition_label = new Gtk.Label("");
        weather_condition_label.set_xalign(0);
        weather_text.append(weather_condition_label);
        weather_box.append(weather_text);

        weather_range_label = new Gtk.Label("");
        weather_range_label.add_css_class("dim-label");
        // Bottom-aligned with the condition line.
        weather_range_label.set_valign(Gtk.Align.END);
        weather_range_label.set_margin_start(10);
        weather_box.append(weather_range_label);
        weather_box.set_visible(false);
        header_rows_overlay.add_overlay(weather_box);

        // Same faint line used elsewhere (hero/scores/article-grid
        // separators) - sits between the date and whichever title comes
        // next: category_subtitle ("TOP STORIES RIGHT NOW") when it's
        // visible, or - since an invisible widget takes no layout space -
        // effectively between the date and HeroCarousel's "FEATURED" label
        // (a separate widget entirely, appended into featured_box) for
        // every other category.
        var date_title_separator = new Gtk.Separator(Gtk.Orientation.HORIZONTAL);
        date_title_separator.add_css_class("section-divider");
        date_title_separator.set_margin_top(8);
        header_box.append(date_title_separator);

        // Add subtitle label (used by search results) - below date, bolded.
        // Same "top-stories-title" class as HeroCarousel's "TOP STORIES"
        // label so the two match (size, weight, margin above/below).
        category_subtitle = new Gtk.Label("");
        category_subtitle.set_xalign(0);
        category_subtitle.add_css_class("caption");
        category_subtitle.add_css_class("top-stories-title");
        // A couple px shy of HeroCarousel's version even with identical
        // margin - some small structural difference (this label starts
        // hidden and toggles visible vs. being created fresh and shown
        // immediately) still nets a slightly smaller top gap. Nudge it to
        // match rather than chase the root cause further.
        category_subtitle.add_css_class("top-stories-title-in-header");
        category_subtitle.set_visible(false);
        header_box.append(category_subtitle);

        content_box.append(header_box);

        // Create a main content container that holds both hero and columns
        main_content_container = new Gtk.Box(Gtk.Orientation.VERTICAL, 12);
        main_content_container.set_halign(Gtk.Align.FILL);
        main_content_container.set_hexpand(true);
        // Explicit top-anchor: without it, sparse content shorter than the
        // viewport (e.g. one podcast search result) ended up centered.
        main_content_container.set_valign(Gtk.Align.START);
        main_content_container.set_margin_start(Managers.LayoutManager.H_MARGIN);
        main_content_container.set_margin_end(Managers.LayoutManager.H_MARGIN);
        main_content_container.set_margin_top(6);
        main_content_container.set_margin_bottom(12);

        // Section title shown above hero_container only for the Podcasts
        // page (see Managers.PodcastManager.prepare_containers()) - same
        // "caption" + .top-stories-title styling as HeroCarousel's own
        // "FEATURED" label, so it reads as the same kind of section header.
        // Permanent sibling of hero_container (hidden by default), toggled
        // the same way hero_scores_separator/hero_frontpage_separator are:
        // LayoutManager.prepare_for_new_fetch() hides it again whenever any
        // news category is fetched, so it never lingers over Top Ten/Front
        // Page's own hero rows after leaving Podcasts.
        podcasts_hero_title = new Gtk.Label("");
        podcasts_hero_title.set_xalign(0);
        podcasts_hero_title.add_css_class("caption");
        podcasts_hero_title.add_css_class("top-stories-title");
        podcasts_hero_title.set_markup(_("<span size='26000'><b>START LISTENING</b></span>"));
        podcasts_hero_title.set_visible(false);
        main_content_container.append(podcasts_hero_title);

        // Hero container - fill the main container width
        hero_container = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 12);
        hero_container.set_halign(Gtk.Align.FILL);
        hero_container.set_hexpand(true);
        hero_container.set_homogeneous(true); // Equal width for side-by-side heroes

        featured_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        featured_box.set_halign(Gtk.Align.FILL);
        featured_box.set_hexpand(true);

        hero_container.append(featured_box);
        main_content_container.append(hero_container);

        // Trending section (Front Page only) - Top Ten's exact hero+grid
        // design, transplanted between the Hero Carousel and Headlines.
        // Label matches CategorySection's own header styling (e.g.
        // Headlines/World) rather than the hero carousel's title. Hero row
        // mirrors hero_container's side-by-side layout (hero cards append
        // directly into it, same as Top Ten did). The remaining articles
        // land in the existing columns_row below (unused by Front Page
        // otherwise).
        hero_trending_separator = new Gtk.Separator(Gtk.Orientation.HORIZONTAL);
        hero_trending_separator.add_css_class("section-divider");
        hero_trending_separator.set_margin_top(14);
        hero_trending_separator.set_margin_bottom(14);
        hero_trending_separator.set_visible(false);
        main_content_container.append(hero_trending_separator);

        // Wrapped together (like CategorySection's own wrapper) with the
        // same 20px label-to-row spacing CategorySection uses, rather than
        // main_content_container's own 12px inter-child spacing - so
        // Trending's title-to-cards gap matches Headlines/World/etc.
        trending_section_wrapper = new Gtk.Box(Gtk.Orientation.VERTICAL, 20);
        trending_section_wrapper.set_halign(Gtk.Align.FILL);
        trending_section_wrapper.set_hexpand(true);
        trending_section_wrapper.set_visible(false);

        trending_label = new Gtk.Label("");
        trending_label.set_xalign(0);
        trending_label.add_css_class("caption");
        trending_label.set_markup("<span size='18000'><b>%s</b></span>".printf(_("TRENDING")));
        trending_section_wrapper.append(trending_label);

        trending_hero_container = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 12);
        trending_hero_container.set_halign(Gtk.Align.FILL);
        trending_hero_container.set_hexpand(true);
        trending_hero_container.set_homogeneous(true);
        trending_section_wrapper.append(trending_hero_container);

        main_content_container.append(trending_section_wrapper);

        // Live sports scores (Sports category only): league-header sections
        // of score cards, shown directly under the hero and above the
        // article grid below (RSS hero + article grid otherwise left
        // untouched). Owned entirely by SportsScoresController, independent
        // of category_sections_container so Front Page's own show/hide
        // logic for that container can't affect this one.
        //
        // The separators either side are only ever shown alongside this
        // container (see SportsScoresController.render/hide) - every other
        // category never has anything between the hero and the article
        // grid, so they'd otherwise show a stray line with nothing to divide.
        // Equal margin on both sides of each separator (rather than
        // leaning on sports_scores_container's own margin, which only
        // padded its top and left the hero-side gap uneven) so the hero,
        // divider, score panel, divider, and article grid all land the
        // same distance apart.
        hero_scores_separator = new Gtk.Separator(Gtk.Orientation.HORIZONTAL);
        hero_scores_separator.add_css_class("section-divider");
        hero_scores_separator.set_margin_top(14);
        hero_scores_separator.set_margin_bottom(14);
        hero_scores_separator.set_visible(false);
        main_content_container.append(hero_scores_separator);

        // League badge carousel (Sports only) - one badge per league with
        // any game today, filtering sports_scores_container below down to
        // whichever league is selected. Owned by SportsScoresController,
        // same as sports_scores_container itself.
        league_badge_carousel = new LeagueBadgeCarousel();
        league_badge_carousel.root.set_visible(false);
        league_badge_carousel.root.set_margin_bottom(24);
        main_content_container.append(league_badge_carousel.root);

        sports_scores_container = new Gtk.Box(Gtk.Orientation.VERTICAL, 32);
        sports_scores_container.set_halign(Gtk.Align.FILL);
        sports_scores_container.set_hexpand(true);
        sports_scores_container.set_visible(false);
        main_content_container.append(sports_scores_container);

        // "My Teams" (Sports only) - one score-card row per favorited team
        // (see Preferences > Sports Score Cards > Favorite Teams), always
        // visible regardless of which league badge is selected above.
        // Owned by SportsScoresController, same as sports_scores_container.
        // A real divider (not just spacing) marks the boundary with the
        // league sections above, since this is a distinct grouping, not
        // another one of them.
        favorite_teams_separator = new Gtk.Separator(Gtk.Orientation.HORIZONTAL);
        favorite_teams_separator.add_css_class("section-divider");
        favorite_teams_separator.set_margin_top(10);
        favorite_teams_separator.set_margin_bottom(20);
        favorite_teams_separator.set_visible(false);
        main_content_container.append(favorite_teams_separator);

        // A dim, small-caps "eyebrow" rather than CategorySection's own
        // bold header size - each favorited team already gets its own
        // logo+name header at that weight, so using the same size here for
        // "MY TEAMS" made the two look like competing headers stacked on
        // top of each other instead of a group label over its contents.
        favorite_teams_label = new Gtk.Label("");
        favorite_teams_label.set_xalign(0);
        favorite_teams_label.add_css_class("caption");
        favorite_teams_label.add_css_class("dim-label");
        favorite_teams_label.set_markup("<span size='12000' weight='bold' letter_spacing='1400'>%s</span>".printf(_("MY TEAMS")));
        favorite_teams_label.set_visible(false);
        favorite_teams_label.set_margin_bottom(10);
        main_content_container.append(favorite_teams_label);

        favorite_teams_container = new Gtk.Box(Gtk.Orientation.VERTICAL, 32);
        favorite_teams_container.set_halign(Gtk.Align.FILL);
        favorite_teams_container.set_hexpand(true);
        favorite_teams_container.set_visible(false);
        main_content_container.append(favorite_teams_container);

        // Sports "Highlights" video row, owned by SportsScoresController.
        highlights_separator = new Gtk.Separator(Gtk.Orientation.HORIZONTAL);
        highlights_separator.add_css_class("section-divider");
        highlights_separator.set_margin_top(10);
        highlights_separator.set_margin_bottom(20);
        highlights_separator.set_visible(false);
        main_content_container.append(highlights_separator);

        highlights_container = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        highlights_container.set_halign(Gtk.Align.FILL);
        highlights_container.set_hexpand(true);
        highlights_container.set_visible(false);
        main_content_container.append(highlights_container);

        scores_articles_separator = new Gtk.Separator(Gtk.Orientation.HORIZONTAL);
        scores_articles_separator.add_css_class("section-divider");
        scores_articles_separator.set_margin_top(14);
        scores_articles_separator.set_margin_bottom(14);
        scores_articles_separator.set_visible(false);
        main_content_container.append(scores_articles_separator);

        // Stocks ticker (Business category only): same additive pattern as
        // the Sports scores container above, owned entirely by
        // StocksTickerController - see its class doc for details.
        hero_stocks_separator = new Gtk.Separator(Gtk.Orientation.HORIZONTAL);
        hero_stocks_separator.add_css_class("section-divider");
        hero_stocks_separator.set_margin_top(14);
        hero_stocks_separator.set_margin_bottom(14);
        hero_stocks_separator.set_visible(false);
        main_content_container.append(hero_stocks_separator);

        stocks_ticker_container = new Gtk.Box(Gtk.Orientation.VERTICAL, 32);
        stocks_ticker_container.set_halign(Gtk.Align.FILL);
        stocks_ticker_container.set_hexpand(true);
        stocks_ticker_container.set_visible(false);
        main_content_container.append(stocks_ticker_container);

        stocks_articles_separator = new Gtk.Separator(Gtk.Orientation.HORIZONTAL);
        stocks_articles_separator.add_css_class("section-divider");
        stocks_articles_separator.set_margin_top(14);
        stocks_articles_separator.set_margin_bottom(14);
        stocks_articles_separator.set_visible(false);
        main_content_container.append(stocks_articles_separator);

        // Article grid - a real grid (FlowBox) so cards line up into even rows
        // and columns with consistent gutters, instead of independently
        // stacking columns that can drift out of alignment.
        columns_row = new Gtk.FlowBox();
        columns_row.set_halign(Gtk.Align.FILL);
        columns_row.set_valign(Gtk.Align.START);
        columns_row.set_hexpand(true);
        columns_row.set_vexpand(true);
        // Homogeneous: every card now has a fixed, hard-coded total height
        // (fixed picture height + fixed title-area height, see ArticleCard),
        // so this just reinforces that every card and row is forced identical.
        columns_row.set_homogeneous(true);
        columns_row.set_row_spacing(12);
        columns_row.set_column_spacing(12);
        columns_row.set_selection_mode(Gtk.SelectionMode.NONE);
        columns_row.set_min_children_per_line(3);
        columns_row.set_max_children_per_line(3);

        // Do not call rebuild_columns here; caller will arrange columns
        main_content_container.append(columns_row);

        // Dedicated grid for podcast search results, deliberately separate
        // from columns_row above (shared with the news-article grid and
        // reconfigured elsewhere by LayoutManager.rebuild_columns()).
        // Fixed at exactly 4 columns, homogeneous, FILL - no dynamic
        // column count, so padding stays even on both sides.
        podcast_search_flow = new Gtk.FlowBox();
        podcast_search_flow.set_halign(Gtk.Align.FILL);
        podcast_search_flow.set_valign(Gtk.Align.START);
        podcast_search_flow.set_hexpand(true);
        // vexpand false: with true, a sparse result set ended up vertically
        // centered in the claimed space instead of staying pinned to top.
        podcast_search_flow.set_vexpand(false);
        podcast_search_flow.set_homogeneous(true);
        podcast_search_flow.set_row_spacing(16);
        podcast_search_flow.set_column_spacing(16);
        podcast_search_flow.set_selection_mode(Gtk.SelectionMode.NONE);
        podcast_search_flow.set_min_children_per_line(4);
        podcast_search_flow.set_max_children_per_line(4);
        // Explicit, equal, fixed margins on the FlowBox itself - not
        // relying on FILL's internal distribution to be symmetric on its
        // own. main_content_container's own H_MARGIN already applies
        // equally on both sides around this box, so 0/0 here just makes
        // that explicit rather than assumed.
        podcast_search_flow.set_margin_start(0);
        podcast_search_flow.set_margin_end(0);
        podcast_search_flow.set_visible(false);

        main_content_container.append(podcast_search_flow);

        // Same faint divider as hero_scores_separator/scores_articles_separator,
        // shown only alongside category_sections_container (see LayoutManager's
        // prepare_category_sections/teardown_category_sections) so it never
        // shows for the other views that use the flat columns_row instead.
        // Placed before myfeed_extras_container below (not after), so it
        // sits directly under the hero regardless of what the first row
        // actually is - one of My Feed's own extra preview rows, or (with
        // those all off) the first interleaved source/category row.
        hero_frontpage_separator = new Gtk.Separator(Gtk.Orientation.HORIZONTAL);
        hero_frontpage_separator.add_css_class("section-divider");
        hero_frontpage_separator.set_margin_top(14);
        hero_frontpage_separator.set_margin_bottom(14);
        hero_frontpage_separator.set_visible(false);
        main_content_container.append(hero_frontpage_separator);

        // Opt-in preview rows (Sports/Markets/Podcasts/Magazines) shown at
        // the top of My Feed, above its own source/category rows below -
        // see MyFeedExtrasController. Its own dedicated container, same
        // pattern as sports_scores_container/stocks_ticker_container below,
        // rather than going through category_sections_container, since
        // these rows have no article/search/overflow-queue concept.
        myfeed_extras_container = new Gtk.Box(Gtk.Orientation.VERTICAL, 16);
        myfeed_extras_container.set_halign(Gtk.Align.FILL);
        myfeed_extras_container.set_hexpand(true);
        myfeed_extras_container.set_margin_bottom(16);
        myfeed_extras_container.set_visible(false);
        main_content_container.append(myfeed_extras_container);

        // Category-grouped sections (Front Page only): one labeled,
        // horizontally-scrollable row of cards per category, built and
        // shown/hidden by LayoutManager instead of the flat columns_row.
        category_sections_container = new Gtk.Box(Gtk.Orientation.VERTICAL, 16);
        category_sections_container.set_halign(Gtk.Align.FILL);
        category_sections_container.set_hexpand(true);
        category_sections_container.set_visible(false);
        main_content_container.append(category_sections_container);

        // Holds uncategorized magazines as a flat grid, same as
        // PodcastCard/ArticleCard grids elsewhere - categorized ones render
        // as CategorySection rows into category_sections_container instead
        // (see Managers.MagazineLibraryManager.render_library() and
        // Prefs.magazine_uncategorized_as_grid). Appended after
        // category_sections_container, not before, so real category rows
        // always render above the Uncategorized grid (or its own row, in
        // the non-grid display mode) rather than below it.
        magazine_library_flow = new Gtk.FlowBox();
        magazine_library_flow.set_halign(Gtk.Align.FILL);
        magazine_library_flow.set_valign(Gtk.Align.START);
        magazine_library_flow.set_hexpand(true);
        magazine_library_flow.set_vexpand(false);
        magazine_library_flow.set_homogeneous(true);
        magazine_library_flow.set_row_spacing(16);
        magazine_library_flow.set_column_spacing(16);
        magazine_library_flow.set_selection_mode(Gtk.SelectionMode.NONE);
        magazine_library_flow.set_min_children_per_line(4);
        magazine_library_flow.set_max_children_per_line(4);
        magazine_library_flow.set_visible(false);
        main_content_container.append(magazine_library_flow);

        // Create an overlay container for main content and loading spinner
        main_overlay = new Gtk.Overlay();
        main_overlay.set_child(main_content_container);

        // Loading spinner container (initially hidden) - centered over main content
        loading_container = new Gtk.Box(Gtk.Orientation.VERTICAL, 16);
        loading_container.set_halign(Gtk.Align.CENTER);
        loading_container.set_valign(Gtk.Align.CENTER);
        loading_container.set_hexpand(false);
        loading_container.set_vexpand(false);
        loading_container.set_visible(false);

        loading_spinner = new Gtk.Spinner();
        loading_spinner.set_size_request(48, 48);
        loading_container.append(loading_spinner);

        // Constructed empty - loading_container is only ever made visible
        // from LoadingStateManager.show_loading_spinner(), which always
        // sets this label's real text right before showing it, so a
        // default here would never actually be seen. That's the one place
        // this text is set now - see it for the actual wording.
        loading_label = new Gtk.Label("");
        loading_label.add_css_class("dim-label");
        loading_label.add_css_class("title-4");
        loading_container.append(loading_label);

        // Add loading spinner as overlay on top of main content area
        main_overlay.add_overlay(loading_container);

        // Personalized feed disabled message (centered). This overlays the
        // main content area and is visible only when the personalized feed
        // option is turned off.
        personalized_message_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 8);
        personalized_message_box.set_halign(Gtk.Align.FILL);
        personalized_message_box.set_valign(Gtk.Align.FILL);
        personalized_message_box.set_hexpand(true);
        personalized_message_box.set_vexpand(true);

        var inner_center = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        inner_center.set_hexpand(true);
        inner_center.set_vexpand(true);
        inner_center.set_halign(Gtk.Align.CENTER);
        inner_center.set_valign(Gtk.Align.CENTER);

        personalized_message_label = new Gtk.Label("");
        personalized_message_label.add_css_class("dim-label");
        personalized_message_label.add_css_class("title-4");
        personalized_message_label.set_halign(Gtk.Align.CENTER);
        personalized_message_label.set_valign(Gtk.Align.CENTER);
        personalized_message_label.set_justify(Gtk.Justification.CENTER);
        personalized_message_label.set_xalign(0.5f);
        personalized_message_label.set_wrap(true);
        personalized_message_label.set_wrap_mode(Pango.WrapMode.WORD_CHAR);
        inner_center.append(personalized_message_label);

        personalized_message_sub_label = new Gtk.Label("");
        personalized_message_sub_label.add_css_class("dim-label");
        personalized_message_sub_label.add_css_class("caption");
        personalized_message_sub_label.set_halign(Gtk.Align.CENTER);
        personalized_message_sub_label.set_valign(Gtk.Align.CENTER);
        personalized_message_sub_label.set_justify(Gtk.Justification.CENTER);
        personalized_message_sub_label.set_wrap(true);
        personalized_message_sub_label.set_wrap_mode(Pango.WrapMode.WORD_CHAR);
        personalized_message_sub_label.set_margin_top(6);
        personalized_message_sub_label.set_visible(false);
        inner_center.append(personalized_message_sub_label);

        personalized_message_action = new Gtk.Button.with_label(_("Personalize My Feed"));
        personalized_message_action.set_halign(Gtk.Align.CENTER);
        personalized_message_action.set_valign(Gtk.Align.CENTER);
        personalized_message_action.set_margin_top(8);
        personalized_message_action.set_visible(false);
        inner_center.append(personalized_message_action);

        personalized_message_box.append(inner_center);

        // Local News overlay
        local_news_message_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 8);
        local_news_message_box.set_halign(Gtk.Align.FILL);
        local_news_message_box.set_valign(Gtk.Align.FILL);
        local_news_message_box.set_hexpand(true);
        local_news_message_box.set_vexpand(true);

        var ln_inner = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        ln_inner.set_hexpand(true);
        ln_inner.set_vexpand(true);
        ln_inner.set_halign(Gtk.Align.CENTER);
        ln_inner.set_valign(Gtk.Align.CENTER);

        local_news_title = new Gtk.Label(_("To See Local News, Set Your Location in Preferences"));
        local_news_title.add_css_class("title-4");
        local_news_title.add_css_class("dim-label");
        local_news_title.set_halign(Gtk.Align.CENTER);
        local_news_title.set_valign(Gtk.Align.CENTER);
        local_news_title.set_justify(Gtk.Justification.CENTER);
        local_news_title.set_wrap(true);
        ln_inner.append(local_news_title);

        local_news_hint = new Gtk.Label(_("Open the main menu (☰) → choose 'Manage locations' to configure your city or postal code."));
        local_news_hint.add_css_class("dim-label");
        local_news_hint.set_halign(Gtk.Align.CENTER);
        local_news_hint.set_valign(Gtk.Align.CENTER);
        local_news_hint.set_wrap(true);
        local_news_hint.set_margin_top(6);
        ln_inner.append(local_news_hint);

        local_news_button = new Gtk.Button.with_label(_("Set Location"));
        local_news_button.set_halign(Gtk.Align.CENTER);
        local_news_button.set_valign(Gtk.Align.CENTER);
        local_news_button.set_margin_top(12);
        ln_inner.append(local_news_button);

        local_news_message_box.append(ln_inner);
        local_news_message_box.set_visible(false);

        // Error message overlay (for fetch failures)
        // Centered, not FILL - a full-size overlay blocked clicks on the page header's buttons.
        error_message_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 8);
        error_message_box.set_halign(Gtk.Align.CENTER);
        error_message_box.set_valign(Gtk.Align.CENTER);

        var error_inner = new Gtk.Box(Gtk.Orientation.VERTICAL, 12);
        error_inner.set_hexpand(true);
        error_inner.set_vexpand(true);
        error_inner.set_halign(Gtk.Align.CENTER);
        error_inner.set_valign(Gtk.Align.CENTER);

        error_icon = new Gtk.Image.from_icon_name("dialog-error-symbolic");
        error_icon.set_pixel_size(48);
        error_icon.set_halign(Gtk.Align.CENTER);
        error_inner.append(error_icon);

        error_message_label = new Gtk.Label(_("Something went wrong. Try refreshing..."));
        error_message_label.add_css_class("title-4");
        error_message_label.set_halign(Gtk.Align.CENTER);
        error_message_label.set_valign(Gtk.Align.CENTER);
        error_message_label.set_justify(Gtk.Justification.CENTER);
        error_message_label.set_wrap(true);
        error_inner.append(error_message_label);

        error_retry_button = new Gtk.Button.with_label(_("Refresh"));
        error_retry_button.set_halign(Gtk.Align.CENTER);
        error_retry_button.set_valign(Gtk.Align.CENTER);
        error_retry_button.add_css_class("suggested-action");
        error_inner.append(error_retry_button);

        error_message_box.append(error_inner);
        error_message_box.set_visible(false);

        content_box.append(main_overlay);
        content_clamp = new Adw.Clamp();
        content_clamp.set_unit(Adw.LengthUnit.PX);
        content_clamp.set_hexpand(true);
        content_clamp.set_child(content_box);
        set_page_width(0);
        content_area.append(content_clamp);
        main_scrolled.set_child(content_area);
        // Don't jump to whichever widget regains focus (e.g. when a dialog closes).
        var main_viewport = main_scrolled.get_child() as Gtk.Viewport;
        if (main_viewport != null) main_viewport.set_scroll_to_focus(false);

        // Vertical "more to scroll" cue for the whole page (every view, not
        // just Front Page) - same cheap edge-fade-to-background approach as
        // the category sections' horizontal fades, not an actual blur.
        main_scroll_overlay = new Gtk.Overlay();
        main_scroll_overlay.set_child(main_scrolled);

        var top_fade = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        top_fade.add_css_class("vertical-scroll-fade");
        top_fade.add_css_class("vertical-scroll-fade-top");
        top_fade.set_valign(Gtk.Align.START);
        top_fade.set_halign(Gtk.Align.FILL);
        top_fade.set_hexpand(true);
        top_fade.set_can_target(false);
        main_scroll_overlay.add_overlay(top_fade);

        var bottom_fade = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        bottom_fade.add_css_class("vertical-scroll-fade");
        bottom_fade.set_valign(Gtk.Align.END);
        bottom_fade.set_halign(Gtk.Align.FILL);
        bottom_fade.set_hexpand(true);
        bottom_fade.set_can_target(false);
        main_scroll_overlay.add_overlay(bottom_fade);

        // Drag-a-magazine-here-to-remove-it zone for the Magazines page -
        // an overlay of main_scroll_overlay (wraps main_scrolled itself),
        // not a child of main_content_container, for the same reason
        // top_fade/bottom_fade are: content inside main_scrolled scrolls
        // away, but an overlay on the scroller's own widget stays pinned
        // to the bottom of the viewport regardless of scroll position - so
        // it's always reachable without scrolling all the way down. Only
        // shown while a card is actively being dragged (see
        // Managers.MagazineLibraryManager) - a permanently-visible bar
        // would otherwise sit over the grid the rest of the time.
        magazine_library_trash_zone = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        magazine_library_trash_zone.add_css_class("magazine-trash-zone");
        var trash_icon = new Gtk.Image.from_icon_name("user-trash-symbolic");
        trash_icon.set_pixel_size(28);
        // A Gtk.Box centers children along its own orientation axis only
        // via hexpand+halign - without these the icon sat flush at the
        // box's start edge instead of the middle of the 64x64 circle.
        trash_icon.set_hexpand(true);
        trash_icon.set_vexpand(true);
        trash_icon.set_halign(Gtk.Align.CENTER);
        trash_icon.set_valign(Gtk.Align.CENTER);
        magazine_library_trash_zone.append(trash_icon);
        magazine_library_trash_zone.set_size_request(64, 64);

        // Slides up from the bottom edge on reveal instead of just
        // popping into view - same idiom as PodcastPane/MagazineReaderSheet.
        // Visibility is driven by set_reveal_child(), not set_visible() on
        // the zone itself (see Managers.MagazineLibraryManager).
        magazine_library_trash_revealer = new Gtk.Revealer();
        magazine_library_trash_revealer.set_transition_type(Gtk.RevealerTransitionType.SLIDE_UP);
        magazine_library_trash_revealer.set_transition_duration(200);
        magazine_library_trash_revealer.set_halign(Gtk.Align.CENTER);
        magazine_library_trash_revealer.set_valign(Gtk.Align.END);
        magazine_library_trash_revealer.set_margin_bottom(20);
        magazine_library_trash_revealer.set_reveal_child(false);
        magazine_library_trash_revealer.set_child(magazine_library_trash_zone);
        main_scroll_overlay.add_overlay(magazine_library_trash_revealer);

        // Magazines selection-mode action bar (see MagazineLibraryManager).
        var selection_bar = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 8);
        selection_bar.add_css_class("magazine-selection-bar");
        magazine_selection_label = new Gtk.Label("");
        magazine_selection_label.set_margin_start(8);
        magazine_selection_label.set_margin_end(8);
        selection_bar.append(magazine_selection_label);
        magazine_selection_all_button = new Gtk.Button.with_label(_("Select all"));
        magazine_selection_all_button.add_css_class("pill");
        selection_bar.append(magazine_selection_all_button);
        magazine_selection_cancel_button = new Gtk.Button.with_label(_("Cancel"));
        magazine_selection_cancel_button.add_css_class("pill");
        selection_bar.append(magazine_selection_cancel_button);
        magazine_selection_delete_button = new Gtk.Button.with_label(_("Delete"));
        magazine_selection_delete_button.add_css_class("pill");
        magazine_selection_delete_button.add_css_class("destructive-action");
        selection_bar.append(magazine_selection_delete_button);

        magazine_selection_revealer = new Gtk.Revealer();
        magazine_selection_revealer.set_transition_type(Gtk.RevealerTransitionType.SLIDE_UP);
        magazine_selection_revealer.set_transition_duration(200);
        magazine_selection_revealer.set_halign(Gtk.Align.CENTER);
        magazine_selection_revealer.set_valign(Gtk.Align.END);
        magazine_selection_revealer.set_margin_bottom(20);
        magazine_selection_revealer.set_reveal_child(false);
        magazine_selection_revealer.set_child(selection_bar);
        main_scroll_overlay.add_overlay(magazine_selection_revealer);

        Gtk.Adjustment vadj = main_scrolled.get_vadjustment();
        vadj.value_changed.connect(() => update_vertical_scroll_fades(vadj, top_fade, bottom_fade));
        vadj.changed.connect(() => update_vertical_scroll_fades(vadj, top_fade, bottom_fade));
        update_vertical_scroll_fades(vadj, top_fade, bottom_fade);
    }

    /**
    * Same idea as CategorySection's horizontal fades: each one only shows
    * when there's actually more content in that direction, so the top fade
    * stays hidden until the page has been scrolled down from the very top,
    * and the bottom fade hides once the true end of the page is reached.
    */
    private void update_vertical_scroll_fades(Gtk.Adjustment adj, Gtk.Widget top_fade, Gtk.Widget bottom_fade) {
        top_fade.set_visible(adj.get_value() > adj.get_lower() + 1.0);
        bottom_fade.set_visible(adj.get_value() < adj.get_upper() - adj.get_page_size() - 1.0);
    }
    
    public void set_window(NewsWindow win) {
        window = win;
        if (league_badge_carousel != null) league_badge_carousel.set_window(win);

        // Rubber-band bounce past the top/bottom - tied to value_changed
        // since kinetic scrolls coast to the edge over several frames.
        var vadj = main_scrolled.get_vadjustment();
        bool was_at_top = vadj.get_value() <= vadj.get_lower() + 0.5;
        bool was_at_bottom = vadj.get_value() >= vadj.get_upper() - vadj.get_page_size() - 0.5;
        vadj.value_changed.connect(() => {
            bool at_top = vadj.get_value() <= vadj.get_lower() + 0.5;
            bool at_bottom = vadj.get_value() >= vadj.get_upper() - vadj.get_page_size() - 0.5;
            if (window != null && window.animation_manager != null) {
                if (at_top && !was_at_top) {
                    window.animation_manager.bounce_scroll_edge(content_area, Managers.BounceEdge.TOP, 500.0);
                }
                if (at_bottom && !was_at_bottom) {
                    window.animation_manager.bounce_scroll_edge(content_area, Managers.BounceEdge.BOTTOM, 500.0);
                }
            }
            was_at_top = at_top;
            was_at_bottom = at_bottom;
        });

        // Catches continued overscroll once already pinned (value_changed alone can't).
        var scroll_controller = new Gtk.EventControllerScroll(Gtk.EventControllerScrollFlags.VERTICAL);
        scroll_controller.set_propagation_phase(Gtk.PropagationPhase.CAPTURE);
        main_scrolled.add_controller(scroll_controller);
        scroll_controller.scroll.connect((dx, dy) => {
            if (window == null || window.animation_manager == null) return false;
            bool at_top = vadj.get_value() <= vadj.get_lower() + 0.5;
            bool at_bottom = vadj.get_value() >= vadj.get_upper() - vadj.get_page_size() - 0.5;
            if (dy < 0 && at_top) {
                window.animation_manager.bounce_scroll_edge(content_area, Managers.BounceEdge.TOP, 500.0);
            } else if (dy > 0 && at_bottom) {
                window.animation_manager.bounce_scroll_edge(content_area, Managers.BounceEdge.BOTTOM, 500.0);
            }
            return false;
        });
    }

    // Load more button UI handlers (called by ArticleManager signals)
    public void create_and_show_load_more_button() {
        if (load_more_button_widget != null) return;
        
        load_more_button_widget = new Gtk.Button();
        load_more_button_widget.add_css_class("suggested-action");
        load_more_button_widget.add_css_class("pill");
        load_more_button_widget.add_css_class("load-more-button");
        load_more_button_widget.set_margin_top(20);
        load_more_button_widget.set_margin_bottom(20);
        load_more_button_widget.set_halign(Gtk.Align.CENTER);

        var button_content = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 8);
        button_content.set_halign(Gtk.Align.CENTER);
        load_more_button_spinner = new Gtk.Spinner();
        load_more_button_spinner.set_visible(false);
        button_content.append(load_more_button_spinner);
        load_more_button_label = new Gtk.Label(_("Load more articles"));
        button_content.append(load_more_button_label);
        load_more_button_widget.set_child(button_content);

        load_more_button_widget.clicked.connect(() => {
            load_more_button_label.set_text(_("Loading..."));
            load_more_button_spinner.set_visible(true);
            load_more_button_spinner.start();
            load_more_button_widget.set_sensitive(false);
            load_more_button_widget.remove_css_class("suggested-action");
            load_more_button_widget.add_css_class("loading");

            Timeout.add(150, () => {
                if (window != null && window.article_manager != null) {
                    window.article_manager.load_more_articles();
                }
                return false;
            });
        });
        
        // Remove any "no more articles" message
        remove_end_of_feed_message();
        
        load_more_button_widget.add_css_class("fade-out");
        content_box.append(load_more_button_widget);
        
        Timeout.add(50, () => {
            if (load_more_button_widget != null) {
                load_more_button_widget.remove_css_class("fade-out");
                load_more_button_widget.add_css_class("fade-in");
            }
            return false;
        });
    }
    
    // Immediate removal for a view change - no fade, and also drops one still fading out.
    public void remove_load_more_button_now() {
        load_more_button_widget = null;
        load_more_button_spinner = null;
        load_more_button_label = null;
        Gtk.Widget? c = content_box.get_first_child();
        while (c != null) {
            var next = c.get_next_sibling();
            if (c.has_css_class("load-more-button")) content_box.remove(c);
            c = next;
        }
    }

    public void hide_load_more_button() {
        if (load_more_button_widget == null) return;

        // Capture the current widget reference to avoid race conditions
        // where a new button is created before this timeout fires
        var button_to_remove = load_more_button_widget;
        load_more_button_widget = null;  // Clear immediately so new button can be shown
        load_more_button_spinner = null;
        load_more_button_label = null;

        button_to_remove.add_css_class("fade-out");
        Timeout.add(300, () => {
            if (button_to_remove != null) {
                var parent = button_to_remove.get_parent() as Gtk.Box;
                if (parent != null) {
                    parent.remove(button_to_remove);
                }
            }
            return false;
        });
    }

    // Restores the load-more button to its normal clickable state once the
    // content it triggered is actually ready to show - see ArticleManager.
    // load_more_articles()'s backfill_gate.ready handler.
    public void reset_load_more_button() {
        if (load_more_button_widget == null) return;
        if (load_more_button_label != null) load_more_button_label.set_text(_("Load more articles"));
        if (load_more_button_spinner != null) {
            load_more_button_spinner.stop();
            load_more_button_spinner.set_visible(false);
        }
        load_more_button_widget.set_sensitive(true);
        load_more_button_widget.remove_css_class("loading");
        load_more_button_widget.add_css_class("suggested-action");
    }
    
    public void remove_end_of_feed_message() {
        var children = content_box.observe_children();
        for (uint i = 0; i < children.get_n_items(); i++) {
            var child = children.get_item(i) as Gtk.Widget;
            if (child is Gtk.Label) {
                var lbl = child as Gtk.Label;
                var txt = lbl.get_label();
                if (txt == _("<b>No more articles</b>") || txt == _("No more articles")) {
                    content_box.remove(lbl);
                    break;
                }
            }
        }
    }

    // Single source of truth for every page-owned container (Front Page/Top
    // Ten/My Feed, Podcasts, Magazines, Sports, Stocks). Each page's show()
    // calls this before populating its own widgets, so leaving any page can
    // never leave its content showing over another page's - previously each
    // manager guarded a hand-copied, drifting subset of this list itself.
    // Centers the page, header included, once there's more room than `width`. 0 for
    // the full width, which hide_all_pages() goes back to.
    public void set_page_width(int width) {
        int limit = width > 0 ? width : int.MAX;
        content_clamp.set_maximum_size(limit);
        content_clamp.set_tightening_threshold(limit);
    }

    public void hide_all_pages() {
        set_page_width(0);
        clear_and_hide_box(hero_container);
        if (hero_container != null && featured_box != null) hero_container.append(featured_box);

        if (podcasts_hero_title != null) podcasts_hero_title.set_visible(false);
        clear_and_hide_flowbox(podcast_search_flow);

        clear_and_hide_box(category_sections_container);
        clear_and_hide_flowbox(columns_row);

        clear_and_hide_flowbox(magazine_library_flow);
        if (magazine_library_header_actions != null) magazine_library_header_actions.set_visible(false);
        if (clear_history_button != null) clear_history_button.set_visible(false);
        if (magazine_library_trash_revealer != null) magazine_library_trash_revealer.set_reveal_child(false);

        clear_and_hide_box(trending_hero_container);
        if (trending_section_wrapper != null) trending_section_wrapper.set_visible(false);
        if (hero_trending_separator != null) hero_trending_separator.set_visible(false);
        if (hero_frontpage_separator != null) hero_frontpage_separator.set_visible(false);

        // Sports/Stocks rows are only hidden, never cleared: their
        // controllers build each section once and update those same cards
        // in place on later visits (see SportsScoresController.render()/
        // StocksTickerController.render()), so emptying these here left the
        // controllers updating detached cards behind an empty row.
        if (sports_scores_container != null) sports_scores_container.set_visible(false);
        if (favorite_teams_container != null) favorite_teams_container.set_visible(false);
        if (favorite_teams_label != null) favorite_teams_label.set_visible(false);
        if (favorite_teams_separator != null) favorite_teams_separator.set_visible(false);
        if (highlights_container != null) highlights_container.set_visible(false);
        if (highlights_separator != null) highlights_separator.set_visible(false);
        if (league_badge_carousel != null) league_badge_carousel.root.set_visible(false);
        if (hero_scores_separator != null) hero_scores_separator.set_visible(false);
        if (scores_articles_separator != null) scores_articles_separator.set_visible(false);

        if (stocks_ticker_container != null) stocks_ticker_container.set_visible(false);
        if (hero_stocks_separator != null) hero_stocks_separator.set_visible(false);
        if (stocks_articles_separator != null) stocks_articles_separator.set_visible(false);

        hide_load_more_button();
        remove_end_of_feed_message();
    }

    private void clear_and_hide_box(Gtk.Box? box) {
        if (box == null) return;
        Gtk.Widget? child = box.get_first_child();
        while (child != null) {
            Gtk.Widget? next = child.get_next_sibling();
            box.remove(child);
            child = next;
        }
        box.set_visible(false);
    }

    private void clear_and_hide_flowbox(Gtk.FlowBox? box) {
        if (box == null) return;
        Gtk.Widget? child = box.get_first_child();
        while (child != null) {
            Gtk.Widget? next = child.get_next_sibling();
            box.remove(child);
            child = next;
        }
        box.set_visible(false);
    }

    /**
     * Filter article cards based on a search query
     * Delegates ALL layout logic to LayoutManager, handles only UI presentation
     * @param query The search query (case-insensitive). Empty string shows all cards.
     */
    public void filter_by_query(string query) {
        if (window == null || window.layout_manager == null || window.search_manager == null) return;

        string query_lower = query.strip().down();

        // RESTORE MODE: query cleared - rebuild the real view via fetch_news()
        // below, so just drop the search snapshot rather than replaying it.
        if (query_lower.length == 0) {
            window.search_manager.forget_result_urls();
            MemoryUtils.trim_heap();
            hero_container.set_visible(true);

            if (window.header_manager != null) {
                window.header_manager.update_content_header_now();
            } else {
                category_subtitle.set_visible(false);
            }

            window.fetch_news();
            return;
        }

        // SEARCH MODE: search is its own view. End the underlying view's session and clear
        // every view's sections (heroes, Trending, rows, scores, stocks); results use the
        // standard grid. Clearing the query rebuilds the underlying view via fetch_news() above.
        FetchContext.begin_new(window);
        if (window.loading_state != null) window.loading_state.end_for_search();
        hide_all_pages();
        if (myfeed_extras_container != null) myfeed_extras_container.set_visible(false);
        window.layout_manager.enter_search_layout();

        // Search spans every category, not just the one on screen (e.g.
        // "Sports") - keeping that category's name/icon while showing
        // unrelated global results was confusing, so swap both for a clear
        // search-mode title. Restored in RESTORE MODE above. Only touch the
        // icon on the transition into search mode (not every debounced
        // keystroke) - update_category_icon() rebuilds/rasterizes it, and
        // it's already correct for every keystroke after the first.
        if (category_label.get_text() != _("Search results")) {
            category_label.set_text(_("Search results"));
            if (window.header_manager != null) {
                window.header_manager.update_category_icon();
                window.header_manager.update_date_label();
            }
        }

        // Delegate card dimension calculation to LayoutManager
        int col_w, img_h;
        window.layout_manager.get_card_dimensions(out col_w, out img_h);

        // Global search: query every cached category/feed, not just what's
        // currently rendered, and build fresh cards from the ranked matches.
        var matching_cards = SearchController.build_global_search_cards(
            window.search_manager,
            query,
            col_w,
            img_h,
            window.article_state_store,
            window
        );

        // Delegate layout manipulation to LayoutManager
        window.layout_manager.apply_search_filter(matching_cards);
        MemoryUtils.trim_heap();

        // UI presentation: update label
        update_search_label(matching_cards.size, query);
    }

    /**
    * Update search result label (UI presentation only)
    */
    private void update_search_label(int match_count, string query) {
        string label_text;

        if (match_count == 0) {
            label_text = _("No articles found matching \"%s\"").printf(query);
        } else {
            // Special switch when only one matching article is found
            label_text = ngettext("Search results: found %d article matching \"%s\"", "Search results: found %d articles matching \"%s\"", match_count).printf(match_count, query);
        }

        category_subtitle.set_label(label_text);
        category_subtitle.set_visible(true);
        category_subtitle.queue_resize();
    }
}

