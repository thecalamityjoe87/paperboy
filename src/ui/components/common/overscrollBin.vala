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

// A rubber band at the ends of a scrolled area, set as its child around the
// real content:
// - Two fingers on a touchpad pulling past an end: the content follows them,
//   harder to pull the further it goes, and springs back when they lift.
// - A fling (touchpad or touchscreen) coasting into an end: the content carries
//   on past it as far as the speed takes it, then settles back, once, with no wobble.
// - A mouse wheel pushing at an end: a small nudge.
// Only your own scrolling does this, never the area being moved for you (a page
// change, content cleared): see forget_input(). The content is moved with a
// transform, so its layout isn't redone every frame and clicks land where they look.
public class OverscrollBin : Gtk.Widget {
    // How readily the pull follows your fingers at first (1 = exactly), and the
    // fraction of the area's size it can never pass.
    private const double PULL_RESISTANCE = 0.55;
    private const double PULL_LIMIT = 0.3;
    // A critically damped spring: back in one quick, smooth movement, no bouncing about.
    private const double SPRING_STIFFNESS = 500;
    // A fling slower than this (px/s) just stops at the end.
    private const double MIN_FLING_SPEED = 150;
    private const double MAX_FLING_SPEED = 2500;
    // A mouse wheel push at an end, as if a gentle fling.
    private const double WHEEL_NUDGE_SPEED = 500;
    // How long a scroll keeps coasting after your last input.
    private const int64 COAST_US = 1500000;

    private Gtk.Widget child;
    private Gtk.Orientation orientation;
    private weak Gtk.ScrolledWindow scroller;
    private Gtk.Adjustment adjustment;

    // Where the content is drawn, along the axis: positive past the start, negative past the end.
    private double offset = 0;
    // How far your fingers have pulled past the end; offset is this with resistance.
    private double pull = 0;
    private Adw.SpringAnimation? spring = null;

    private bool fingers_down = false;
    private int64 last_input_us = 0;
    private bool last_input_coasts = false;
    private double last_value = 0;
    private int64 last_value_us = 0;
    private double speed = 0;
    private bool was_at_start = true;
    private bool was_at_end = false;

    public OverscrollBin(Gtk.ScrolledWindow scroller, Gtk.Widget child, Gtk.Orientation orientation) {
        this.child = child;
        this.orientation = orientation;
        this.scroller = scroller;
        child.set_parent(this);
        scroller.set_child(this);

        adjustment = orientation == Gtk.Orientation.VERTICAL ? scroller.get_vadjustment() : scroller.get_hadjustment();
        last_value = adjustment.get_value();
        was_at_start = at_start();
        was_at_end = at_end();
        adjustment.value_changed.connect(on_value_changed);

        var scroll = new Gtk.EventControllerScroll(orientation == Gtk.Orientation.VERTICAL
            ? Gtk.EventControllerScrollFlags.VERTICAL : Gtk.EventControllerScrollFlags.HORIZONTAL);
        // Ahead of the scrolled window's own handling, so a pull isn't also a scroll.
        scroll.set_propagation_phase(Gtk.PropagationPhase.CAPTURE);
        scroll.scroll_begin.connect(() => {
            if (is_touchpad(scroll)) fingers_down = true;
        });
        scroll.scroll.connect((dx, dy) => on_scroll(scroll, orientation == Gtk.Orientation.VERTICAL ? dy : dx));
        scroll.scroll_end.connect(() => {
            fingers_down = false;
            if (pull != 0) settle(0);
        });
        scroller.add_controller(scroll);

        // A touchscreen drag (or the scrollbar) is you scrolling too. Watches only.
        var drag = new Gtk.GestureDrag();
        drag.set_propagation_phase(Gtk.PropagationPhase.CAPTURE);
        drag.drag_begin.connect(() => { note_input(true); });
        drag.drag_update.connect(() => { note_input(true); });
        scroller.add_controller(drag);
    }

    protected override void dispose() {
        if (spring != null) {
            spring.pause();
            spring = null;
        }
        if (child != null) {
            child.unparent();
            child = null;
        }
        base.dispose();
    }

    // The area is about to be moved for you: whatever you were scrolling is over,
    // and the content goes straight back in place.
    public void forget_input() {
        last_input_us = 0;
        fingers_down = false;
        pull = 0;
        if (spring != null) spring.pause();
        spring = null;
        set_offset(0);
    }

    protected override void measure(Gtk.Orientation o, int for_size, out int minimum, out int natural, out int minimum_baseline, out int natural_baseline) {
        child.measure(o, for_size, out minimum, out natural, out minimum_baseline, out natural_baseline);
    }

    protected override void size_allocate(int width, int height, int baseline) {
        Gsk.Transform? transform = null;
        if (offset != 0) {
            float shift = (float) Math.round(offset);
            var point = orientation == Gtk.Orientation.VERTICAL ? Graphene.Point() { x = 0, y = shift } : Graphene.Point() { x = shift, y = 0 };
            transform = new Gsk.Transform().translate(point);
        }
        child.allocate(width, height, baseline, transform);
    }

