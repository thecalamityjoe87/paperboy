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

namespace Paperboy {
    // Asks the backend for podcast data without overwhelming it: a few requests at a
    // time, none for a while after it says there are too many, and saved answers
    // when it can't be reached. Use from the main thread.
    public class PodcastRequestQueue : GLib.Object {
        private const int MAX_RUNNING = 3;
        private const int64 DEFAULT_PAUSE_SECONDS = 30;
        private const int64 MAX_PAUSE_SECONDS = 5 * 60;
        private const uint TOO_MANY_REQUESTS = 429;

        // `root` is null if there's no answer at all, not even a saved one. `fresh` is
        // false if there should have been a newer one.
        public delegate void AnswerCallback(Json.Node? root, bool fresh);

        private class Request {
            public string url;
            // How long a saved answer is good for. 0 never saves it.
            public int64 max_age;
            public bool saved_only;
            public AnswerCallback callback;
        }

        private AnswerCache saved = new AnswerCache("podcasts");
        private Gee.LinkedList<Request> waiting = new Gee.LinkedList<Request>();
        private int running = 0;
        private int64 paused_until = 0;

        // The backend recently said it's getting too many requests.
        public bool is_busy() {
            return GLib.get_monotonic_time() < paused_until;
        }

        public bool has_fresh(string url, int64 max_age) {
            return saved.is_fresh(url, max_age);
        }

        public void ask(string url, int64 max_age, bool saved_only, owned AnswerCallback callback) {
            var request = new Request();
            request.url = url;
            request.max_age = max_age;
            request.saved_only = saved_only;
            request.callback = (owned) callback;
            if (saved_only || (max_age > 0 && saved.is_fresh(url, max_age))) {
                answer_from_saved(request, !saved_only);
                return;
            }
            waiting.add(request);
            run_next();
        }

        private void run_next() {
            while (running < MAX_RUNNING && waiting.size > 0) {
                var request = waiting.poll_head();
                if (is_busy()) answer_from_saved(request, false);
                else send(request);
            }
        }

        private void send(Request request) {
            running++;
            var options = new HttpClientUtils.RequestOptions().with_json_headers();
            HttpClientUtils.get_default().fetch_async(request.url, options, (response) => {
                running--;
                if (response.is_success() && response.body != null) {
                    finish(request, response.get_body_string());
                } else {
                    GLib.warning("PodcastRequestQueue: HTTP error %u for %s", response.status_code, request.url);
                    if (response.status_code == TOO_MANY_REQUESTS) pause(response.get_header("retry-after"));
                    answer_from_saved(request, false);
                }
                run_next();
            });
        }

        private void pause(string? retry_after) {
            int64 seconds = retry_after != null ? int64.parse(retry_after) : 0;
            if (seconds <= 0) seconds = DEFAULT_PAUSE_SECONDS;
            paused_until = GLib.get_monotonic_time() + int64.min(seconds, MAX_PAUSE_SECONDS) * 1000000;
        }

        // Long shows have big lists, so reading, saving and parsing them stays off the main thread.
        private void finish(Request request, string body) {
            new GLib.Thread<void*>("podcast-answer", () => {
                var root = parse(body);
                if (root != null && request.max_age > 0) saved.store(request.url, body);
                else if (root == null) root = parse(saved.load(request.url));
                deliver(request, root, root != null);
                return null;
            });
        }

        private void answer_from_saved(Request request, bool fresh) {
            new GLib.Thread<void*>("podcast-saved", () => {
                var root = request.max_age > 0 ? parse(saved.load(request.url)) : null;
                deliver(request, root, fresh && root != null);
                return null;
            });
        }

        private static void deliver(Request request, Json.Node? root, bool fresh) {
            GLib.Idle.add(() => {
                // Let go of here, since it can hold on to widgets.
                var callback = (owned) request.callback;
                callback(root, fresh);
                return GLib.Source.REMOVE;
            });
        }

        private static Json.Node? parse(string? body) {
            if (body == null) return null;
            try {
                return Json.from_string(body);
            } catch (GLib.Error e) {
                GLib.warning("PodcastRequestQueue: %s", e.message);
                return null;
            }
        }
    }
}
