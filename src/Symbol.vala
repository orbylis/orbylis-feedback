/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop Project
 */

/**
 * A function's name as a crash's stack has it: plain for C and Vala, mangled or demangled for C++. The image has no
 * c++filt, so mangled names are read here, as far as naming the class and the function.
 */
public class Feedback.Symbol : Object {
    // The namespaces and classes around a C++ function; empty for C and Vala
    public string[] scopes;
    public string name { get; set; default = ""; }

    /** How it is written in the report */
    public string readable () {
        return scopes.length == 0 ? name : string.joinv ("::", scopes) + "::" + name;
    }

    /** null when the name cannot be read for certain */
    public static Symbol? parse (string raw) {
        var text = raw.strip ();
        if (text.has_prefix ("_Z")) {
            return mangled (text);
        }

        if (text.contains ("::") || text.contains ("(")) {
            return demangled (text);
        }

        // gcc's clones: ".part.0", ".isra.0", ".cold"
        var dot = text.index_of_char ('.');
        if (dot > 0) {
            text = text.substring (0, dot);
        }

        if (!is_identifier (text)) {
            return null;
        }

        return new Symbol () { name = text };
    }

    private static bool is_identifier (string text) {
        return Regex.match_simple ("^~?[A-Za-z_][A-Za-z0-9_]*$", text);
    }

    // The length-prefixed name at `at`, which is moved past it; null when there is none
    private static string? source_name (string text, ref int at) {
        var length = 0;
        while (at < text.length && text[at].isdigit () && length < 10000) {
            length = length * 10 + text[at].digit_value ();
            at++;
        }

        if (length == 0 || at + length > text.length) {
            return null;
        }

        var name = text.substring (at, length);
        at += length;
        return name;
    }

    // Past the template arguments that start at `at`; false when their end is not found
    private static bool skip_template (string text, ref int at) {
        var depth = 0;
        while (at < text.length) {
            var c = text[at];
            if (c.isdigit ()) {
                if (source_name (text, ref at) == null) {
                    return false;
                }
                continue;
            }

            if (c == 'L') {
                // A literal, "Li5E": its digits are not a length
                var end = text.index_of_char ('E', at);
                if (end < 0) {
                    return false;
                }
                at = end + 1;
            } else if (c == 'S' && at + 1 < text.length && "tsabiod".index_of_char (text[at + 1]) >= 0) {
                at += 2;
            } else if (c == 'S' || c == 'T' || c == 'A') {
                var end = text.index_of_char ('_', at);
                if (end < 0) {
                    return false;
                }
                at = end + 1;
            } else {
                if (c == 'I' || c == 'N' || c == 'F' || c == 'J' || c == 'X') {
                    depth++;
                } else if (c == 'E') {
                    depth--;
                }
                at++;
            }

            if (depth == 0) {
                return true;
            }
        }

        return false;
    }

    private static Symbol? mangled (string text) {
        var at = 2;
        if (at < text.length && text[at] == 'L') {
            at++;
        }

        if (at >= text.length) {
            return null;
        }

        if (text[at] != 'N') {
            var plain = source_name (text, ref at);
            return plain != null && is_identifier (plain) ? new Symbol () { name = plain } : null;
        }

        at++;
        while (at < text.length && "rVKRO".index_of_char (text[at]) >= 0) {
            at++;
        }

        string[] parts = {};
        while (at < text.length && text[at] != 'E') {
            var c = text[at];
            if (c.isdigit ()) {
                var part = source_name (text, ref at);
                if (part == null) {
                    return null;
                }
                if (!part.has_prefix ("_GLOBAL__N")) {
                    parts += part;
                }
            } else if (c == 'I') {
                if (!skip_template (text, ref at)) {
                    return null;
                }
            } else if (c == 'B') {
                // An ABI tag
                at++;
                if (source_name (text, ref at) == null) {
                    return null;
                }
            } else if (text.substring (at).has_prefix ("St")) {
                parts += "std";
                at += 2;
            } else if ((c == 'C' || c == 'D') && at + 1 < text.length && text[at + 1].isdigit () && parts.length > 0) {
                // Constructor or destructor
                parts += (c == 'D' ? "~" : "") + parts[parts.length - 1];
                at += 2;
                break;
            } else {
                // An operator or a back reference: not a name to search for
                return null;
            }
        }

        if (parts.length == 0 || !is_identifier (parts[parts.length - 1])) {
            return null;
        }

        var symbol = new Symbol () { name = parts[parts.length - 1] };
        symbol.scopes = parts[0:parts.length - 1];
        return symbol;
    }

    // "void WebKit::Loader<int>::load(WebCore::Frame*) const [clone .cold]"
    private static Symbol? demangled (string text) {
        var plain = text.replace ("(anonymous namespace)::", "");
        var kept = new StringBuilder ();
        var depth = 0;
        for (int i = 0; i < plain.length; i++) {
            var c = plain[i];
            if (c == '<') {
                depth++;
            } else if (c == '>') {
                depth--;
            } else if (depth == 0) {
                if (c == '(') {
                    break;
                }
                // What comes before a space is the return type
                if (c == ' ') {
                    kept.truncate (0);
                } else {
                    kept.append_c (c);
                }
            }
        }

        var parts = kept.str.split ("::");
        if (parts.length == 0 || !is_identifier (parts[parts.length - 1])) {
            return null;
        }

        var symbol = new Symbol () { name = parts[parts.length - 1] };
        symbol.scopes = parts[0:parts.length - 1];
        return symbol;
    }
}
