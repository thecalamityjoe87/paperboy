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
using GLib;

/**
 * The Daily Brief's stories: the first as a large card with its picture beside it,
 * the rest as rows. Both name the other outlets with the story, whose articles are
 * a click away.
 *
 * All static, so the click handlers don't keep the widgets alive.
 */
public class BriefStoryCard : GLib.Object {
    private const int LEAD_MIN_COLUMN = 300;
    private const int LEAD_HEIGHT = 430;
    // Enough for the widest the column gets (see DailyBriefPage.MAX_WIDTH).
    private const int LEAD_PICTURE_WIDTH = 600;
    private const int THUMB_WIDTH = 168;
    private const int THUMB_HEIGHT = 116;
    private const int OUTLETS_NAMED = 3;

    public static Gtk.Widget build_lead(NewsWindow window, Paperboy.TopStory story) {
        var card = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        card.add_css_class("card");
        card.add_css_class("hero-card");
        card.add_css_class("brief-lead");
        card.set_overflow(Gtk.Overflow.HIDDEN);
        Paperboy.ColumnsLayoutUtils.apply(card, LEAD_MIN_COLUMN, 0);

        bool has_picture = story.lead.image_url != null;
        var text = build_text(window, card, story, true, !has_picture);
        // As in HeroCard.
        text.set_margin_start(20);
        text.set_margin_end(16);
        text.set_margin_top(20);
        text.set_margin_bottom(16);
        card.append(text);

        if (has_picture) {
            var picture = build_picture();
            picture.set_size_request(-1, LEAD_HEIGHT);
            window.image_manager.load_image_async(picture, story.lead.image_url, LEAD_PICTURE_WIDTH, LEAD_HEIGHT);
            var overlay = new Gtk.Overlay();
            overlay.set_child(picture);
            overlay.add_overlay(build_badge(window, story.lead));
            // Sized as in HeroCard.
            var hover_actions = CardBuilder.build_hover_actions(card, window);
            hover_actions.set_margin_top(10);
            hover_actions.set_margin_end(10);
            style_hover_buttons(card, 22, "hero-card-hover-action-btn");
            overlay.add_overlay(hover_actions);
            card.append(overlay);
        }
        wire(window, card, story.lead, true);
        return card;
    }

    public static Gtk.Widget build_row(NewsWindow window, Paperboy.TopStory story) {
        var row = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 20);
        row.add_css_class("brief-story-row");

