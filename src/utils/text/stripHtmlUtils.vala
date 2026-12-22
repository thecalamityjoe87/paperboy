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

/*
 * Utility for stripping HTML and decoding common entities.
 * Extracted from articleWindow to be reusable across the project.
 */

public class stripHtmlUtils {
    // Appends the character for a numeric entity, or the entity text
    // unchanged if it isn't a valid code point.
    private static void append_code_point(StringBuilder result, int64 code_point, string entity) {
        if (code_point > 0 && code_point <= 0x10FFFF) {
            result.append_unichar((unichar)code_point);
        } else {
            result.append(entity);
        }
    }


    // Strips <script> and <style> blocks (including their contents) from
    // `s`. Used before any text search over raw HTML - a bundled script can
    // easily contain a stray "<p" or "</p>"-looking substring (template
    // literals, minified JS) that would otherwise get mistaken for real
    // markup.
    private static string strip_script_and_style(string s) {
        try {
            // Regex literals are compiled once (thread-safely); this runs for every feed item
            return /<(script|style)[^>]*>.*?<\/\1>/is.replace(s, -1, 0, "");
        } catch (Error e) {
            return s;
        }
    }

    public static string strip_html(string s) {
        string out_str = strip_script_and_style(s);

        // Decode named HTML entities first
        out_str = out_str.replace("&amp;", "&");
        out_str = out_str.replace("&lt;", "<");
        out_str = out_str.replace("&gt;", ">");
        out_str = out_str.replace("&quot;", "\"");
        out_str = out_str.replace("&#39;", "'");
        out_str = out_str.replace("&apos;", "'");
        out_str = out_str.replace("&nbsp;", " ");
        out_str = out_str.replace("&mdash;", "—");
        out_str = out_str.replace("&ndash;", "–");
        out_str = out_str.replace("&hellip;", "…");
        out_str = out_str.replace("&rsquo;", "'");
        out_str = out_str.replace("&lsquo;", "'");
        out_str = out_str.replace("&rdquo;", "\"");
        out_str = out_str.replace("&ldquo;", "\"");
        out_str = out_str.replace("&tilde;", "~");
        // Letter+tilde entities (Spanish/Portuguese names like "El Niño") -
        // some feeds embed these as stray named entities inside <title> that
        // aren't valid XML entities, so libxml2 leaves them as literal text.
        out_str = out_str.replace("&ntilde;", "ñ");
        out_str = out_str.replace("&Ntilde;", "Ñ");
        out_str = out_str.replace("&atilde;", "ã");
        out_str = out_str.replace("&Atilde;", "Ã");
        out_str = out_str.replace("&otilde;", "õ");
        out_str = out_str.replace("&Otilde;", "Õ");

        // Second pass for double-encoded entities (e.g., &amp;mdash; → &mdash; → —)
        out_str = out_str.replace("&mdash;", "—");
        out_str = out_str.replace("&ndash;", "–");
        out_str = out_str.replace("&hellip;", "…");
        out_str = out_str.replace("&rsquo;", "'");
        out_str = out_str.replace("&lsquo;", "'");
        out_str = out_str.replace("&rdquo;", "\"");
        out_str = out_str.replace("&ldquo;", "\"");
        out_str = out_str.replace("&nbsp;", " ");
        out_str = out_str.replace("&tilde;", "~");

        // Convert &amp;#123; → &#123;
        while (out_str.index_of("&amp;#") >= 0)
            out_str = out_str.replace("&amp;#", "&#");
        while (out_str.index_of("&AMP;#") >= 0)
            out_str = out_str.replace("&AMP;#", "&#");

        // Decode numeric entities (hex + decimal) in one pass each. Entities
        // outside the valid code point range are left as-is.
        try {
            out_str = /&#[xX]([0-9a-fA-F]+);/.replace_eval(out_str, -1, 0, 0, (m, result) => {
                string hex_str = m.fetch(1);
                int64 code_point = -1;
                // More than 6 hex digits can't be a code point and would overflow
                if (hex_str.length <= 6) {
                    code_point = 0;
                    for (int i = 0; i < hex_str.length; i++) {
                        char c = hex_str[i];
                        code_point *= 16;
                        if (c >= '0' && c <= '9') code_point += (c - '0');
                        else if (c >= 'a' && c <= 'f') code_point += (c - 'a' + 10);
                        else if (c >= 'A' && c <= 'F') code_point += (c - 'A' + 10);
                    }
                }
                append_code_point(result, code_point, m.fetch(0));
                return false;
            });

