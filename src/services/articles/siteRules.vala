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
using Gee;

/**
 * Where a site keeps its article: hand-written XPath rules for about 1,800 sites, bundled in
 * data/resources/site_rules.txt (see tools/update_site_rules.py). The reader's extractor
 * uses them when guessing finds too little, since many are out of date.
 */
public class SiteRules : GLib.Object {
    private const string DATA_FILE = "resources/site_rules.txt";

    public class PageLink : GLib.Object {
        public string xpath;
        // Only follow the link on pages where this matches.
        public string? condition;
    }

    private class Replacement : GLib.Object {
        public string find;
        public string with;
    }

    public Gee.ArrayList<string> body = new Gee.ArrayList<string>();
    public Gee.ArrayList<string> title = new Gee.ArrayList<string>();
    public Gee.ArrayList<string> author = new Gee.ArrayList<string>();
    public Gee.ArrayList<string> date = new Gee.ArrayList<string>();
    public Gee.ArrayList<PageLink> single_page_links = new Gee.ArrayList<PageLink>();
    public Gee.ArrayList<PageLink> next_page_links = new Gee.ArrayList<PageLink>();
    public string? lazy_image_attribute = null;
    private Gee.ArrayList<string> strip = new Gee.ArrayList<string>();
    private Gee.ArrayList<string> strip_names = new Gee.ArrayList<string>();
    private Gee.ArrayList<string> strip_image_sources = new Gee.ArrayList<string>();
    private Gee.ArrayList<Replacement> replacements = new Gee.ArrayList<Replacement>();

    // Host -> its unparsed lines. Extraction runs on several threads.
    private static Gee.HashMap<string, string>? sections = null;
    private static GLib.Mutex sections_mutex = GLib.Mutex();

    // The rules for a page's site, or null if there are none.
    public static SiteRules? for_page(string url, string html) {
        string host = UrlUtils.extract_host_from_url(url).down();
        if (host.has_prefix("www.")) host = host.substring(4);
        if (host.length == 0) return null;

        string? section = null;
        sections_mutex.lock();
        if (sections == null) sections = load_sections();
        section = sections.get(host);
        // A name starting with a dot is for every subdomain: ".blogspot.com".
        int dot = 0;
        while (section == null && (dot = host.index_of(".", dot)) >= 0) {
            section = sections.get(host.substring(dot));
            dot++;
        }
        // Germany's Ippen papers (Merkur, FR, ...) share one site design.
        if (section == null && html.contains("id-SiteBEEPWrap")) section = sections.get("fingerprint.ippen.media");
        sections_mutex.unlock();
        return section != null ? new SiteRules.parse(section) : null;
    }

    private static Gee.HashMap<string, string> load_sections() {
        var result = new Gee.HashMap<string, string>();
        string? path = DataPathsUtils.find_data_file(DATA_FILE) ?? DataPathsUtils.find_data_file("site_rules.txt");
        string text = "";
        try {
            if (path == null || !GLib.FileUtils.get_contents(path, out text)) return result;
        } catch (GLib.FileError e) {
            warning("Could not read the reader view's site rules: %s", e.message);
            return result;
        }
        foreach (string section in text.split("\n\n")) {
            if (!section.has_prefix("[")) continue;
            int end = section.index_of("]\n");
            if (end > 0) result.set(section.substring(1, end - 1), section.substring(end + 2));
        }
        return result;
    }

    // One "name<TAB>value" per line.
    public SiteRules.parse(string section) {
        PageLink? last_link = null;
        foreach (string line in section.split("\n")) {
            string[] parts = line.split("\t");
            if (parts.length < 2) continue;
            string value = parts[1];
            switch (parts[0]) {
                case "body": body.add(value); break;
                case "title": title.add(value); break;
                case "author": author.add(value); break;
                case "date": date.add(value); break;
                case "strip": strip.add(value); break;
                case "strip_id_or_class": strip_names.add(value); break;
                case "strip_image_src": strip_image_sources.add(value); break;
                case "src_lazy_load_attr": lazy_image_attribute = value; break;
                case "single_page_link":
                    last_link = new PageLink() { xpath = value };
                    single_page_links.add(last_link);
                    break;
                case "next_page_link":
                    last_link = new PageLink() { xpath = value };
                    next_page_links.add(last_link);
                    break;
                case "if_page_contains":
                    if (last_link != null) last_link.condition = value;
                    break;
                case "replace":
                    if (value.length > 0) replacements.add(new Replacement() { find = value, with = parts.length > 2 ? parts[2] : "" });
                    break;
            }
        }
    }

    public string prepare_html(string html) {
        string result = html;
        foreach (var r in replacements) result = result.replace(r.find, r.with);
        return result;
    }

