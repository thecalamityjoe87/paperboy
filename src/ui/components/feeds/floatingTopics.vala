/*
 * Copyright (C) 2026  Isaac Joseph <calamityjoe87@gmail.com>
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

/**
 * Topics to search for, in the Discover Feeds dialog: little cards drifting
 * about as if in water, sliding over each other. The one being pointed at rises
 * to the top and holds still, so it can be clicked, and the others make way for it.
 */
public class FloatingTopics : Gtk.Widget {
    // Subjects Paperboy has no category for. These are search terms, so they aren't
    // translated. Each has a picture in data/images/topics and feeds in
    // data/feeds/catalog.json.
    public const string[] TOPICS = {
        "gaming", "photography", "food", "travel", "music", "movies", "books", "design", "fashion",
        "cooking", "gardening", "cars", "space", "history", "climate", "ai", "programming",
        "cybersecurity", "linux", "crypto", "parenting", "pets", "architecture", "startups", "diy"
    };
    private const int COLORS = 10;
    private const int HEIGHT = 380;
    private const int CARD_WIDTH = 110;
    private const int CARD_HEIGHT = 83;
    // Room for each box, in square pixels. Narrow windows show fewer of them.
    private const int AREA_PER_BOX = 11800;

    // The current: whirls side by side across the width, each set fading in and out.
    private const int[] WHIRLS = { 2, 3, 5 };
    private const double CURRENT_SPEED = 14;
    private const double WANDER_SPEED = 5;
    // How quickly a box takes on the speed of the water around it, per second.
    private const double DRAG = 1.6;
    private const double STOP_DRAG = 9;
    // Boxes may cover this much of each other before they push apart.
    private const double FREE_OVERLAP = 0.15;
    private const double PUSH = 65;
    private const double HELD_GROWTH = 0.12;
    // The clear water around the box being pointed at, and how fast and how
    // readily the others leave it.
    private const double GAP = 34;
    private const double GAP_SPEED = 190;
    private const double GAP_DRAG = 9;

    // Fills its card, cropping the picture. The files are twice the card's size:
    // sharp enough, and cheap to draw on every frame.
    private class TopicPicture : Gtk.Widget {
        private string topic;
        private Gdk.Texture? texture = null;

        public TopicPicture(string topic) {
            this.topic = topic;
            set_size_request(CARD_WIDTH, CARD_HEIGHT);
            // One at a time between frames, so the dialog opens without a pause.
            GLib.Idle.add(load);
        }

        private bool load() {
            string? path = DataPathsUtils.find_data_file("images/topics/%s.jpg".printf(topic));
            if (path == null) return GLib.Source.REMOVE;
            try {
                texture = Gdk.Texture.from_filename(path);
                queue_draw();
            } catch (GLib.Error e) {
                warning("FloatingTopics: %s", e.message);
            }
            return GLib.Source.REMOVE;
        }

        protected override void snapshot(Gtk.Snapshot snapshot) {
            if (texture == null) return;
            float width = get_width();
            float height = get_height();
            float scale = float.max(width / texture.width, height / texture.height);
            var bounds = Graphene.Rect();
            bounds.init((width - texture.width * scale) / 2, (height - texture.height * scale) / 2,
                        texture.width * scale, texture.height * scale);
            snapshot.append_texture(texture, bounds);
        }
    }

    // A line of text that glides. A Gtk.Label's is hinted, which moves it up and down
    // a whole pixel at a time, so it hops about on a slowly drifting card.
    private class TopicName : Gtk.Widget {
        private string text;
        private Pango.Layout? layout = null;

        public TopicName(string text) {
            this.text = text;
            notify["scale-factor"].connect(() => { layout = null; });
        }

        private unowned Pango.Layout get_layout() {
            if (layout == null) {
                var options = new Cairo.FontOptions();
                options.set_hint_style(Cairo.HintStyle.NONE);
                options.set_hint_metrics(Cairo.HintMetrics.OFF);
                var context = create_pango_context();
                Pango.cairo_context_set_font_options(context, options);
                layout = new Pango.Layout(context);
                layout.set_text(text, -1);
            }
            return layout;
        }

