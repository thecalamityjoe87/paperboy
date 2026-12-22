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

namespace Managers {

    /**
     * DailyBriefPage - shows the brief DailyBriefManager keeps. Renders into
     * ContentView's containers, like My Library, so it shares the other pages'
     * header, margins and scrolling.
     */
    public class DailyBriefPage : GLib.Object {
        // Sidebar/prefs routing id.
        public const string CATEGORY_ID = "daily_brief";

        // Wider than this and the lines get too long to read comfortably.
        private const int MAX_WIDTH = 1040;
        private const int SECTION_SPACING = 36;
        private const int CARD_SPACING = 12;
        private const int MIN_HALF_WIDTH = 340;
        private const int MIN_MARKET_WIDTH = 150;
        private const int MIN_GAME_WIDTH = 150;

        private weak NewsWindow window;
        private weak ContentView content_view;
        private DailyBriefManager manager;
        private PodcastPlaybackManager playback;

        // Set in show(); async callbacks check is_active() before touching shared containers.
        private FetchContext? context = null;
        private Gee.ArrayList<BriefEpisodeCard> episode_cards = new Gee.ArrayList<BriefEpisodeCard>();
        private Gtk.Label? next_brief_label = null;
        // The page only says how to turn the brief on.
        private bool shows_prompt = false;
        private Gtk.Box? markets = null;
        // Sports and podcasts, side by side.
        private Gtk.Box? halves = null;
        // Of the stories on the page, whose cards ViewStateManager tracks.
        private Gee.ArrayList<string> story_urls = new Gee.ArrayList<string>();

        public DailyBriefPage(NewsWindow window, ContentView content_view, DailyBriefManager manager, PodcastPlaybackManager playback) {
            this.window = window;
            this.content_view = content_view;
            this.manager = manager;
            this.playback = playback;
            manager.notify["building"].connect(on_build_started);
            manager.build_finished.connect(on_build_finished);
            manager.gaps_filled.connect(on_gaps_filled);
            playback.playback_state_changed.connect(() => { update_play_buttons(); });
            playback.episode_changed.connect(() => { update_play_buttons(); });
            // A brief can arrive while the window is closed to the background or behind others.
            window.notify["is-active"].connect(() => { mark_seen_if_in_use(); });
            window.prefs.daily_brief_changed.connect(on_settings_changed);
        }

        private bool is_active() {
            return window.prefs.category == CATEGORY_ID && context != null && context.still_owns_view();
        }

        private void mark_seen_if_in_use() {
            if (window.is_active && is_active() && manager.brief != null) manager.mark_seen();
        }

        public void show() {
            begin();
            if (!window.prefs.daily_brief_enabled) {
                shows_prompt = true;
                window.update_personalization_ui(); // has the prompt, shared with My Feed
                return;
            }
            manager.build_if_due();
            manager.fill_gaps_if_any();
            // While a new one is on its way the saved one is out of date, so it would look
            // like the page had already updated.
            if (manager.building) show_spinner();
            else if (manager.brief != null) render(manager.brief);
            else render_failure();
        }

        // A build can start with a brief on the page, at the brief hour or from Preferences.
        // on_build_finished() handles the end of it.
        private void on_build_started() {
            if (manager.building && is_active() && next_brief_label != null) next_brief_label.set_text(next_brief_text());
        }

        private void on_build_finished(bool ok) {
            if (!is_active() || shows_prompt) return;
            // Without a brief on the page it shows the spinner, or the failure.
            if (ok || next_brief_label == null) {
                begin();
                content_view.main_scrolled.get_vadjustment().set_value(0);
                if (manager.brief != null) render(manager.brief);
                else render_failure();
            } else {
                next_brief_label.set_text(next_brief_text());
            }
        }

        private void on_gaps_filled() {
            if (is_active() && !shows_prompt) update_sections(manager.brief);
        }

        // From Preferences, with the page still open behind it.
        private void on_settings_changed() {
            if (!is_active()) return;
            if (window.prefs.daily_brief_enabled == shows_prompt) {
                show();
                return;
            }
            if (shows_prompt || manager.brief == null) return;
            window.update_content_header_now(); // has the weather
            update_sections(manager.brief);
            manager.build_if_due();
            next_brief_label.set_text(next_brief_text());
        }

