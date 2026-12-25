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
using Adw;
using Gdk;

/*
 * AnimationManager handles lightweight, non-intrusive animations for UI widgets.
 *
 * Current features:
 * - Card entrance animations: widgets fade and slide in when added to the UI.
 * - Save/unsave feedback (animate_save_toggle): the card's persistent save
 *   ribbon slides down/retracts, and saving flies a mini copy of the card
 *   (its article image + title) to the Saved sidebar entry, which pulses
 *   once it lands.
 *
 */

namespace Managers {

    private class MarginAdapter : GLib.Object {
        public double offset { get; set; }
        private weak Gtk.Widget? widget;
        private bool horizontal = false;

        public MarginAdapter(Gtk.Widget w, double initial, bool horizontal = false) {
            GLib.Object();
            widget = w;
            this.offset = initial;
            this.horizontal = horizontal;

            int m = (int) Math.round(this.offset);
            if (widget != null) {
                if (this.horizontal) widget.set_margin_start(m); else widget.set_margin_top(m);
            }

            this.notify.connect((o, pspec) => {
                if (pspec.get_name() == "offset") {
                    int mi = (int) Math.round(this.offset);
                    if (widget != null) {
                        if (this.horizontal) widget.set_margin_start(mi); else widget.set_margin_top(mi);
                    }
                }
            });
        }
    }

    // Drives one of the widget's four margins, clamped >= 0.
    public enum BounceEdge { TOP, BOTTOM, START, END }
    private class BounceMarginAdapter : GLib.Object {
        public double offset { get; set; }
        private weak Gtk.Widget? widget;
        private BounceEdge edge;

        public BounceMarginAdapter(Gtk.Widget w, BounceEdge edge) {
            GLib.Object();
            widget = w;
            this.edge = edge;
            this.notify.connect((o, pspec) => {
                if (pspec.get_name() == "offset") {
                    int m = (int) Math.round(double.max(0.0, this.offset));
                    if (widget != null) {
                        switch (this.edge) {
                            case BounceEdge.TOP: widget.set_margin_top(m); break;
                            case BounceEdge.BOTTOM: widget.set_margin_bottom(m); break;
                            case BounceEdge.START: widget.set_margin_start(m); break;
                            case BounceEdge.END: widget.set_margin_end(m); break;
                        }
                    }
                }
            });
        }
    }

    // Drives the save ribbon's Y position within its own Gtk.Fixed (see
    // CardBuilder.build_save_ribbon) - a Gtk.Fixed instead of a margin,
    // since GTK's layout system can't reconcile a negative margin against
    // a widget's own measured size.
    private class FixedYAdapter : GLib.Object {
        public double y { get; set; }
        private weak Gtk.Fixed? fixed;
        private weak Gtk.Widget? child;

        public FixedYAdapter(Gtk.Fixed f, Gtk.Widget child, double initial) {
            GLib.Object();
            fixed = f;
            this.child = child;
            this.y = initial;
            apply();
            this.notify.connect((o, pspec) => {
                if (pspec.get_name() == "y") apply();
            });
        }

        private void apply() {
            if (fixed != null && child != null) fixed.move(child, 0, this.y);
        }
    }

    private class ScaleAdapter : GLib.Object {
        public double scale { get; set; }
        private weak Gtk.Widget? widget;
        private int base_size;

        public ScaleAdapter(Gtk.Widget w, int base_size, double initial) {
            GLib.Object();
            widget = w;
            this.base_size = base_size;
            this.scale = initial;
            if (widget != null) widget.set_size_request((int) Math.round(this.base_size * this.scale), (int) Math.round(this.base_size * this.scale));
            this.notify.connect((o, pspec) => {
                if (pspec.get_name() == "scale") {
                    if (widget != null) widget.set_size_request((int) Math.round(this.base_size * this.scale), (int) Math.round(this.base_size * this.scale));
                }
            });
        }
    }

    private delegate void ProgressStep(double progress);

    // Forwards an animatable "progress" property to a callback, so one
    // Adw.TimedAnimation can drive several values at once (position, scale,
    // tilt, opacity) from a single 0..1 timeline. A plain setter rather
    // than a notify handler, so it holds no reference back to itself.
    private class ProgressDriver : GLib.Object {
        private ProgressStep step;
        private double _progress = 0.0;
        public double progress {
            get { return _progress; }
            set { _progress = value; step(value); }
        }

        public ProgressDriver(owned ProgressStep step) {
            GLib.Object();
            this.step = (owned) step;
        }
    }

    // The article image on the save fly's mini card: always w x h whatever
    // the image's own size, cropped to fill like Gtk.ContentFit.COVER. A
    // Gtk.Picture would ask for the image's full pixel size instead, and
    // Gtk.Fixed hands each child its natural size.
    private class MiniCardImage : Gtk.Widget {
        private Gdk.Paintable paintable;
        private int w;
        private int h;

        public MiniCardImage(Gdk.Paintable paintable, int w, int h) {
            GLib.Object();
            this.paintable = paintable;
            this.w = w;
            this.h = h;
        }

        public override void measure(Gtk.Orientation orientation, int for_size,
                                     out int minimum, out int natural,
                                     out int minimum_baseline, out int natural_baseline) {
            minimum = natural = orientation == Gtk.Orientation.HORIZONTAL ? w : h;
            minimum_baseline = natural_baseline = -1;
        }