        protected override void css_changed(Gtk.CssStyleChange change) {
            base.css_changed(change);
            layout = null;
        }

        protected override void measure(Gtk.Orientation orientation, int for_size, out int minimum, out int natural,
                                        out int minimum_baseline, out int natural_baseline) {
            int width, height;
            get_layout().get_pixel_size(out width, out height);
            minimum = natural = orientation == Gtk.Orientation.HORIZONTAL ? width : height;
            minimum_baseline = natural_baseline = -1;
        }

        protected override void snapshot(Gtk.Snapshot snapshot) {
            snapshot.append_layout(get_layout(), get_color());
        }
    }

    public class Box : Gtk.Button {
        public string topic;
        public double x;
        public double y;
        public double vx = 0;
        public double vy = 0;
        public double size;
        public double phase;
        // 0 to 1, how far it has grown from being pointed at.
        public double held = 0;
        public bool shown = false;
        public int natural_width = 0;
        public int natural_height = 0;

        public Box(string topic, int color) {
            this.topic = topic;
            string name = "#" + topic;
            var label = new TopicName(name);
            label.set_valign(Gtk.Align.END);
            // The same fade as on the podcast hero cards.
            label.add_css_class("hero-podcast-scrim");
            label.add_css_class("floating-topic-label");
            var picture = new TopicPicture(topic);
            // Shows until the picture has loaded.
            picture.add_css_class("topic-color-%d".printf(color));
            var content = new Gtk.Overlay();
            content.set_child(picture);
            content.add_overlay(label);
            content.set_measure_overlay(label, true);
            set_child(content);
            set_overflow(Gtk.Overflow.HIDDEN);
            update_property_value({ Gtk.AccessibleProperty.LABEL }, { name });
            add_css_class("floating-topic");
            size = GLib.Random.double_range(0.9, 1.12);
            phase = GLib.Random.double_range(0, 2 * Math.PI);
        }

        public double scale() {
            return size * (1 + HELD_GROWTH * held);
        }

        public double half_width() {
            return natural_width * scale() / 2;
        }

        public double half_height() {
            return natural_height * scale() / 2;
        }

        public bool wants_hold() {
            return (get_state_flags() & (Gtk.StateFlags.PRELIGHT | Gtk.StateFlags.ACTIVE | Gtk.StateFlags.FOCUS_VISIBLE)) != 0;
        }
    }

    public signal void topic_chosen(string topic);

    private Box[] boxes = {};
    private int area_width = 0;
    private int area_height = 0;
    private double time;
    private int64 last_frame = 0;
    private uint tick_id = 0;

    public FloatingTopics() {
        time = GLib.Random.double_range(0, 1000);
        string[] topics = TOPICS;
        for (int i = topics.length - 1; i > 0; i--) {
            int other = GLib.Random.int_range(0, i + 1);
            string topic = topics[i];
            topics[i] = topics[other];
            topics[other] = topic;
        }
        for (int i = 0; i < topics.length; i++) {
            var box = new Box(topics[i], i % COLORS);
            box.clicked.connect(on_clicked);
            box.set_parent(this);
            boxes += box;
        }
        var settings = Gtk.Settings.get_default();
        if (settings != null) settings.notify["gtk-enable-animations"].connect(update_ticking);
    }

    private void on_clicked(Gtk.Button button) {
        topic_chosen(((Box) button).topic);
    }

    protected override void dispose() {
        foreach (var box in boxes) box.unparent();
        boxes = {};
        base.dispose();
    }

    protected override void map() {
        base.map();
        update_ticking();
    }

    protected override void unmap() {
        stop_ticking();
        base.unmap();
    }

    // Without animations the boxes stay where they were first laid out.
    private void update_ticking() {
        var settings = Gtk.Settings.get_default();
        bool animate = get_mapped() && (settings == null || settings.gtk_enable_animations);
        if (!animate) {
            stop_ticking();
        } else if (tick_id == 0) {
            last_frame = 0;
            tick_id = add_tick_callback(on_tick);
        }
    }

    private void stop_ticking() {
        if (tick_id != 0) remove_tick_callback(tick_id);
        tick_id = 0;
    }