    private void set_offset(double value) {
        if (value == offset) return;
        offset = value;
        // Only the transform changes, so GTK doesn't lay the content out again.
        queue_allocate();
    }

    private bool at_start() {
        return adjustment.get_value() <= adjustment.get_lower() + 0.5;
    }

    private bool at_end() {
        return adjustment.get_value() >= adjustment.get_upper() - adjustment.get_page_size() - 0.5;
    }

    private bool can_scroll() {
        return adjustment.get_upper() - adjustment.get_lower() > adjustment.get_page_size() + 0.5;
    }

    private double size_along() {
        double size = orientation == Gtk.Orientation.VERTICAL ? scroller.get_height() : scroller.get_width();
        return double.max(size, 1);
    }

    private static bool is_touchpad(Gtk.EventControllerScroll scroll) {
        var device = scroll.get_current_event_device();
        return device != null && device.get_source() == Gdk.InputSource.TOUCHPAD;
    }

    private void note_input(bool coasts) {
        last_input_us = GLib.get_monotonic_time();
        last_input_coasts = coasts;
    }

    // Finger distance past the end to drawn distance: follows at first, then
    // gives less and less, never reaching PULL_LIMIT of the area's size.
    private double resisted(double distance) {
        double size = size_along() * PULL_LIMIT;
        double magnitude = (1 - 1 / (distance.abs() * PULL_RESISTANCE / size + 1)) * size;
        return distance < 0 ? -magnitude : magnitude;
    }

    // The finger distance that draws `drawn`, for taking hold of a bounce in motion.
    private double unresisted(double drawn) {
        double size = size_along() * PULL_LIMIT;
        double ratio = double.min(drawn.abs() / size, 0.95);
        double magnitude = size / PULL_RESISTANCE * (1 / (1 - ratio) - 1);
        return drawn < 0 ? -magnitude : magnitude;
    }

    private bool on_scroll(Gtk.EventControllerScroll scroll, double delta) {
        bool touchpad = is_touchpad(scroll);
        note_input(touchpad);
        if (delta == 0 || !can_scroll()) return false;
        // Scrolling toward the start is a negative delta; past it the content moves forward.
        bool into_start = delta < 0 && at_start();
        bool into_end = delta > 0 && at_end();

        if (!touchpad) {
            if ((into_start || into_end) && spring == null) fling(into_start ? WHEEL_NUDGE_SPEED : -WHEEL_NUDGE_SPEED);
            return false;
        }

        if (pull == 0) {
            if (!into_start && !into_end) return false;
            // Taking hold of a bounce still in motion carries on from where it is.
            if (spring != null) {
                spring.pause();
                spring = null;
                pull = unresisted(offset);
            }
        }
        double before = pull;
        pull -= delta;
        // Pushed back past where it rests: the pull is over, scrolling takes over.
        if (before != 0 && (pull > 0) != (before > 0)) pull = 0;
        set_offset(resisted(pull));
        return true;
    }

    // Arriving at an end under its own speed (a fling coasting) carries on past it.
    private void on_value_changed() {
        int64 now = GLib.get_monotonic_time();
        double value = adjustment.get_value();
        double dt = (now - last_value_us) / 1000000.0;
        if (last_value_us != 0 && dt > 0 && dt < 0.1) {
            // Smoothed, as frames come unevenly.
            speed = 0.6 * ((value - last_value) / dt) + 0.4 * speed;
        } else {
            speed = 0;
        }
        last_value = value;
        last_value_us = now;

        bool start = at_start();
        bool end = at_end();
        bool arrived = (start && !was_at_start) || (end && !was_at_end);
        was_at_start = start;
        was_at_end = end;
        if (!arrived || fingers_down || pull != 0 || !can_scroll()) return;
        // Yours, still coasting from a fling: not the area moved for you.
        if (!last_input_coasts || now - last_input_us >= COAST_US) return;
        double toward = double.min(speed.abs(), MAX_FLING_SPEED);
        if (toward < MIN_FLING_SPEED) return;
        fling(start ? toward : -toward);
    }

    // Out past the end at `velocity` (px/s, positive past the start), and back.
    private void fling(double velocity) {
        start_spring(offset, velocity);
    }

    // Back from wherever it is, at rest.
    private void settle(double velocity) {
        pull = 0;
        start_spring(offset, velocity);
    }

    private void start_spring(double from, double velocity) {
        if (spring != null) spring.pause();
        var target = new Adw.CallbackAnimationTarget((value) => { set_offset(value); });
        spring = new Adw.SpringAnimation(this, from, 0, new Adw.SpringParams(1.0, 1.0, SPRING_STIFFNESS), target);
        spring.set_initial_velocity(velocity);
        unowned Adw.SpringAnimation running = spring;
        spring.done.connect(() => {
            if (spring == running) spring = null;
            set_offset(0);
        });
        spring.play();
    }
}