        public override void snapshot(Gtk.Snapshot snapshot) {
            double width = get_width();
            double height = get_height();
            if (width <= 0 || height <= 0) return;
            double ratio = paintable.get_intrinsic_aspect_ratio();
            if (ratio <= 0) ratio = width / height;
            double draw_w = width;
            double draw_h = width / ratio;
            if (draw_h < height) {
                draw_h = height;
                draw_w = height * ratio;
            }
            snapshot.push_clip(Graphene.Rect().init(0, 0, (float) width, (float) height));
            snapshot.save();
            snapshot.translate(Graphene.Point() { x = (float) ((width - draw_w) / 2.0), y = (float) ((height - draw_h) / 2.0) });
            paintable.snapshot(snapshot, draw_w, draw_h);
            snapshot.restore();
            snapshot.pop();
        }
    }

    // Per-card save-animation bookkeeping, so a rapid re-click cancels
    // whatever that card was already mid-way through instead of leaving an
    // orphaned ghost widget flying.
    private class SaveAnimState : GLib.Object {
        public uint generation = 0;
        public Gtk.Widget? ghost;
        public Adw.TimedAnimation? ribbon_anim;
    }

    // Per-MarqueeLabel marquee bookkeeping - `generation` invalidates any
    // in-flight Timeout/animation `done` callback left over from a cycle
    // that stop_title_marquee() already cut short.
    private class MarqueeState : GLib.Object {
        public uint generation = 0;
        public Adw.TimedAnimation? scroll_anim;
        public uint pause_timeout_id = 0;
        // Kept alive here for as long as scroll_anim is running - see
        // animate_card_entrance's identical concern: a MarqueeOffsetAdapter
        // referenced only by a local variable in run_marquee_cycle() gets
        // freed by Vala as soon as that function returns, leaving the
        // animation driving a disposed object (silently a no-op).
        public MarqueeOffsetAdapter? adapter;
    }

    // Drives a MarqueeLabel's scroll offset - MarqueeLabel.set_offset() isn't
    // itself a GObject property Adw.TimedAnimation can bind to directly, so
    // this adapter forwards an animatable "offset" property to it.
    private class MarqueeOffsetAdapter : GLib.Object {
        public double offset { get; set; }
        private weak MarqueeLabel? label;

        public MarqueeOffsetAdapter(MarqueeLabel label) {
            GLib.Object();
            this.label = label;
            this.notify.connect((o, pspec) => {
                if (pspec.get_name() == "offset" && label != null) label.set_offset(this.offset);
            });
        }
    }

    /* PopScaleAdapter keeps the widget centered at a fixed overlay coordinate
     * while its size_request is animated. This prevents lateral movement when
     * scaling the widget by adjusting margins to keep the visual center fixed.
     */
    private class PopScaleAdapter : GLib.Object {
        public double scale { get; set; }
        private weak Gtk.Widget? widget;
        private int base_size;
        private int center_x;
        private int center_y;

        public PopScaleAdapter(Gtk.Widget w, int base_size, int center_x, int center_y, double initial) {
            GLib.Object();
            widget = w;
            this.base_size = base_size;
            this.center_x = center_x;
            this.center_y = center_y;
            this.scale = initial;

            update_all();

            this.notify.connect((o, pspec) => {
                if (pspec.get_name() == "scale") update_all();
            });
        }

        private void update_all() {
            if (widget == null) return;
            double raw_size = (double) this.base_size * this.scale;
            int size = (int) Math.round(raw_size);
            if (size < 0) size = 0;
            widget.set_size_request(size, size);

            // Use floating math and round to avoid integer truncation jitter
            double half = raw_size / 2.0;
            int margin_start = (int) Math.round((double) this.center_x - half);
            int margin_top = (int) Math.round((double) this.center_y - half);
            widget.set_margin_start(margin_start);
            widget.set_margin_top(margin_top);
        }
    }

    public class AnimationManager : GLib.Object {
        private weak NewsWindow window;

        // Keeps entrance animations alive for their full run - otherwise
        // only referenced by local variables, which Vala unrefs as soon as
        // animate_card_entrance() returns, risking a card frozen mid-
        // transition with a lingering margin. Entries remove themselves on
        // the animation's "done" signal.
        private Gee.ArrayList<GLib.Object> active_entrance_animations = new Gee.ArrayList<GLib.Object>();

        // Each card's save-animation state lives on its own save ribbon
        // (see get_save_anim_state), so repeated toggling of the same card
        // reuses (and cancels) its own in-flight state rather than any
        // other card's.
        private const string SAVE_ANIM_STATE_KEY = "save-anim-state";

        // Same reasoning as active_entrance_animations, for the save
        // ribbon/ghost/arrival-pulse animations below.
        private Gee.ArrayList<GLib.Object> active_save_animations = new Gee.ArrayList<GLib.Object>();

        // Keyed by the MarqueeLabel it drives - see start_title_marquee().
        private Gee.HashMap<Gtk.Widget, MarqueeState> marquee_states = new Gee.HashMap<Gtk.Widget, MarqueeState>();

        public AnimationManager(NewsWindow win) {
            GLib.Object();
            this.window = win;
        }

        // Stored on the ribbon rather than in a map keyed by it, which held
        // every saved card's ribbon for the life of the window.
        private SaveAnimState get_save_anim_state(Gtk.Widget save_ribbon) {
            var s = save_ribbon.get_data<SaveAnimState>(SAVE_ANIM_STATE_KEY);
            if (s == null) {
                s = new SaveAnimState();
                save_ribbon.set_data<SaveAnimState>(SAVE_ANIM_STATE_KEY, s);
            }
            return s;
        }