        // Starts the page afresh, with nothing on it.
        private void begin() {
            context = FetchContext.begin_new(window);
            content_view.hide_all_pages();
            content_view.set_page_width(MAX_WIDTH + 2 * LayoutManager.H_MARGIN);
            // Skips begin_fetch(), so clear any empty-state/error overlay from the previous view.
            if (window.loading_state != null) window.loading_state.hide_error_message();
            content_view.category_sections_container.set_visible(true);
            window.update_content_header_now();
            release_widgets();
            shows_prompt = false;
            context.session.on_close("daily-brief", () => {
                release_story_cards();
                release_widgets();
            });
        }

        private void release_widgets() {
            episode_cards.clear();
            next_brief_label = null;
            markets = null;
            halves = null;
        }

        // Not every page clears these when it opens, which would keep the old cards alive.
        private void release_story_cards() {
            foreach (string url in story_urls) window.view_state.unregister_card_for_url(window.normalize_article_url(url));
            story_urls.clear();
        }

        // ---- Sections ----

        private void render(Paperboy.DailyBrief brief) {
            foreach (var story in brief.stories) story_urls.add(story.lead.url);
            var page = new Gtk.Box(Gtk.Orientation.VERTICAL, SECTION_SPACING);
            page.add_css_class("brief-page");
            page.set_margin_bottom(SECTION_SPACING);
            page.append(build_stories(brief));
            markets = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
            page.append(markets);
            halves = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
            Paperboy.ColumnsLayoutUtils.apply(halves, MIN_HALF_WIDTH, 24);
            page.append(halves);
            update_sections(brief);

            page.append(build_footer());
            content_view.category_sections_container.append(page);
            mark_seen_if_in_use();
        }

        // Shows the sections chosen in Preferences that have something in them.
        private void update_sections(Paperboy.DailyBrief brief) {
            var prefs = window.prefs;
            if (markets.get_first_child() == null && brief.quotes.size > 0) markets.append(build_markets(brief));
            markets.set_visible(prefs.daily_brief_markets && brief.quotes.size > 0);

            episode_cards.clear();
            Gtk.Widget? half;
            while ((half = halves.get_first_child()) != null) halves.remove(half);
            bool show_games = prefs.daily_brief_sports && brief.games.size > 0;
            bool show_episodes = prefs.daily_brief_podcasts && brief.episodes.size > 0;
            // The same number of rows on both sides, so they line up.
            int row_count = int.max(show_games ? game_row_count(brief) : 0, show_episodes ? brief.episodes.size : 0);
            if (show_games) halves.append(build_games(brief, row_count));
            if (show_episodes) halves.append(build_episodes(brief, row_count));
            halves.set_visible(show_games || show_episodes);
            update_play_buttons();
        }

        // `note` sits at the other end of the title's line.
        private static Gtk.Box build_section(string title, string? note = null) {
            var section = new Gtk.Box(Gtk.Orientation.VERTICAL, 16);
            section.set_hexpand(true);

            var line = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 12);
            // Same look as the headings of the other pages' rows (see CategorySection).
            var label = new Gtk.Label("");
            label.set_xalign(0);
            label.set_hexpand(true);
            label.set_ellipsize(Pango.EllipsizeMode.END);
            label.add_css_class("caption");
            label.set_markup("<span size='18000'><b>%s</b></span>".printf(GLib.Markup.escape_text(title.up())));
            line.append(label);
            if (note != null) {
                var note_label = new Gtk.Label(note);
                label.set_valign(Gtk.Align.BASELINE);
                note_label.set_valign(Gtk.Align.BASELINE);
                note_label.add_css_class("dim-label");
                line.append(note_label);
            }
            section.append(line);
            return section;
        }