            out_str = /&#([0-9]+);/.replace_eval(out_str, -1, 0, 0, (m, result) => {
                string dec_str = m.fetch(1);
                // More than 7 digits can't be a code point and could overflow
                int64 code_point = dec_str.length <= 7 ? int64.parse(dec_str) : -1;
                append_code_point(result, code_point, m.fetch(0));
                return false;
            });

        } catch (RegexError e) {
            // Fallback manual replacements
            out_str = out_str.replace("&#x27;", "'");
            out_str = out_str.replace("&#X27;", "'");
            out_str = out_str.replace("&#x22;", "\"");
            out_str = out_str.replace("&#X22;", "\"");
            out_str = out_str.replace("&#x2d;", "-");
            out_str = out_str.replace("&#X2D;", "-");
            out_str = out_str.replace("&#45;", "-");
            out_str = out_str.replace("&#8216;", "'");
            out_str = out_str.replace("&#8217;", "'");
            out_str = out_str.replace("&#039;", "'");
            out_str = out_str.replace("&#8220;", "\"");
            out_str = out_str.replace("&#8221;", "\"");
            out_str = out_str.replace("&#8230;", "…");
        }

        // Remove zero-width characters
        out_str = out_str.replace("&#x200B;", "");
        out_str = out_str.replace("&#X200B;", "");
        out_str = out_str.replace("&#8203;", "");
        out_str = out_str.replace("\u200B", "");
        out_str = out_str.replace("\uFEFF", "");

        // Strip tags
        var sb = new StringBuilder();
        bool intag = false;
        for (int i = 0; i < out_str.length; i++) {
            char c = out_str[i];
            if (c == '<') { intag = true; continue; }
            if (c == '>') { intag = false; continue; }
            if (!intag) sb.append_c(c);
        }
        out_str = sb.str;

        // Normalize whitespace
        out_str = out_str.replace("\n", " ").replace("\r", " ").replace("\t", " ");

        // Normalize common smart quotes to ASCII equivalents so we don't
        // end up with control/encoding artifacts in plain text output.
        out_str = out_str.replace("\u2019", "'");
        out_str = out_str.replace("\u2018", "'");
        out_str = out_str.replace("\u201C", "\"");
        out_str = out_str.replace("\u201D", "\"");

        // Remove C0 control characters (0x00-0x1F) except common whitespace
        // characters (TAB, LF, CR). This filters out stray low-value bytes
        // that appear as weird symbols in the UI.
        var clean_sb = new StringBuilder();
        for (int i = 0; i < out_str.length; i++) {
            uint code = (uint) out_str[i];
            if (code == 9 || code == 10 || code == 13) {
                clean_sb.append_c((char) code);
            } else if (code >= 0x20) {
                clean_sb.append_c((char) code);
            } else {
                // skip the control character
            }
        }
        out_str = clean_sb.str;

        // Collapse multiple spaces
        while (out_str.index_of("  ") >= 0)
            out_str = out_str.replace("  ", " ");

        return out_str.strip();
    }

    // Safer attribute extractor (handles whitespace). Also handles unquoted
    // attribute values (e.g. <meta name=description content="...">) - valid
    // HTML5 as long as the value has no whitespace/quotes/'>' in it, and used
    // in the wild (usatoday.com serves its name/property meta attributes
    // this way, though content= there happens to still be quoted).
    public static string extract_attr(string tag, string attr) {
        int ai = tag.index_of(attr + "=");
        if (ai < 0) return "";

        ai += attr.length + 1;
        if (ai >= tag.length) return "";

        // Skip whitespace before the value
        int q = ai;
        while (q < tag.length && (tag[q] == ' ' || tag[q] == '\t'))
            q++;

        if (q >= tag.length) return "";

        char quote = tag[q];
        if (quote != '"' && quote != '\'') {
            // Unquoted value: runs until whitespace, '>' or '/' (self-close).
            int start = q;
            int end = start;
            while (end < tag.length && tag[end] != ' ' && tag[end] != '\t' && tag[end] != '>' && tag[end] != '/')
                end++;
            if (end <= start) return "";
            return tag.substring(start, end - start);
        }

        int qstart = q + 1;
        int qend = tag.index_of_char(quote, qstart);
        if (qend <= qstart) return "";

        return tag.substring(qstart, qend - qstart);
    }

    private const int SNIPPET_LENGTH = 280;
    private const string[] DESCRIPTION_META = { "og:description", "description", "twitter:description" };
    private const string[] IMAGE_META = { "og:image", "twitter:image", "twitter:image:src" };

    // The page's own description, or "" - never its first paragraph, which can be a menu or a notice.
    public static string page_description(string html) {
        return truncate_snippet(strip_html(meta_content(strip_script_and_style(html), DESCRIPTION_META)).strip(), SNIPPET_LENGTH);
    }

    // The address of the page's main picture, or "".
    public static string page_image(string html) {
        return strip_html(meta_content(strip_script_and_style(html), IMAGE_META)).strip();
    }

    // The content of the first <meta> with one of these names or properties, or "".
    private static string meta_content(string html, string[] keys) {
        string lower = html.down();
        int pos = 0;
        while ((pos = lower.index_of("<meta", pos)) >= 0) {
            int end = lower.index_of(">", pos);
            if (end < 0) break;
            string tag = html.substring(pos, end - pos + 1);

            // Compare the attribute's value, not a quoted literal: some sites
            // (e.g. usatoday.com) leave it unquoted, which is valid HTML5.
            if (extract_attr(tag, "name").down() in keys || extract_attr(tag, "property").down() in keys) {
                string content = extract_attr(tag, "content").strip();
                if (content.length > 0) return content;
            }
            pos = end + 1;
        }
        return "";
    }

    public static string extract_snippet_from_html(string raw_html) {
        // Strip scripts/styles from the whole document first - a bundled
        // script containing a stray "<p"/"</p>"-looking substring would
        // otherwise get picked up by the fallback search below and return
        // garbled JS instead of an actual paragraph.
        string html = strip_script_and_style(raw_html);
        string description = meta_content(html, DESCRIPTION_META);
        if (description.length > 0) return truncate_snippet(strip_html(description), SNIPPET_LENGTH);

        string lower = html.down();
        // Fallback: first <p>...</p>
        int p1 = lower.index_of("<p");
        if (p1 >= 0) {
            int p1end = lower.index_of(">", p1);
            if (p1end > p1) {
                int p2 = lower.index_of("</p>", p1end);
                if (p2 > p1end) {
                    string inner = html.substring(p1end + 1, p2 - (p1end + 1));
                    return truncate_snippet(strip_html(inner), SNIPPET_LENGTH);
                }
            }
        }

        return "";
    }

    // maxlen is in bytes.
    public static string truncate_snippet(string s, int maxlen) {
        if (s.length <= maxlen) return s;
        int end = maxlen - 1;
        // Not in the middle of a character
        while (end > 0 && ((uint8) s[end] & 0xC0) == 0x80) end--;
        return s.substring(0, end) + "…";
    }
}