        private MarqueeState get_marquee_state(Gtk.Widget key) {
            var s = marquee_states.get(key);
            if (s == null) {
                s = new MarqueeState();
                marquee_states.set(key, s);
            }
            return s;
        }

        // Scrolls `label`'s text left-to-right at a slow, readable pace,
        // holds 5s once it reaches the end, then jumps back to the start
        // and repeats. A no-op once already running; does nothing (and
        // briefly recheck-polls) if the text currently fits without
        // overflowing, e.g. right after the row is realized/resized.
        public void start_title_marquee(MarqueeLabel label) {
            if (label == null) return;
            var state = get_marquee_state(label);
            if (state.scroll_anim != null || state.pause_timeout_id != 0) return;
            run_marquee_cycle(label, state, ++state.generation);
        }

        public void stop_title_marquee(MarqueeLabel label) {
            if (label == null) return;
            var state = marquee_states.get(label);
            if (state == null) return;
            state.generation++; // invalidates any in-flight done/Timeout callback below
            if (state.scroll_anim != null) {
                state.scroll_anim.skip();
                state.scroll_anim = null;
            }
            state.adapter = null;
            if (state.pause_timeout_id != 0) {
                GLib.Source.remove(state.pause_timeout_id);
                state.pause_timeout_id = 0;
            }
            label.set_offset(0);
        }

        private const double MARQUEE_PX_PER_SEC = 30.0;
        private const uint MARQUEE_PAUSE_MS = 5000;

        private void run_marquee_cycle(MarqueeLabel label, MarqueeState state, uint my_gen) {
            if (state.generation != my_gen) return; // stopped/restarted since this was scheduled

            int viewport_width = label.get_width();
            if (viewport_width <= 0) {
                // Not laid out yet (e.g. the bar was just revealed) - recheck
                // shortly rather than computing bogus values against a
                // zero-width row.
                state.pause_timeout_id = GLib.Timeout.add(100, () => {
                    state.pause_timeout_id = 0;
                    run_marquee_cycle(label, state, my_gen);
                    return false;
                });
                return;
            }

            double max_scroll = label.text_pixel_width() - viewport_width;

            if (max_scroll <= 0) {
                // Text fits - nothing to scroll yet, but the row may still be
                // mid-layout (e.g. just realized), so recheck shortly rather
                // than giving up permanently.
                label.set_offset(0);
                state.pause_timeout_id = GLib.Timeout.add(500, () => {
                    state.pause_timeout_id = 0;
                    run_marquee_cycle(label, state, my_gen);
                    return false;
                });
                return;
            }

            var adapter = new MarqueeOffsetAdapter(label);
            state.adapter = adapter;
            uint duration_ms = (uint) Math.round(max_scroll / MARQUEE_PX_PER_SEC * 1000.0);
            var target = new Adw.PropertyAnimationTarget((GLib.Object) adapter, "offset");
            var anim = new Adw.TimedAnimation(label, 0.0, max_scroll, duration_ms, target);
            anim.set_easing(Adw.Easing.LINEAR);
            state.scroll_anim = anim;
            // Unowned - see animate_card_entrance(). state.scroll_anim keeps it alive while running.
            unowned Adw.TimedAnimation a = anim;
            anim.done.connect(() => {
                if (state.scroll_anim == a) state.scroll_anim = null;
                if (state.generation != my_gen) return;
                state.pause_timeout_id = GLib.Timeout.add(MARQUEE_PAUSE_MS, () => {
                    state.pause_timeout_id = 0;
                    if (state.generation == my_gen) {
                        label.set_offset(0);
                        run_marquee_cycle(label, state, my_gen);
                    }
                    return false;
                });
            });
            label.set_offset(0);
            anim.play();
        }

        // Hover fade for card overlays (e.g. the feedback pill); one reusable animation per widget.
        public static void fade_opacity(Gtk.Widget widget, double to, uint duration_ms = 150) {
            var anim = widget.get_data<Adw.TimedAnimation>("fade-opacity-anim");
            if (anim == null) {
                var target = new Adw.PropertyAnimationTarget((GLib.Object) widget, "opacity");
                anim = new Adw.TimedAnimation(widget, 0.0, 1.0, duration_ms, target);
                anim.set_easing(Adw.Easing.EASE_OUT_CUBIC);
                widget.set_data("fade-opacity-anim", anim);
            }
            anim.set_value_from(widget.get_opacity());
            anim.set_value_to(to);
            anim.play();
        }

        // Opacity-only fade - margin-top forced a relayout every frame.
        public void animate_card_entrance(Gtk.Widget widget, uint delay_ms) {
            if (widget == null) return;

            widget.set_visible(true);
            widget.set_margin_top(0);
            widget.set_opacity(0.0);

            var opacity_target = new Adw.PropertyAnimationTarget((GLib.Object) widget, "opacity");
            var anim_opacity = new Adw.TimedAnimation(widget, 0.0, 1.0, 420u, opacity_target);
            anim_opacity.set_easing(Adw.Easing.EASE_OUT_QUINT);

            // See active_entrance_animations above.
            active_entrance_animations.add(opacity_target);
            active_entrance_animations.add(anim_opacity);
            // Unowned in the handlers: capturing an animation in its own done handler is a
            // reference cycle, and it kept every animated card alive.
            unowned Adw.TimedAnimation a = anim_opacity;
            unowned Adw.PropertyAnimationTarget t = opacity_target;
            anim_opacity.done.connect(() => {
                active_entrance_animations.remove(a);
                active_entrance_animations.remove(t);
            });

            if (delay_ms == 0) {
                anim_opacity.play();
            } else {
                GLib.Timeout.add(delay_ms, () => { a.play(); return false; });
            }
        }

