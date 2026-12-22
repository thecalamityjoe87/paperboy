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

namespace Paperboy {
    // Lays a widget's children out in one row of equal columns, or stacked when
    // the columns would be narrower than `min_column`.
    //
    // Goes by the space there is, unlike Gtk.FlowBox, which goes by how wide the
    // children would like to be and so wraps early around long text. A
    // Gtk.CustomLayout for the reason given in FixedSizeLayoutUtils.
    public class ColumnsLayoutUtils : GLib.Object {
        public static void apply(Gtk.Widget container, int min_column, int spacing) {
            container.set_data<int>("columns-min", min_column);
            container.set_data<int>("columns-spacing", spacing);
            container.set_layout_manager(new Gtk.CustomLayout(request_mode_func, measure_func, allocate_func));
        }

        // The width of each column, or 0 when `count` of them don't fit in `width`.
        public static int column_width(int width, int count, int min_column, int spacing) {
            if (count <= 0) return 0;
            int column = (width - spacing * (count - 1)) / count;
            return column >= min_column ? column : 0;
        }

        private static Gtk.SizeRequestMode request_mode_func(Gtk.Widget widget) {
            return Gtk.SizeRequestMode.HEIGHT_FOR_WIDTH;
        }

        // How many children are shown, and the least width any of them can take.
        private static int count_shown(Gtk.Widget widget, out int widest_minimum) {
            int count = 0;
            widest_minimum = 0;
            for (var child = widget.get_first_child(); child != null; child = child.get_next_sibling()) {
                if (!child.should_layout()) continue;
                int minimum;
                child.measure(Gtk.Orientation.HORIZONTAL, -1, out minimum, null, null, null);
                widest_minimum = int.max(widest_minimum, minimum);
                count++;
            }
            return count;
        }

        private static void measure_func(Gtk.Widget widget, Gtk.Orientation orientation, int for_size,
                                          out int minimum, out int natural,
                                          out int minimum_baseline, out int natural_baseline) {
            minimum_baseline = -1;
            natural_baseline = -1;
            int spacing = widget.get_data<int>("columns-spacing");
            int widest_minimum;
            int count = count_shown(widget, out widest_minimum);
            int min_column = int.max(widget.get_data<int>("columns-min"), widest_minimum);
            int wide = count > 0 ? min_column * count + spacing * (count - 1) : 0;
            if (orientation == Gtk.Orientation.HORIZONTAL) {
                minimum = widest_minimum;
                natural = wide;
                return;
            }

            int width = for_size >= 0 ? for_size : wide;
            int column = column_width(width, count, min_column, spacing);
            int height = 0;
            for (var child = widget.get_first_child(); child != null; child = child.get_next_sibling()) {
                if (!child.should_layout()) continue;
                int child_height;
                child.measure(Gtk.Orientation.VERTICAL, column > 0 ? column : width, out child_height, null, null, null);
                height = column > 0 ? int.max(height, child_height) : height + child_height;
            }
            if (column == 0 && count > 1) height += spacing * (count - 1);
            // Pictures would like the height of the whole image, which is more than there's room for.
            minimum = height;
            natural = height;
        }

        private static void allocate_func(Gtk.Widget widget, int width, int height, int baseline) {
            int spacing = widget.get_data<int>("columns-spacing");
            int widest_minimum;
            int count = count_shown(widget, out widest_minimum);
            int column = column_width(width, count, int.max(widget.get_data<int>("columns-min"), widest_minimum), spacing);
            bool right_to_left = widget.get_direction() == Gtk.TextDirection.RTL;
            int offset = 0;
            for (var child = widget.get_first_child(); child != null; child = child.get_next_sibling()) {
                if (!child.should_layout()) continue;
                if (column > 0) {
                    child.allocate_size({ right_to_left ? width - offset - column : offset, 0, column, height }, -1);
                    offset += column + spacing;
                } else {
                    int child_height;
                    child.measure(Gtk.Orientation.VERTICAL, width, out child_height, null, null, null);
                    child.allocate_size({ 0, offset, width, child_height }, -1);
                    offset += child_height + spacing;
                }
            }
        }
    }
}