        if (story.lead.image_url != null) {
            var frame = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
            frame.add_css_class("brief-thumb");
            frame.set_overflow(Gtk.Overflow.HIDDEN);
            frame.set_valign(Gtk.Align.START);
            Paperboy.FixedSizeLayoutUtils.apply(frame, THUMB_WIDTH, THUMB_HEIGHT);
            var picture = build_picture();
            window.image_manager.load_image_async(picture, story.lead.image_url, THUMB_WIDTH, THUMB_HEIGHT);
            var overlay = new Gtk.Overlay();
            overlay.set_child(picture);
            // Small and to the left, as in HistoryCard.
            var hover_actions = CardBuilder.build_hover_actions(row, window);
            hover_actions.set_halign(Gtk.Align.START);
            hover_actions.set_margin_end(0);
            hover_actions.set_margin_start(8);
            hover_actions.add_css_class("compact");
            style_hover_buttons(row, 16);
            overlay.add_overlay(hover_actions);
            frame.append(overlay);
            row.append(frame);
        }
        row.append(build_text(window, row, story, false, true));
        wire(window, row, story.lead, false);
        return row;
    }

    private static void wire(NewsWindow window, Gtk.Box card, Paperboy.StoryArticle article, bool is_hero) {
        if (window.article_manager == null) return;
        window.article_manager.wire_brief_story(card, article.title, article.url, article.image_url, source_label(article), article.published, is_hero);
    }

    private static void style_hover_buttons(Gtk.Widget card, int icon_size, string? css_class = null) {
        foreach (string key in new string[] { "quick-reader-btn", "quick-pane-btn" }) {
            var button = card.get_data<Gtk.Button>(key);
            if (css_class != null) button.add_css_class(css_class);
            var icon = button.get_child() as Gtk.Image;
            if (icon != null) icon.set_pixel_size(icon_size);
        }
    }

    private static Gtk.Picture build_picture() {
        var picture = new Gtk.Picture();
        picture.set_content_fit(Gtk.ContentFit.COVER);
        picture.set_can_shrink(true);
        return picture;
    }

    // Laid out and styled like the other views' cards: HeroCard for the lead, HistoryCard for the rows.
    private static Gtk.Widget build_text(NewsWindow window, Gtk.Widget card, Paperboy.TopStory story, bool is_lead, bool with_badge) {
        string time_class = is_lead ? "hero-card-time" : "article-card-time";
        var text = new Gtk.Box(Gtk.Orientation.VERTICAL, is_lead ? 14 : 4);
        text.set_hexpand(true);

        text.append(build_headline(story.lead.title, is_lead ? "hero-title" : "article-card-title", is_lead ? 4 : 2));

        if (story.lead.summary != null) {
            var snippet = new Gtk.Label(story.lead.summary);
            snippet.set_xalign(0);
            snippet.set_wrap(true);
            snippet.set_wrap_mode(Pango.WrapMode.WORD_CHAR);
            snippet.set_ellipsize(Pango.EllipsizeMode.END);
            snippet.set_lines(is_lead ? 4 : 2);
            snippet.add_css_class("hero-snippet");
            text.append(snippet);
        }

        var footer = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
        footer.set_vexpand(true);
        footer.set_valign(Gtk.Align.END);
        var time = new Gtk.Label(null);
        CardBuilder.set_card_time(card, time, DateUtils.time_ago(story.lead.published), story.lead.url);
        time.add_css_class(time_class);
        time.set_xalign(0);
        footer.append(time);
        if (story.articles.size > 1) {
            var coverage = build_coverage_button(window, story, time_class);
            coverage.set_hexpand(true);
            var divider = new Gtk.Separator(Gtk.Orientation.VERTICAL);
            divider.set_valign(Gtk.Align.CENTER);
            divider.add_css_class("brief-time-divider");
            footer.append(divider);
            footer.append(coverage);
        } else {
            time.set_hexpand(true);
            time.set_ellipsize(Pango.EllipsizeMode.END);
        }
        // ViewStateManager puts the "Read" badge here, as on the other cards.
        var viewed_slot = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
        viewed_slot.set_valign(Gtk.Align.CENTER);
        card.set_data("article-viewed-badge-slot", viewed_slot);
        footer.append(viewed_slot);
        if (with_badge) {
            // Styled to sit on a picture, so undo that here, as History does.
            var badge = build_badge(window, story.lead);
            badge.set_margin_bottom(0);
            badge.set_margin_end(0);
            badge.set_valign(Gtk.Align.CENTER);
            badge.set_halign(Gtk.Align.CENTER);
            footer.append(badge);
        }
        text.append(footer);
        return text;
    }

    public static Gtk.Label build_headline(string title, string css_class, int lines) {
        var label = new Gtk.Label(title);
        label.set_xalign(0);
        label.set_wrap(true);
        label.set_wrap_mode(Pango.WrapMode.WORD_CHAR);
        label.set_ellipsize(Pango.EllipsizeMode.END);
        label.set_lines(lines);
        label.add_css_class(css_class);
        return label;
    }

    private static Gtk.Widget build_badge(NewsWindow window, Paperboy.StoryArticle article) {
        return window.build_source_badge_dynamic(source_label(article), article.url, null);
    }

    // With a logo, which only the built-in outlets have otherwise.
    private static string source_label(Paperboy.StoryArticle article) {
        bool has_logo = BuiltinSources.from_name(article.outlet) != NewsSource.UNKNOWN;
        // Not looked up yet, so the address says nothing about the outlet.
        if (has_logo || GoogleNewsUrlResolver.is_google_news_url(article.url)) return article.outlet;
        return SourceLabel.encode(article.outlet, SourceMetadata.pick_logo_url(null, article.url, null));
    }

    // Lists the other outlets' articles.
    private static Gtk.Widget build_coverage_button(NewsWindow window, Paperboy.TopStory story, string text_class) {
        string[] names = {};
        int unnamed = 0;
        var items = new MenuBuilder();
        foreach (var article in story.articles) {
            if (article == story.lead) continue;
            if (names.length < OUTLETS_NAMED) names += article.outlet;
            else unnamed++;
            items.add_custom(build_coverage_text(article), () => { open(window, article); });
        }
        string outlets = string.joinv(", ", names);
        // TRANSLATORS: outlets that also have a story, after the ones named: "BBC, NPR, CNN and 2 more"
        if (unnamed > 0) outlets = ngettext("%s and %d more", "%s and %d more", unnamed).printf(outlets, unnamed);

        // TRANSLATORS: %s is a list of news outlets
        var label = new Gtk.Label(_("Also covered by %s").printf(outlets));
        label.set_ellipsize(Pango.EllipsizeMode.END);
        label.set_xalign(0);
        label.add_css_class(text_class);

        var button = new Gtk.MenuButton();
        button.set_child(label);
        button.set_always_show_arrow(true);
        // Opens like a drop-down: no arrow, and lined up with the start of the text.
        var popover = items.build();
        popover.set_has_arrow(false);
        popover.set_halign(Gtk.Align.START);
        popover.set_offset(0, 4);
        button.set_popover(popover);
        button.add_css_class("flat");
        button.add_css_class("brief-coverage");
        button.set_halign(Gtk.Align.START);
        return button;
    }

    // The outlet with its headline below.
    private static Gtk.Widget build_coverage_text(Paperboy.StoryArticle article) {
        var text = new Gtk.Box(Gtk.Orientation.VERTICAL, 3);
        // As above the titles of the app's cards, so it's clear where each item starts.
        text.append(CardBuilder.build_category_label(article.outlet));
        var title = new Gtk.Label(article.title);
        title.set_xalign(0);
        title.set_wrap(true);
        title.set_wrap_mode(Pango.WrapMode.WORD_CHAR);
        title.set_max_width_chars(44);
        text.append(title);
        text.add_css_class("brief-coverage-text");
        return text;
    }

    private static void open(NewsWindow window, Paperboy.StoryArticle article) {
        if (window.article_manager == null) return;
        window.article_manager.open_article_in_app_if_online(article.url, null, source_label(article), article.title, article.image_url, article.published);
    }
}