        // One shared animation for a batch of cards, not one per card - avoids dropped frames.
        public void animate_cards_entrance_batch(Gee.ArrayList<Gtk.Widget> widgets) {
            var live = new Gee.ArrayList<Gtk.Widget>();
            foreach (var w in widgets) {
                if (w == null) continue;
                w.set_visible(true);
                w.set_margin_top(0);
                w.set_opacity(0.0);
                live.add(w);
            }
            if (live.size == 0) return;

            var target = new Adw.CallbackAnimationTarget((v) => {
                foreach (var w in live) w.set_opacity(v);
            });
            var anim = new Adw.TimedAnimation(live.get(0), 0.0, 1.0, 420u, target);
            anim.set_easing(Adw.Easing.EASE_OUT_QUINT);

            // See active_entrance_animations above, and animate_card_entrance() for why unowned.
            active_entrance_animations.add(target);
            active_entrance_animations.add(anim);
            unowned Adw.TimedAnimation a = anim;
            unowned Adw.CallbackAnimationTarget t = target;
            anim.done.connect(() => {
                active_entrance_animations.remove(a);
                active_entrance_animations.remove(t);
            });

            anim.play();
        }

        // Rubber-band edge bounce, guarded per-widget for concurrent rows.
        private Gee.HashSet<Gtk.Widget> bouncing_widgets = new Gee.HashSet<Gtk.Widget>();
        public void bounce_scroll_edge(Gtk.Widget content, BounceEdge edge, double velocity) {
            if (content == null || bouncing_widgets.contains(content)) return;
            bouncing_widgets.add(content);

            var adapter = new BounceMarginAdapter(content, edge);
            var target = new Adw.PropertyAnimationTarget((GLib.Object) adapter, "offset");
            var spring_params = new Adw.SpringParams(0.7, 1.0, 160.0);
            var anim = new Adw.SpringAnimation(content, 0.0, 0.0, spring_params, target);
            // Floor + ceiling so even a gentle tick reads as a visible bounce.
            anim.set_initial_velocity(double.min(double.max(Math.fabs(velocity), 400.0), 900.0));

            active_entrance_animations.add(adapter);
            active_entrance_animations.add(target);
            active_entrance_animations.add(anim);
            // Unowned - see animate_card_entrance().
            unowned Adw.SpringAnimation a = anim;
            unowned Adw.PropertyAnimationTarget t = target;
            unowned BounceMarginAdapter ad = adapter;
            unowned Gtk.Widget c = content;
            anim.done.connect(() => {
                active_entrance_animations.remove(a);
                active_entrance_animations.remove(t);
                active_entrance_animations.remove(ad);
                bouncing_widgets.remove(c);
            });

            anim.play();
        }

        // Fade-in for the "Read" badge the first time it appears on a
        // card (see ViewStateManager.add_viewed_badge_to).
        public void animate_viewed_badge_pop(Gtk.Widget badge) {
            if (badge == null) return;
            badge.set_opacity(0.0);

            // Usually fires from preview_closed(), which restores scroll
            // position around the same time - starting immediately meant
            // this played out while the view was still settling, easy to
            // miss. Wait for that to finish first.
            GLib.Timeout.add(150, () => {
                if (badge.get_root() == null) return false; // torn down in the meantime

                var opacity_target = new Adw.PropertyAnimationTarget((GLib.Object) badge, "opacity");
                var fade_anim = new Adw.TimedAnimation(badge, 0.0, 1.0, 260u, opacity_target);
                fade_anim.set_easing(Adw.Easing.EASE_OUT);

                active_save_animations.add(opacity_target);
                active_save_animations.add(fade_anim);
                // Unowned - see animate_card_entrance().
                unowned Adw.TimedAnimation a = fade_anim;
                unowned Adw.PropertyAnimationTarget t = opacity_target;
                fade_anim.done.connect(() => {
                    active_save_animations.remove(a);
                    active_save_animations.remove(t);
                });
                fade_anim.play();
                return false;
            });
        }

