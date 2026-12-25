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

// Back and Forward by swiping the page area: two fingers anywhere on a touchpad,
// or a drag in from the edge of a touchscreen (so drags on cards and rows still
// work). The pages stack: Back slides this one off the one before, Forward slides
// the next one in over it. The page you're going to is a picture of it as you
// left it, since the page itself is only rebuilt once you let go. After a completed swipe the picture stays up until
// NavigationManager has the real page back at your spot, then release() swaps it.
public class PageSwipeArea : Gtk.Widget, Adw.Swipeable {
    // How far in from the edge a touchscreen drag has to start.
    private const int EDGE_DRAG_WIDTH = 32;
    // The page underneath is dimmed this much while covered, and the page on top
    // casts a shadow this wide and dark.
    private const double DIM_ALPHA = 0.12;
    private const float SHADOW_WIDTH = 16;
    private const float SHADOW_ALPHA = 0.12f;

    public Gtk.Widget page { get; private set; }
    // A plain page: the window's background, for a page with no picture to slide in.
    private Gtk.Widget backdrop;
    public weak Managers.NavigationManager? navigation = null;

    private Adw.SwipeTracker tracker;
    // -1 is the page Back leads to, 0 this one, 1 the page Forward leads to.
    private double progress = 0;
    private double[] snap_points = { 0 };
    private Gdk.Paintable? target_image = null;
    // After a completed swipe: the picture covers the page while it's rebuilt.
    private bool holding = false;
    private Adw.SpringAnimation? animation = null;
    // A cover fading in over a frozen picture of the page it replaces.
    private Gdk.Paintable? cover_from = null;
    private double cover_alpha = 1;
    private Adw.TimedAnimation? cover_fade = null;
    // Where the pointer or finger last was, to leave swipes over sideways rows alone.
    private double pointer_x = -1;
    private double pointer_y = -1;

    public PageSwipeArea(Gtk.Widget page) {
        this.page = page;
        set_layout_manager(new Gtk.BinLayout());
        set_overflow(Gtk.Overflow.HIDDEN);
        backdrop = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
        backdrop.add_css_class("background");
        backdrop.set_can_target(false);
        backdrop.set_parent(this);
        page.set_parent(this);
        // Its own background (the window's color), so a page sliding over another
        // isn't see-through between the cards.
        page.add_css_class("background");

        tracker = new Adw.SwipeTracker(this);
        tracker.set_orientation(Gtk.Orientation.HORIZONTAL);
        tracker.set_allow_mouse_drag(false);
        tracker.set_allow_long_swipes(false);
        tracker.set_reversed(get_direction() == Gtk.TextDirection.RTL);
        direction_changed.connect(() => { tracker.set_reversed(get_direction() == Gtk.TextDirection.RTL); });

        // Capture phase, and never claiming anything: these only watch.
        var motion = new Gtk.EventControllerMotion();
        motion.set_propagation_phase(Gtk.PropagationPhase.CAPTURE);
        motion.motion.connect((x, y) => { pointer_x = x; pointer_y = y; });
        motion.leave.connect(() => { pointer_x = -1; pointer_y = -1; });
        add_controller(motion);
        var touch = new Gtk.GestureDrag();
        touch.set_touch_only(true);
        touch.set_propagation_phase(Gtk.PropagationPhase.CAPTURE);
        touch.drag_begin.connect((x, y) => { pointer_x = x; pointer_y = y; });
        add_controller(touch);

        tracker.prepare.connect(on_prepare);
        tracker.begin_swipe.connect(() => {
            if (animation != null) animation.pause();
        });
        tracker.update_swipe.connect((value) => {
            progress = value;
            queue_draw();
        });
        tracker.end_swipe.connect(on_end_swipe);
    }

    protected override void dispose() {
        if (page != null) {
            page.unparent();
            page = null;
        }
        if (backdrop != null) {
            backdrop.unparent();
            backdrop = null;
        }
        base.dispose();
    }

    public bool covered {
        get { return holding; }
    }

    // Covers the page with a picture, frozen, until release(): for a page that's
    // about to change, so the frames in between don't show. With `from` and
    // `fade_ms`, the picture fades in over `from` (both frozen). Input still goes
    // to the page underneath. A finished swipe's own picture is left as it is.
    public void cover(Gdk.Paintable image, Gdk.Paintable? from = null, uint fade_ms = 0) {
        if (holding || progress != 0) return;
        target_image = image;
        holding = true;
        cover_alpha = 1;
        if (from != null && fade_ms > 0) {
            cover_from = from;
            cover_alpha = 0;
            var target = new Adw.CallbackAnimationTarget((value) => {
                cover_alpha = value;
                queue_draw();
            });
            cover_fade = new Adw.TimedAnimation(this, 0, 1, fade_ms, target);
            cover_fade.set_easing(Adw.Easing.EASE_OUT_CUBIC);
            cover_fade.done.connect(() => {
                cover_from = null;
                cover_fade = null;
            });
            cover_fade.play();
        }
        queue_draw();
    }

    // The real page is back in place: stop covering it.
    public void release() {
        if (!holding) return;
        holding = false;
        target_image = null;
        if (cover_fade != null) cover_fade.skip();
        cover_from = null;
        cover_alpha = 1;
        queue_draw();
    }