    private bool on_tick(Gtk.Widget widget, Gdk.FrameClock clock) {
        int64 now = clock.get_frame_time();
        double elapsed = last_frame == 0 ? 0 : double.min((now - last_frame) / 1000000.0, 0.05);
        last_frame = now;
        if (area_width > 0 && !is_scrolled_away()) {
            step(elapsed);
            queue_allocate();
        }
        return GLib.Source.CONTINUE;
    }

    private bool is_scrolled_away() {
        var scroller = get_ancestor(typeof(Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
        if (scroller == null) return false;
        Graphene.Rect bounds;
        return compute_bounds(scroller, out bounds) && bounds.get_y() + bounds.get_height() < 0;
    }

    private void step(double elapsed) {
        time += elapsed;
        foreach (var box in boxes) {
            if (box.shown) move(box, elapsed);
        }
    }

    private void move(Box box, double elapsed) {
        bool hold = box.wants_hold();
        if (hold && get_last_child() != box) box.insert_before(this, null);
        box.held += ((hold ? 1 : 0) - box.held) * double.min(1, 10 * elapsed);

        double want_x = 0, want_y = 0;
        double drag = STOP_DRAG;
        if (!hold) {
            current_at(box, out want_x, out want_y);
            push_apart(box, ref want_x, ref want_y);
            drag = DRAG + (GAP_DRAG - DRAG) * make_way(box, ref want_x, ref want_y);
        }
        double follow = double.min(1, drag * elapsed);
        box.vx += (want_x - box.vx) * follow;
        box.vy += (want_y - box.vy) * follow;
        box.x += box.vx * elapsed;
        box.y += box.vy * elapsed;
        keep_inside(box);
    }

    // Whirls that run along the edges instead of into them, plus a little drifting of its own.
    private void current_at(Box box, out double x, out double y) {
        x = WANDER_SPEED * Math.sin(time * 0.31 + box.phase);
        y = WANDER_SPEED * Math.sin(time * 0.43 + box.phase * 2);
        double down = Math.PI * box.y / area_height;
        for (int i = 0; i < WHIRLS.length; i++) {
            double across = WHIRLS[i] * Math.PI * box.x / area_width;
            double strength = CURRENT_SPEED * Math.sin(time * (0.07 + 0.03 * i) + i * 2.1);
            x += strength * Math.sin(across) * Math.cos(down);
            y -= strength * double.min(1, (double) WHIRLS[i] * area_height / area_width) * Math.cos(across) * Math.sin(down);
        }
    }

    private void push_apart(Box box, ref double x, ref double y) {
        foreach (var other in boxes) {
            if (other == box || !other.shown) continue;
            double dx = box.x - other.x;
            double dy = box.y - other.y;
            double overlap_x = box.half_width() + other.half_width() - Math.fabs(dx);
            double overlap_y = box.half_height() + other.half_height() - Math.fabs(dy);
            if (overlap_x <= 0 || overlap_y <= 0) continue;
            double smaller = 4 * double.min(box.half_width() * box.half_height(), other.half_width() * other.half_height());
            double excess = double.min(1, overlap_x * overlap_y / smaller) - FREE_OVERLAP;
            if (excess <= 0) continue;
            double distance = double.max(1, Math.hypot(dx, dy));
            x += PUSH * excess * dx / distance;
            y += PUSH * excess * dy / distance;
        }
    }

    // Moves a box out of the gap around the one being pointed at. Returns how far
    // into the gap it is, from 0 to 1.
    private double make_way(Box box, ref double x, ref double y) {
        double deepest = 0;
        foreach (var other in boxes) {
            if (other == box || !other.shown || other.held < 0.01) continue;
            double dx = box.x - other.x;
            double dy = box.y - other.y;
            double apart_x = Math.fabs(dx) - box.half_width() - other.half_width();
            double apart_y = Math.fabs(dy) - box.half_height() - other.half_height();
            double apart = apart_x > 0 && apart_y > 0 ? Math.hypot(apart_x, apart_y) : double.max(apart_x, apart_y);
            if (apart >= GAP) continue;

            // Don't pin it against an edge where there's no room for it. In a
            // corner, it goes over or under to the roomier side.
            double room_x = (dx < 0 ? other.x : area_width - other.x) - other.half_width();
            double room_y = (dy < 0 ? other.y : area_height - other.y) - other.half_height();
            bool fits_x = room_x >= GAP + 2 * box.half_width();
            bool fits_y = room_y >= GAP + 2 * box.half_height();
            if (fits_x && !fits_y) {
                dy = 0;
            } else if (!fits_x) {
                dx = 0;
                if (!fits_y) dy = other.y < area_height / 2.0 ? 1 : -1;
            }
            if (dx == 0 && dy == 0) dy = other.y < area_height / 2.0 ? 1 : -1;
            double distance = Math.hypot(dx, dy);
            double depth = double.min(1, (GAP - apart) / GAP) * other.held;
            x += GAP_SPEED * depth * dx / distance;
            y += GAP_SPEED * depth * dy / distance;
            deepest = double.max(deepest, depth);
        }
        return deepest;
    }

    private void keep_inside(Box box) {
        double x = keep_between(box.x, box.half_width(), area_width);
        double y = keep_between(box.y, box.half_height(), area_height);
        if (x != box.x) box.vx = 0;
        if (y != box.y) box.vy = 0;
        box.x = x;
        box.y = y;
    }

    private static double keep_between(double center, double half, int length) {
        if (2 * half >= length) return length / 2.0;
        return center.clamp(half, length - half);
    }

    protected override Gtk.SizeRequestMode get_request_mode() {
        return Gtk.SizeRequestMode.CONSTANT_SIZE;
    }

    protected override void measure(Gtk.Orientation orientation, int for_size, out int minimum, out int natural,
                                    out int minimum_baseline, out int natural_baseline) {
        minimum = 0;
        if (orientation == Gtk.Orientation.VERTICAL) {
            minimum = HEIGHT;
        } else {
            foreach (var box in boxes) {
                int box_minimum;
                box.measure(orientation, -1, out box_minimum, null, null, null);
                minimum = int.max(minimum, box_minimum);
            }
        }
        natural = minimum;
        minimum_baseline = natural_baseline = -1;
    }

    protected override void size_allocate(int width, int height, int baseline) {
        if (width <= 0 || height <= 0) return;
        int count = (width * height / AREA_PER_BOX).clamp(1, boxes.length);
        if (area_width == 0) {
            scatter(width, height, count);
        } else if (width != area_width || height != area_height) {
            foreach (var box in boxes) {
                box.x *= (double) width / area_width;
                box.y *= (double) height / area_height;
            }
        }
        area_width = width;
        area_height = height;

        for (int i = 0; i < boxes.length; i++) {
            var box = boxes[i];
            box.shown = i < count;
            box.set_child_visible(box.shown);
            if (!box.shown) continue;
            box.measure(Gtk.Orientation.HORIZONTAL, -1, null, out box.natural_width, null, null);
            box.measure(Gtk.Orientation.VERTICAL, box.natural_width, null, out box.natural_height, null, null);
            keep_inside(box);
            float scale = (float) box.scale();
            var transform = new Gsk.Transform();
            transform = transform.translate(Graphene.Point() {
                x = (float) (box.x - box.half_width()),
                y = (float) (box.y - box.half_height())
            });
            transform = transform.scale(scale, scale);
            box.allocate(box.natural_width, box.natural_height, -1, transform);
        }
    }

    // Spread out evenly to begin with, but not in neat rows.
    private void scatter(int width, int height, int count) {
        int columns = int.max(1, (int) Math.round(Math.sqrt(count * width / (2.5 * height))));
        int rows = (count + columns - 1) / columns;
        double cell_width = (double) width / columns;
        double cell_height = (double) height / rows;
        for (int i = 0; i < boxes.length; i++) {
            int cell = i % (columns * rows);
            boxes[i].x = (cell % columns + GLib.Random.double_range(0.3, 0.7)) * cell_width;
            boxes[i].y = (cell / columns + GLib.Random.double_range(0.3, 0.7)) * cell_height;
        }
    }
}