        // Save/unsave feedback: slides the card's save ribbon down/back up,
        // and - only when saving - flies a ghost to the Saved sidebar
        // entry, which pops once it lands and only then bumps its count.
        // `is_saved` is the state the article is IN after this toggle.
        public void animate_save_toggle(Gtk.Widget card, Gtk.Widget save_ribbon, string title, bool is_saved) {
            if (card == null || save_ribbon == null || window == null) return;

            var state = get_save_anim_state(save_ribbon);
            uint my_gen = ++state.generation;

            // A rapid re-click drops any in-flight ghost rather than
            // leaving it orphaned mid-flight.
            if (state.ghost != null) {
                remove_from_fly_layer(state.ghost);
                state.ghost = null;
            }
            if (state.ribbon_anim != null) state.ribbon_anim.skip();

            // Slide the whole ribbon as one rigid piece between fully
            // hidden and its resting position - driven manually since
            // Gtk.Revealer's transitions grow/clip the shape open instead
            // of translating it. `save_ribbon` is the Gtk.Fixed built by
            // CardBuilder.build_save_ribbon; the actual image moves within it.
            int rest = CardBuilder.SAVE_RIBBON_REST_Y;
            int hidden = CardBuilder.SAVE_RIBBON_HIDDEN_Y;
            var ribbon_fixed = (Gtk.Fixed) save_ribbon;
            var ribbon_image = save_ribbon.get_data<Gtk.Widget>("ribbon-image");
            if (ribbon_image == null) return;
            double current_y, current_x;
            ribbon_fixed.get_child_position(ribbon_image, out current_x, out current_y);
            var y_adapter = new FixedYAdapter(ribbon_fixed, ribbon_image, current_y);
            var y_target = new Adw.PropertyAnimationTarget((GLib.Object) y_adapter, "y");

            if (is_saved) {
                ribbon_image.set_visible(true);
                var anim = new Adw.TimedAnimation(save_ribbon, current_y, rest, 450u, y_target);
                anim.set_easing(Adw.Easing.EASE_OUT_BACK);
                state.ribbon_anim = anim;
                active_save_animations.add(y_adapter);
                active_save_animations.add(y_target);
                active_save_animations.add(anim);
                // Unowned - see animate_card_entrance().
                unowned Adw.TimedAnimation a = anim;
                unowned Adw.PropertyAnimationTarget t = y_target;
                unowned FixedYAdapter ya = y_adapter;
                anim.done.connect(() => {
                    active_save_animations.remove(a);
                    active_save_animations.remove(t);
                    active_save_animations.remove(ya);
                    if (state.ribbon_anim == a) state.ribbon_anim = null;
                    ribbon_fixed.move(ribbon_image, 0, rest);
                });
                anim.play();
            } else {
                var anim = new Adw.TimedAnimation(save_ribbon, current_y, hidden, 250u, y_target);
                anim.set_easing(Adw.Easing.EASE_IN);
                state.ribbon_anim = anim;
                active_save_animations.add(y_adapter);
                active_save_animations.add(y_target);
                active_save_animations.add(anim);
                // Unowned - see animate_card_entrance().
                unowned Adw.TimedAnimation a = anim;
                unowned Adw.PropertyAnimationTarget t = y_target;
                unowned FixedYAdapter ya = y_adapter;
                anim.done.connect(() => {
                    active_save_animations.remove(a);
                    active_save_animations.remove(t);
                    active_save_animations.remove(ya);
                    if (state.ribbon_anim == a) state.ribbon_anim = null;
                    ribbon_fixed.move(ribbon_image, 0, hidden);
                    // Only now hide it, so the "Viewed" badge doesn't jump
                    // left mid-slide.
                    ribbon_image.set_visible(false);
                });
                anim.play();
            }

            if (!is_saved) {
                // Unsaving: no fly-back, nothing to travel - decrement now.
                if (window.sidebar_manager != null) window.sidebar_manager.update_badge_for_category("saved");
                return;
            }

            // Saving: send the ghost on its way. The Saved count only bumps
            // once it actually lands (see spawn_save_ghost) rather than up front.
            spawn_save_ghost(card, title, state, my_gen);
        }

        // Save fly timing: the whole trip, and the share of it spent lifting
        // off the card before the flight toward the sidebar begins.
        private const uint SAVE_FLY_MS = 900u;
        private const double SAVE_FLY_LIFT = 0.22;
        private const double SAVE_FLY_LIFT_RISE = 18.0;
        private const double SAVE_FLY_TILT_DEG = 8.0;
        private const int MINI_CARD_W = 132;
        private const int MINI_CARD_IMG_H = 74;
        private const int LANDING_RIPPLE_SIZE = 28;

        // Full-window layer the save fly draws in. A Gtk.Fixed, so each piece
        // moves, scales and tilts through a child transform without any
        // relayout; it never takes clicks, so everything under it still works.
        private Gtk.Fixed? fly_layer = null;

        private Gtk.Fixed? get_fly_layer() {
            if (window == null || window.root_overlay == null) return null;
            if (fly_layer == null) {
                fly_layer = new Gtk.Fixed();
                fly_layer.set_can_target(false);
                fly_layer.set_can_focus(false);
                fly_layer.set_halign(Gtk.Align.FILL);
                fly_layer.set_valign(Gtk.Align.FILL);
                window.root_overlay.add_overlay(fly_layer);
            }
            return fly_layer;
        }

        private void remove_from_fly_layer(Gtk.Widget w) {
            if (fly_layer != null && w.get_parent() == fly_layer) fly_layer.remove(w);
        }

        // Places a w x h child centered on (cx, cy), scaled and tilted about
        // its own center.
        private static Gsk.Transform? centered_transform(double cx, double cy, int w, int h, double scale, double angle_deg) {
            var t = new Gsk.Transform();
            t = t.translate(Graphene.Point() { x = (float) cx, y = (float) cy });
            if (angle_deg != 0.0) t = t.rotate((float) angle_deg);
            t = t.scale((float) scale, (float) scale);
            t = t.translate(Graphene.Point() { x = -w / 2.0f, y = -h / 2.0f });
            return t;
        }

        // The card's article image: its largest showing Gtk.Picture with an
        // image (the others are small source logos and icons).
        private Gtk.Picture? find_card_picture(Gtk.Widget root) {
            Gtk.Picture? best = null;
            int best_area = 0;
            find_largest_picture(root, ref best, ref best_area);
            return best;
        }

