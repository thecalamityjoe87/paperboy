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
 * A new podcast episode in the Daily Brief. Clicking it opens its show; the
 * button plays it (see DailyBriefPage, which keeps the button up to date).
 */
public class BriefEpisodeCard : GLib.Object {
    // Fills the height of the ScoreCard rows beside it without making them any taller.
    private const int COVER_SIZE = 80;

    public Gtk.Widget root { get; private set; }
    public Gtk.Button play_button { get; private set; }
    public Paperboy.PodcastEpisode episode { get; private set; }

    public BriefEpisodeCard(NewsWindow window, Paperboy.PodcastEpisode episode) {
        this.episode = episode;
        play_button = new Gtk.Button();
        play_button.set_valign(Gtk.Align.CENTER);
        play_button.add_css_class("flat");
        play_button.add_css_class("circular");
        root = build(window, episode, play_button);
    }

    // Static, so its click handlers don't keep the card alive.
    private static Gtk.Widget build(NewsWindow window, Paperboy.PodcastEpisode episode, Gtk.Button play_button) {
        var card = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 14);
        card.add_css_class("card");
        card.add_css_class("brief-episode");
        // Centered together, so the text stays level with the cover's top in a taller row.
        var content = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 14);
        content.set_valign(Gtk.Align.CENTER);
        card.append(content);

        if (episode.image_url != null && episode.image_url.length > 0) {
            var frame = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
            frame.add_css_class("brief-thumb");
            frame.set_overflow(Gtk.Overflow.HIDDEN);
            frame.set_valign(Gtk.Align.START);
            Paperboy.FixedSizeLayoutUtils.apply(frame, COVER_SIZE, COVER_SIZE);
            var cover = new Gtk.Picture();
            cover.set_content_fit(Gtk.ContentFit.COVER);
            cover.set_can_shrink(true);
            window.image_manager.load_image_async(cover, episode.image_url, COVER_SIZE, COVER_SIZE);
            frame.append(cover);
            content.append(frame);
        }

        var text = new Gtk.Box(Gtk.Orientation.VERTICAL, 3);
        text.set_hexpand(true);
        text.set_valign(Gtk.Align.START);
        text.add_css_class("brief-episode-text");
        string details = episode.show_title;
        int minutes = (int) ((episode.duration_seconds + 30) / 60);
        // TRANSLATORS: a podcast's name and an episode's length, e.g. "Up First · 27 min"
        if (minutes > 0) details = ngettext("%s · %d min", "%s · %d min", minutes).printf(details, minutes);
        var show = new Gtk.Label(details);
        show.set_xalign(0);
        show.set_ellipsize(Pango.EllipsizeMode.END);
        show.add_css_class("article-card-time");
        text.append(show);

        text.append(BriefStoryCard.build_headline(episode.title, "article-card-title", 3));
        int64 feed_id = episode.feed_id;
        content.append(text);
        card.append(play_button);

        var click = new Gtk.GestureClick();
        click.set_button(Gdk.BUTTON_PRIMARY);
        click.released.connect(() => { open_show(window, feed_id); });
        card.add_controller(click);
        return card;
    }

    private static void open_show(NewsWindow window, int64 feed_id) {
        if (window.sidebar_manager != null) window.sidebar_manager.handle_item_activation("podcastshow:" + feed_id.to_string(), "");
    }

    public void update_play_button(bool is_playing) {
        play_button.set_icon_name(is_playing ? "media-playback-pause-symbolic" : "media-playback-start-symbolic");
        play_button.set_tooltip_text(is_playing ? _("Pause") : _("Play"));
    }
}