    // Which way can go, and the picture of where it leads, decided as the swipe starts.
    private void on_prepare(Adw.NavigationDirection direction) {
        int step = direction == Adw.NavigationDirection.BACK ? -1 : 1;
        if (holding || navigation == null || over_sideways_row() || !navigation.can_swipe(step)) {
            snap_points = { 0 };
            target_image = null;
            return;
        }
        snap_points = step < 0 ? new double[] { -1, 0 } : new double[] { 0, 1 };
        target_image = navigation.image_for(step);
    }

    private void on_end_swipe(double velocity, double to) {
        var target = new Adw.CallbackAnimationTarget((value) => {
            progress = value;
            queue_draw();
        });
        // The same spring Adw.NavigationView uses for its own back swipe.
        animation = new Adw.SpringAnimation(this, progress, to, new Adw.SpringParams(1, 1, 1000), target);
        animation.set_initial_velocity(velocity);
        animation.set_clamp(true);
        animation.done.connect(() => {
            animation = null;
            progress = 0;
            if (to == 0) {
                target_image = null;
                queue_draw();
                return;
            }
            holding = true;
            queue_draw();
            if (navigation != null) navigation.go_from_swipe(to < 0 ? -1 : 1);
            else release();
        });
        animation.play();
    }

    // A row that scrolls sideways under the pointer keeps the swipe, even pushed
    // past its end (GTK passes that overscroll on, which would otherwise flip pages).
    private bool over_sideways_row() {
        if (pointer_x < 0 || pointer_y < 0) return false;
        Gtk.Widget? widget = pick(pointer_x, pointer_y, Gtk.PickFlags.DEFAULT);
        for (; widget != null && widget != this; widget = widget.get_parent()) {
            var scroller = widget as Gtk.ScrolledWindow;
            if (scroller == null) continue;
            // The page's own scroller isn't a row, even if the page is a little too wide for it.
            if (navigation != null && navigation.is_page_scroller(scroller)) continue;
            var h = scroller.get_hadjustment();
            if (h != null && h.get_upper() - h.get_lower() > h.get_page_size() + 0.5) return true;
        }
        return false;
    }

    protected override void snapshot(Gtk.Snapshot snapshot) {
        int width = get_width();
        int height = get_height();
        if (holding) {
            if (cover_from != null) cover_from.snapshot(snapshot, width, height);
            else snapshot_child(page, snapshot);
            snapshot.push_opacity(cover_alpha);
            draw_target(snapshot, width, height);
            snapshot.pop();
            return;
        }
        if (progress == 0) {
            snapshot_child(page, snapshot);
            return;
        }

        // Pages stack like cards: going Back, this page slides off and uncovers the
        // one before, which stays put underneath; going Forward, the next page slides
        // in over this one. The page underneath is dimmed a little until uncovered.
        bool rtl = get_direction() == Gtk.TextDirection.RTL;
        bool back = progress < 0;
        double amount = progress.abs();
        // How far the top page has moved off, toward the right (the left in RTL).
        float shift = (float) ((back ? amount : 1 - amount) * width) * (rtl ? -1 : 1);

        // Underneath.
        if (back) draw_target(snapshot, width, height);
        else snapshot_child(page, snapshot);
        double dim = DIM_ALPHA * (back ? 1 - amount : amount);
        snapshot.append_color({ 0, 0, 0, (float) dim }, Graphene.Rect().init(0, 0, width, height));

        // On top, with a soft shadow off its leading edge.
        snapshot.save();
        snapshot.translate(Graphene.Point() { x = shift, y = 0 });
        float edge = rtl ? width : 0;
        float shadow_end = rtl ? width + SHADOW_WIDTH : -SHADOW_WIDTH;
        Gsk.ColorStop[] stops = {
            Gsk.ColorStop() { offset = 0, color = { 0, 0, 0, SHADOW_ALPHA } },
            Gsk.ColorStop() { offset = 1, color = { 0, 0, 0, 0 } }
        };
        snapshot.append_linear_gradient(Graphene.Rect().init(float.min(edge, shadow_end), 0, SHADOW_WIDTH, height),
                                        Graphene.Point() { x = edge, y = 0 }, Graphene.Point() { x = shadow_end, y = 0 }, stops);
        if (back) snapshot_child(page, snapshot);
        else draw_target(snapshot, width, height);
        snapshot.restore();
    }

    // The page being gone to: its picture, or a plain page if it has none, never
    // nothing (that would show this page through it).
    private void draw_target(Gtk.Snapshot snapshot, int width, int height) {
        if (target_image != null) target_image.snapshot(snapshot, width, height);
        else snapshot_child(backdrop, snapshot);
    }

    // Adw.Swipeable

    public double get_cancel_progress() {
        return 0;
    }

    public double get_distance() {
        return get_width();
    }

    public double get_progress() {
        return progress;
    }

    public double[] get_snap_points() {
        return snap_points;
    }

    public Gdk.Rectangle get_swipe_area(Adw.NavigationDirection navigation_direction, bool is_drag) {
        int width = get_width();
        int height = get_height();
        if (!is_drag) return Gdk.Rectangle() { x = 0, y = 0, width = width, height = height };
        // A touchscreen drag starts at the edge the page it leads to comes in from.
        bool from_left = (navigation_direction == Adw.NavigationDirection.BACK) != (get_direction() == Gtk.TextDirection.RTL);
        int strip = int.min(EDGE_DRAG_WIDTH, width);
        return Gdk.Rectangle() { x = from_left ? 0 : width - strip, y = 0, width = strip, height = height };
    }
}