        private void find_largest_picture(Gtk.Widget w, ref Gtk.Picture? best, ref int best_area) {
            var pic = w as Gtk.Picture;
            if (pic != null && pic.get_paintable() != null && pic.get_mapped()) {
                int area = pic.get_width() * pic.get_height();
                if (area > best_area) {
                    best_area = area;
                    best = pic;
                }
            }
            for (var child = w.get_first_child(); child != null; child = child.get_next_sibling()) {
                find_largest_picture(child, ref best, ref best_area);
            }
        }

        // The flying piece: a mini version of the card, its article image on
        // top with a bookmark badge, and up to two lines of title below.
        private Gtk.Widget build_mini_card(Gdk.Paintable? paintable, string title) {
            var mini = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
            mini.add_css_class("save-ghost");
            mini.set_overflow(Gtk.Overflow.HIDDEN);

            var media = new Gtk.Overlay();
            if (paintable != null) {
                media.set_child(new MiniCardImage(paintable, MINI_CARD_W, MINI_CARD_IMG_H));
            } else {
                var placeholder = new Gtk.Box(Gtk.Orientation.VERTICAL, 0);
                placeholder.add_css_class("save-ghost-placeholder");
                placeholder.set_size_request(MINI_CARD_W, MINI_CARD_IMG_H);
                var placeholder_icon = new Gtk.Image.from_icon_name("image-x-generic-symbolic");
                placeholder_icon.set_pixel_size(28);
                placeholder_icon.set_vexpand(true);
                placeholder_icon.set_valign(Gtk.Align.CENTER);
                placeholder.append(placeholder_icon);
                media.set_child(placeholder);
            }

            var badge = new Gtk.Image.from_icon_name("user-bookmarks-symbolic");
            badge.set_pixel_size(12);
            badge.add_css_class("save-ghost-badge");
            badge.set_halign(Gtk.Align.END);
            badge.set_valign(Gtk.Align.START);
            badge.set_margin_top(6);
            badge.set_margin_end(6);
            media.add_overlay(badge);
            mini.append(media);

            var label = new Gtk.Label(title != null ? title : "");
            label.add_css_class("save-ghost-title");
            label.set_wrap(true);
            label.set_wrap_mode(Pango.WrapMode.WORD_CHAR);
            label.set_lines(2);
            label.set_ellipsize(Pango.EllipsizeMode.END);
            // Small, so the label never asks for more than the image's width;
            // it still fills that width and wraps there.
            label.set_max_width_chars(8);
            label.set_xalign(0.0f);
            label.set_margin_start(8);
            label.set_margin_end(8);
            label.set_margin_top(6);
            label.set_margin_bottom(8);
            mini.append(label);

            return mini;
        }