        private Gtk.Widget build_stories(Paperboy.DailyBrief brief) {
            var section = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
            // Same look as the other pages' first heading (see HeroCarousel).
            var title = new Gtk.Label("");
            title.set_xalign(0);
            title.set_hexpand(true);
            title.add_css_class("caption");
            title.add_css_class("top-stories-title");
            title.set_markup("<span size='26000'><b>%s</b></span>".printf(GLib.Markup.escape_text(_("Top Stories").up())));
            int count = brief.stories.size;
            var note = new Gtk.Label(ngettext("Top story from the last 24 hours", "Top %d stories from the last 24 hours", count).printf(count));
            note.set_ellipsize(Pango.EllipsizeMode.END);
            note.add_css_class("dim-label");
            // On the same line of text, though the sizes differ.
            title.set_valign(Gtk.Align.BASELINE);
            note.set_valign(Gtk.Align.BASELINE);
            var line = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 12);
            line.add_css_class("brief-stories-heading");
            line.append(title);
            line.append(note);
            section.append(line);
            section.append(BriefStoryCard.build_lead(window, brief.stories[0]));
            if (brief.stories.size == 1) return section;

            var rows = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
            rows.add_css_class("card");
            rows.set_margin_top(20);
            rows.set_overflow(Gtk.Overflow.HIDDEN);
            for (int i = 1; i < brief.stories.size; i++) rows.append(BriefStoryCard.build_row(window, brief.stories[i]));
            section.append(rows);
            return section;
        }

        private static Gtk.Widget build_markets(Paperboy.DailyBrief brief) {
            string? note = null;
            var updated = DateUtils.parse_published_datetime(brief.quotes[0].last_updated);
            // TRANSLATORS: when stock prices are from, e.g. "As of Fri 4:00 PM"
            if (updated != null) note = _("As of %s").printf(updated.to_local().format("%a " + DateUtils.clock_time_format()));
            var section = build_section(_("Markets"), note);

            var cards = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
            Paperboy.ColumnsLayoutUtils.apply(cards, MIN_MARKET_WIDTH, CARD_SPACING);
            foreach (var quote in brief.quotes) cards.append(BriefMarketCard.build(quote));
            section.append(cards);
            return section;
        }

        // Equal heights, filling the section.
        private static Gtk.Box build_rows() {
            var rows = new Gtk.Box(Gtk.Orientation.VERTICAL, CARD_SPACING);
            rows.set_homogeneous(true);
            rows.set_vexpand(true);
            return rows;
        }

        // Empty ones, for the shorter side.
        private static void pad_rows(Gtk.Box rows, int missing) {
            for (int i = 0; i < missing; i++) rows.append(new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0));
        }

        // Two to a row, unless there are only two.
        private static int games_per_row(Paperboy.DailyBrief brief) {
            return brief.games.size > 2 ? 2 : 1;
        }

        private static int game_row_count(Paperboy.DailyBrief brief) {
            int per_row = games_per_row(brief);
            return (brief.games.size + per_row - 1) / per_row;
        }

        private static Gtk.Widget build_games(Paperboy.DailyBrief brief, int row_count) {
            var section = build_section(_("Sports"));
            var rows = build_rows();
            int per_row = games_per_row(brief);
            Gtk.Box? row = null;
            for (int i = 0; i < brief.games.size; i++) {
                if (i % per_row == 0) {
                    row = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
                    Paperboy.ColumnsLayoutUtils.apply(row, MIN_GAME_WIDTH, CARD_SPACING);
                    rows.append(row);
                }
                var card = new ScoreCard(brief.games[i], true, true).root;
                // Fills its column here, instead of the fixed width it has in scrolling rows.
                card.set_size_request(-1, -1);
                card.set_halign(Gtk.Align.FILL);
                row.append(card);
            }
            pad_rows(rows, row_count - game_row_count(brief));
            section.append(rows);
            return section;
        }

        private Gtk.Widget build_episodes(Paperboy.DailyBrief brief, int row_count) {
            var section = build_section(_("New Episodes"));
            var rows = build_rows();
            foreach (var episode in brief.episodes) {
                var card = new BriefEpisodeCard(window, episode);
                var queue = brief.episodes;
                card.play_button.clicked.connect(() => { toggle_play(episode, queue); });
                episode_cards.add(card);
                rows.append(card.root);
            }
            pad_rows(rows, row_count - brief.episodes.size);
            section.append(rows);
            return section;
        }

        private bool is_current(Paperboy.PodcastEpisode episode) {
            var current = playback.get_current_episode();
            return current != null && current.episode_id == episode.episode_id;
        }

        private void toggle_play(Paperboy.PodcastEpisode episode, Gee.ArrayList<Paperboy.PodcastEpisode> queue) {
            if (is_current(episode)) playback.toggle_play_pause();
            else if (episode.audio_url.length > 0) playback.load_and_play(episode, window.prefs.podcast_playback_speed, queue);
        }

        private void update_play_buttons() {
            foreach (var card in episode_cards) card.update_play_button(is_current(card.episode) && playback.is_playing());
        }

        // ---- End of the page ----

        private Gtk.Widget build_footer() {
            var footer = new Gtk.Box(Gtk.Orientation.VERTICAL, 8);
            footer.add_css_class("brief-footer");

            var check = new Gtk.Image.from_icon_name("io.github.thecalamityjoe87.Paperboy-check-bold-symbolic");
            check.set_pixel_size(20);
            check.set_halign(Gtk.Align.CENTER);
            check.add_css_class("brief-done");
            footer.append(check);

            var title = new Gtk.Label(_("You're all caught up"));
            title.add_css_class("title-2");
            footer.append(title);

            next_brief_label = new Gtk.Label(next_brief_text());
            next_brief_label.set_wrap(true);
            next_brief_label.set_justify(Gtk.Justification.CENTER);
            next_brief_label.add_css_class("dim-label");
            footer.append(next_brief_label);

            var buttons = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 12);
            buttons.set_halign(Gtk.Align.CENTER);
            buttons.set_margin_top(12);

            var front_page_button = new Gtk.Button.with_label(_("Go to Front Page"));
            front_page_button.add_css_class("pill");
            front_page_button.add_css_class("suggested-action");
            front_page_button.clicked.connect(() => {
                if (window.sidebar_manager != null) window.sidebar_manager.handle_item_activation("frontpage", _("Front Page"));
            });
            buttons.append(front_page_button);

            var customize_button = new Gtk.Button.with_label(_("Customize"));
            customize_button.add_css_class("pill");
            customize_button.clicked.connect(() => { PrefsDialog.show_preferences_dialog(window, false, false, false, false, true); });
            buttons.append(customize_button);
            footer.append(buttons);
            return footer;
        }

        private string next_brief_text() {
            if (manager.building) return _("A new brief is on its way.");
            if (manager.needs_build()) return _("Couldn't get a newer brief. Paperboy will try again.");

            var now = new GLib.DateTime.now_local();
            var next = DailyBriefManager.next_hour(now, window.prefs.daily_brief_hour);
            string time = next.format(DateUtils.clock_time_format());
            // TRANSLATORS: %s is a time of day, e.g. "7:00 AM"
            if (manager.is_manual()) return _("Open this page after %s for your next brief.").printf(time);
            // TRANSLATORS: %s is a time of day, e.g. "7:00 AM"
            if (next.get_day_of_month() == now.get_day_of_month()) return _("Your next brief will be ready today at %s.").printf(time);
            // TRANSLATORS: %s is a time of day, e.g. "7:00 AM"
            return _("Your next brief will be ready tomorrow at %s.").printf(time);
        }

        // ---- Without a brief ----

        private void show_spinner() {
            content_view.category_sections_container.set_visible(false);
            content_view.loading_label.set_text(_("Putting your brief together..."));
            content_view.loading_container.set_visible(true);
            context.session.on_close("loading-spinner", () => {
                if (window != null && window.loading_state != null) window.loading_state.close_spinner();
            });
        }

        private void render_failure() {
            var status = new Adw.StatusPage();
            status.set_icon_name("network-offline-symbolic");
            status.set_title(_("Couldn't Load Your Brief"));
            status.set_description(_("Check your internet connection and try again."));
            status.set_vexpand(true);
            var button = new Gtk.Button.with_label(_("Try Again"));
            button.add_css_class("pill");
            button.add_css_class("suggested-action");
            button.set_halign(Gtk.Align.CENTER);
            button.clicked.connect(() => { show(); });
            status.set_child(button);
            content_view.category_sections_container.append(status);
        }
    }
}