    // Removes what the site's rules call clutter: ads, related stories, newsletter boxes.
    public void strip_clutter(Xml.Doc* doc) {
        var doomed = new Gee.HashSet<void*>();
        foreach (string xpath in strip) {
            each_match(doc, xpath, (node) => {
                if (node->type == Xml.ElementType.ELEMENT_NODE) doomed.add((void*) node);
            });
        }
        Xml.Node* root = doc->get_root_element();
        if (root != null) remove_clutter(root, doomed);
    }

    private void remove_clutter(Xml.Node* parent, Gee.HashSet<void*> doomed) {
        Xml.Node* next = null;
        for (Xml.Node* n = parent->children; n != null; n = next) {
            next = n->next;
            if (n->type != Xml.ElementType.ELEMENT_NODE) continue;
            if (n->name != "body" && (doomed.contains((void*) n) || has_stripped_name(n))) {
                n->unlink();
                delete n;
            } else {
                remove_clutter(n, doomed);
            }
        }
    }

    private bool has_stripped_name(Xml.Node* n) {
        if (strip_names.size > 0) {
            string cls = n->get_prop("class") ?? "";
            string id = n->get_prop("id") ?? "";
            if (cls.length > 0 || id.length > 0) {
                foreach (string name in strip_names) {
                    if (cls.contains(name) || id.contains(name)) return true;
                }
            }
        }
        if (strip_image_sources.size > 0 && n->name == "img") {
            string src = n->get_prop("src") ?? "";
            foreach (string part in strip_image_sources) {
                if (src.contains(part)) return true;
            }
        }
        return false;
    }

    // Moves what `xpath` matches out of the page into a new <div>, null if nothing does.
    // The caller frees it.
    public static Xml.Node* take_matches(Xml.Doc* doc, string xpath) {
        var matches = new Gee.HashSet<void*>();
        var in_order = new Gee.ArrayList<void*>();
        each_match(doc, xpath, (node) => {
            if (node->type != Xml.ElementType.ELEMENT_NODE) return;
            if (matches.add((void*) node)) in_order.add((void*) node);
        });
        if (in_order.size == 0) return null;

        Xml.Node* holder = doc->new_node(null, "div");
        foreach (void* p in in_order) {
            Xml.Node* node = (Xml.Node*) p;
            // A match inside another match moves along with it.
            bool nested = false;
            for (Xml.Node* a = node->parent; a != null && !nested; a = a->parent) nested = matches.contains((void*) a);
            if (nested) continue;
            node->unlink();
            holder->add_child(node);
        }
        return holder;
    }

    // The first non-empty text any of the rules finds.
    public static string? first_text(Xml.Doc* doc, Gee.List<string> xpaths) {
        foreach (string xpath in xpaths) {
            string? found = null;
            each_match(doc, xpath, (node) => {
                if (found != null) return;
                string text = stripHtmlUtils.strip_html(node->get_content() ?? "").strip();
                if (text.length > 0) found = text;
            }, (text) => {
                string clean = stripHtmlUtils.strip_html(text).strip();
                if (clean.length > 0) found = clean;
            });
            if (found != null) return found;
        }
        return null;
    }

    // The address of the first link rule that applies to this page, null if none does.
    public static string? find_link(Xml.Doc* doc, Gee.List<PageLink> links, string page_url) {
        foreach (var link in links) {
            if (link.condition != null) {
                bool applies = false;
                each_match(doc, link.condition, (node) => { applies = true; });
                if (!applies) continue;
            }
            string? address = null;
            each_match(doc, link.xpath, (node) => {
                if (address != null) return;
                address = node->type == Xml.ElementType.ELEMENT_NODE ? (node->get_prop("href") ?? "") : (node->get_content() ?? "");
            }, (text) => { address = text; });
            if (address == null || address.strip().length == 0) continue;
            try {
                string resolved = GLib.Uri.resolve_relative(page_url, address.strip(), GLib.UriFlags.NONE);
                if (UrlUtils.is_http_url(resolved)) return resolved;
            } catch (GLib.Error e) {
            }
        }
        return null;
    }

    private delegate void NodeFunc(Xml.Node* node);
    private delegate void TextFunc(string text);

    // Rules can match nodes or, with functions like substring-after(), give a text.
    private static void each_match(Xml.Doc* doc, string xpath, NodeFunc on_node, TextFunc? on_text = null) {
        var context = new Xml.XPath.Context(doc);
        Xml.XPath.Object* result = context.eval_expression(xpath);
        if (result == null) return;
        if (result->type == Xml.XPath.ObjectType.NODESET && result->nodesetval != null) {
            for (int i = 0; i < result->nodesetval->length(); i++) on_node(result->nodesetval->item(i));
        } else if (result->type == Xml.XPath.ObjectType.STRING && on_text != null && result->stringval != null) {
            on_text(result->stringval);
        }
        delete result;
    }
}