        // Saving: a mini copy of the card lifts off the card's image, arcs
        // over to the Saved sidebar icon while it shrinks and tilts into the
        // turn, and fades into the icon. The landing then ripples on the
        // icon, pulses the row and only then bumps the Saved count.
        private void spawn_save_ghost(Gtk.Widget card, string title, SaveAnimState state, uint my_gen) {
            var layer = get_fly_layer();
            if (layer == null) return;
            if (card.get_root() == null) return; // card was torn down before this fired

            // Start over the card's image, so the mini card reads as that
            // image lifting off, sized down from the image's width.
            Gtk.Picture? card_pic = find_card_picture(card);
            Gtk.Widget from = card_pic != null ? (Gtk.Widget) card_pic : card;
            Graphene.Point from_center;
            if (!from.compute_point(window.root_overlay, Graphene.Point() { x = from.get_width() / 2.0f, y = from.get_height() / 2.0f }, out from_center)) return;
            double start_cx = from_center.x;
            double start_cy = from_center.y;
            double start_scale = card_pic != null
                ? (card_pic.get_width() / (double) MINI_CARD_W).clamp(1.0, 2.4)
                : 1.0;

            var ghost = build_mini_card(card_pic != null ? card_pic.get_paintable() : null, title);
            ghost.set_opacity(0.0);
            layer.put(ghost, 0, 0);
            state.ghost = ghost;

            Gtk.Requisition min_size, nat_size;
            ghost.get_preferred_size(out min_size, out nat_size);
            int ghost_w = nat_size.width > 0 ? nat_size.width : MINI_CARD_W;
            int ghost_h = nat_size.height > 0 ? nat_size.height : MINI_CARD_IMG_H + 40;

            // Target the row's icon, not the row itself (mostly empty
            // space) or its count badge (hidden until nonzero).
            Gtk.Widget? shelf = window.sidebar_view != null ? window.sidebar_view.get_icon_widget("saved") : null;
            if (shelf == null || !shelf.get_mapped()) {
                shelf = window.sidebar_view != null ? window.sidebar_view.get_item_widget("saved") : null;
            }
            Graphene.Point shelf_center = Graphene.Point() { x = 0, y = 0 };
            bool have_target = shelf != null && shelf.get_mapped()
                && shelf.compute_point(window.root_overlay, Graphene.Point() { x = shelf.get_width() / 2.0f, y = shelf.get_height() / 2.0f }, out shelf_center);

            // Saved row scrolled out of the sidebar: it still has a position,
            // just off past the sidebar's top or bottom edge, and flying
            // there went mostly straight up. Aim for that edge of the
            // sidebar's visible area instead and fade into it there, with no
            // landing ripple since the icon isn't on screen to land on.
            bool target_visible = have_target;
            if (have_target) {
                var scroller = shelf.get_ancestor(typeof(Gtk.ScrolledWindow));
                Graphene.Rect view = Graphene.Rect.zero();
                if (scroller != null && scroller.compute_bounds(window.root_overlay, out view)) {
                    double edge_pad = double.max(shelf.get_height(), 18) / 2.0 + 4.0;
                    double top = view.origin.y + edge_pad;
                    double bottom = view.origin.y + view.size.height - edge_pad;
                    if (shelf_center.y < top || shelf_center.y > bottom) {
                        target_visible = false;
                        shelf_center.y = (float) ((double) shelf_center.y).clamp(top, bottom);
                    }
                }
            }

            double lift_cx = start_cx;
            double lift_cy = start_cy - SAVE_FLY_LIFT_RISE;
            // No sidebar showing: float up off the card and fade out there.
            double end_cx = have_target ? shelf_center.x : start_cx;
            double end_cy = have_target ? shelf_center.y : start_cy - 90;
            double end_scale = have_target
                ? (double.max(shelf.get_width(), 18) * 1.1 / ghost_w).clamp(0.1, 0.4)
                : 0.5;

            // Arc above both ends, higher for longer trips - but never so
            // high the curve leaves the top of the window. A quadratic
            // curve peaks about halfway between its control point and the
            // midpoint of its ends.
            double dist = Math.hypot(end_cx - lift_cx, end_cy - lift_cy);
            double arc = (dist * 0.3).clamp(50.0, 200.0);
            double ctrl_cx = (lift_cx + end_cx) / 2.0;
            double ctrl_cy = double.min(lift_cy, end_cy) - arc;
            double peak_floor = ghost_h / 2.0 + 8.0;
            ctrl_cy = double.max(ctrl_cy, 2.0 * peak_floor - (lift_cy + end_cy) / 2.0);
            // Lean into the direction of travel.
            double tilt = end_cx < lift_cx ? -SAVE_FLY_TILT_DEG : SAVE_FLY_TILT_DEG;

            var driver = new ProgressDriver((p) => {
                if (ghost.get_parent() != layer) return; // dropped by a re-click
                double cx, cy, scale, alpha, angle = 0.0;
                if (p < SAVE_FLY_LIFT) {
                    double q = p / SAVE_FLY_LIFT;
                    double e = Adw.Easing.EASE_OUT_CUBIC.ease(q);
                    cx = start_cx + (lift_cx - start_cx) * e;
                    cy = start_cy + (lift_cy - start_cy) * e;
                    scale = start_scale + (1.0 - start_scale) * e;
                    alpha = double.min(1.0, q * 2.0);
                } else {
                    double u = (p - SAVE_FLY_LIFT) / (1.0 - SAVE_FLY_LIFT);
                    double e = Adw.Easing.EASE_IN_OUT_CUBIC.ease(u);
                    double k = 1.0 - e;
                    cx = k * k * lift_cx + 2.0 * k * e * ctrl_cx + e * e * end_cx;
                    cy = k * k * lift_cy + 2.0 * k * e * ctrl_cy + e * e * end_cy;
                    scale = 1.0 + (end_scale - 1.0) * e;
                    angle = tilt * Math.sin(Math.PI * u);
                    alpha = u < 0.8 ? 1.0 : (1.0 - u) / 0.2;
                }
                ghost.set_opacity(alpha);
                layer.set_child_transform(ghost, centered_transform(cx, cy, ghost_w, ghost_h, scale, angle));
            });
            driver.progress = 0.0; // place it before the first frame

            // Driven on the layer, which stays mapped, rather than the ghost.
            var fly_target = new Adw.PropertyAnimationTarget((GLib.Object) driver, "progress");
            var fly_anim = new Adw.TimedAnimation(layer, 0.0, 1.0, SAVE_FLY_MS, fly_target);
            fly_anim.set_easing(Adw.Easing.LINEAR); // each phase eases itself above

            // See active_entrance_animations above - without this the
            // ghost previously stopped short instead of completing.
            active_save_animations.add(driver);
            active_save_animations.add(fly_target);
            active_save_animations.add(fly_anim);

            // Unowned - see animate_card_entrance().
            unowned Adw.TimedAnimation fly_a = fly_anim;
            unowned Adw.PropertyAnimationTarget fly_t = fly_target;
            unowned ProgressDriver fly_d = driver;
            fly_anim.done.connect(() => {
                active_save_animations.remove(fly_a);
                active_save_animations.remove(fly_t);
                active_save_animations.remove(fly_d);
                remove_from_fly_layer(ghost);
                if (state.ghost == ghost) state.ghost = null;
                if (state.generation != my_gen) return; // superseded meanwhile

                if (target_visible) spawn_landing_ripple(end_cx, end_cy);
                if (window.sidebar_manager != null) window.sidebar_manager.update_badge_for_category("saved");
                pop_sidebar_saved_row();
            });

            fly_anim.play();
        }

        // An accent ring that spreads out from the Saved icon and fades,
        // marking where the mini card landed.
        private void spawn_landing_ripple(double cx, double cy) {
            var layer = get_fly_layer();
            if (layer == null) return;

            var ring = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 0);
            ring.add_css_class("save-landing-ripple");
            ring.set_size_request(LANDING_RIPPLE_SIZE, LANDING_RIPPLE_SIZE);
            ring.set_opacity(0.0);
            layer.put(ring, 0, 0);

            var driver = new ProgressDriver((p) => {
                if (ring.get_parent() != layer) return;
                double scale = 0.4 + 1.4 * Adw.Easing.EASE_OUT_CUBIC.ease(p);
                ring.set_opacity(0.9 * (1.0 - p));
                layer.set_child_transform(ring, centered_transform(cx, cy, LANDING_RIPPLE_SIZE, LANDING_RIPPLE_SIZE, scale, 0.0));
            });
            driver.progress = 0.0;

            var target = new Adw.PropertyAnimationTarget((GLib.Object) driver, "progress");
            var anim = new Adw.TimedAnimation(layer, 0.0, 1.0, 450u, target);
            anim.set_easing(Adw.Easing.LINEAR);
            active_save_animations.add(driver);
            active_save_animations.add(target);
            active_save_animations.add(anim);

            // Unowned - see animate_card_entrance().
            unowned Adw.TimedAnimation a = anim;
            unowned Adw.PropertyAnimationTarget t = target;
            unowned ProgressDriver d = driver;
            anim.done.connect(() => {
                active_save_animations.remove(a);
                active_save_animations.remove(t);
                active_save_animations.remove(d);
                remove_from_fly_layer(ring);
            });
            anim.play();
        }

        // Arrival feedback once the ghost lands: a soft background pulse
        // on the real sidebar row, not a scale pop or a floating copy.
        private void pop_sidebar_saved_row() {
            if (window == null || window.sidebar_view == null) return;

            Gtk.Widget? row = window.sidebar_view.get_item_widget("saved");
            if (row == null) return;

            // The actual fade in/out is a CSS transition on this class (see
            // .save-arrival-pulse in style.css) - just hold it long enough
            // for that transition to play both ways before removing it.
            row.add_css_class("save-arrival-pulse");
            GLib.Timeout.add(350, () => {
                row.remove_css_class("save-arrival-pulse");
                return false;
            });
        }

        private uint get_exit_duration_ms() { return 180u; }

        private void animate_fade(Gtk.Widget widget, double start_opacity, double end_opacity, uint duration, Adw.Easing easing) {
            var target = new Adw.PropertyAnimationTarget((GLib.Object) widget, "opacity");
            var anim = new Adw.TimedAnimation(widget, start_opacity, end_opacity, duration, target);
            anim.set_easing(easing);
            anim.play();
        }

        public void animate_card_exit_and_remove(Gtk.Widget widget, uint delay_ms) {
            if (widget == null) return;

            widget.set_visible(true);
            var opacity_target = new Adw.PropertyAnimationTarget((GLib.Object) widget, "opacity");
            var margin_adapter = new MarginAdapter(widget, 0.0);
            var margin_target = new Adw.PropertyAnimationTarget((GLib.Object) margin_adapter, "offset");

            int end_margin = -12;
            uint duration = get_exit_duration_ms();
            Adw.Easing easing = Adw.Easing.EASE_OUT;

            var anim_opacity = new Adw.TimedAnimation(widget, 1.0, 0.0, duration, opacity_target);
            anim_opacity.set_easing(easing);
            var anim_margin = new Adw.TimedAnimation(widget, 0.0, end_margin, duration, margin_target);
            anim_margin.set_easing(easing);

            if (delay_ms == 0) {
                anim_opacity.play();
                anim_margin.play();
            } else {
                GLib.Timeout.add(delay_ms, () => { anim_opacity.play(); anim_margin.play(); return false; });
            }

            uint total_delay = delay_ms + duration + 30u;
            GLib.Timeout.add(total_delay, () => {
                // If the removed card (or something inside it, e.g. the
                // button that triggered this) held keyboard focus, removing
                // it makes GTK hand focus to another widget - often near the
                // top of the window - and the ScrolledWindow auto-scrolls to
                // keep the newly-focused widget visible. Save/restore the
                // scroll position around the removal so that doesn't jump
                // the whole view back to the top.
                Gtk.ScrolledWindow? scrolled = window != null ? window.main_scrolled : null;
                Gtk.Adjustment? vadj = scrolled != null ? scrolled.get_vadjustment() : null;
                double saved_value = vadj != null ? vadj.get_value() : 0;

                var parent = widget.get_parent();
                // A card appended to a Gtk.FlowBox (e.g. Saved's columns_row)
                // is auto-wrapped in a Gtk.FlowBoxChild - widget.get_parent()
                // returns that wrapper, not the FlowBox itself. Unparenting
                // just the card would leave the now-empty FlowBoxChild
                // occupying a slot, showing as a gap where the card was.
                if (parent is Gtk.FlowBoxChild) {
                    var flow_child = (Gtk.FlowBoxChild) parent;
                    var flow_box = flow_child.get_parent();
                    if (flow_box is Gtk.FlowBox) ((Gtk.FlowBox) flow_box).remove(flow_child);
                    else flow_child.unparent();
                } else if (parent != null && parent is Gtk.Box) {
                    ((Gtk.Box) parent).remove(widget);
                } else {
                    widget.unparent();
                }

                if (vadj != null) {
                    vadj.set_value(saved_value);
                    // A single restore isn't reliable here - GTK's own
                    // focus/layout-driven scroll adjustments after removing
                    // a widget can land across several later frames, not
                    // just synchronously with the removal above. Pin the
                    // adjustment by reverting any change for a short window
                    // after the removal, then let it go.
                    ulong guard_handler = 0;
                    guard_handler = vadj.value_changed.connect(() => {
                        if (Math.fabs(vadj.get_value() - saved_value) > 0.5) {
                            vadj.set_value(saved_value);
                        }
                    });
                    GLib.Timeout.add(400, () => {
                        vadj.disconnect(guard_handler);
                        return false;
                    });
                }
                return false;
            });
        }
    }
}

