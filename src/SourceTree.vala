/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop Project
 */

/**
 * The source of a component Orbylis builds, from its public repository, so that a report can name the code that failed.
 * What a model says about lines is not taken on trust: Feedback only repeats a file and line it can find there, and
 * quotes the line itself.
 */
public class Feedback.SourceTree : Object {
    private const string ORGANIZATION = "https://github.com/orbylis/";
    private const int FOUND_MAX = 30;
    public const int SNIPPET_MAX = 30;

    public string repository { get; construct; }
    public string folder { get; construct; }
    public string commit { get; construct; }

    public SourceTree (string repository, string folder, string commit) {
        Object (repository: repository, folder: folder, commit: commit);
    }

    /** The repository a component is built from, "" when it is not one of ours by name */
    public static string repository_of (string component_id) {
        if (!component_id.has_prefix ("org.orbylis.")) {
            return "";
        }

        var name = component_id.substring (component_id.last_index_of_char ('.') + 1).down ();
        return Regex.match_simple ("^[a-z0-9][a-z0-9-]*$", name) ? "orbylis-" + name : "";
    }

    /** The release tag in an installed version such as "orbylis-files-27.0-13.fc45", "" when there is none */
    public static string tag_of (string version) {
        MatchInfo match;
        try {
            return new Regex ("(\\d+\\.\\d+-\\d+)").match (version, 0, out match) ? match.fetch (1) : "";
        } catch (RegexError e) {
            return "";
        }
    }

    /** The source of the installed release, or the newest there is; null when it cannot be had */
    public static async SourceTree? fetch (string component_id, string version) {
        var repository = repository_of (component_id);
        if (repository == "") {
            return null;
        }

        var cache = Path.build_filename (Environment.get_user_cache_dir (), "orbylis-feedback", "source");
        DirUtils.create_with_parents (cache, 0700);
        var folder = Path.build_filename (cache, repository);
        var tag = tag_of (version);

        if (!FileUtils.test (Path.build_filename (folder, ".git"), FileTest.IS_DIR)) {
            var cloned = yield git ({ "clone", "--quiet", "--depth", "1", ORGANIZATION + repository, folder });
            if (!cloned.ok) {
                return null;
            }
        }

        // The release that is installed when it has a tag, the newest code otherwise
        var fetched = tag != "" ? yield git ({ "-C", folder, "fetch", "--quiet", "--depth", "1", "origin", "refs/tags/" + tag }) : null;
        if (fetched == null || !fetched.ok) {
            fetched = yield git ({ "-C", folder, "fetch", "--quiet", "--depth", "1", "origin", "HEAD" });
        }
        if (fetched.ok) {
            yield git ({ "-C", folder, "reset", "--quiet", "--hard", "FETCH_HEAD" });
        }

        var head = yield git ({ "-C", folder, "rev-parse", "HEAD" });
        return head.ok ? new SourceTree (repository, folder, head.output.strip ()) : null;
    }

    private static async Run.Result git (string[] args) {
        // Never stop to ask for a password: a repository that wants one is not one to read
        string[] argv = { "timeout", "60", "env", "GIT_TERMINAL_PROMPT=0", "git" };
        foreach (unowned var arg in args) {
            argv += arg;
        }

        return yield Run.command (argv);
    }

    /** Lines of the source holding `text`, as "path:line:text" */
    public async string search (string text) {
        if (text.strip () == "") {
            return "";
        }

        var found = yield Run.command ({ "git", "-C", folder, "grep", "-n", "-I", "-F", "-e", text, "--", ".", ":(exclude)po" });
        var lines = found.output.strip ().split ("\n");
        var kept = new StringBuilder ();
        for (int i = 0; i < lines.length && i < FOUND_MAX; i++) {
            kept.append (Diagnostics.clip_line (lines[i])).append_c ('\n');
        }

        return kept.str.strip ();
    }

    // The lines of a file of the source; null for anything outside it
    private string[]? lines_of (string path) {
        if (path.has_prefix ("/") || path.has_prefix ("-") || ".." in path.split ("/") || path.has_prefix (".git/")) {
            return null;
        }

        var full = Path.build_filename (folder, path);
        // A link in a repository can point anywhere
        var real = Posix.realpath (full);
        var root = Posix.realpath (folder);
        if (real == null || root == null || !real.has_prefix (root + "/")) {
            return null;
        }

        try {
            string text;
            FileUtils.get_contents (real, out text);
            return text.split ("\n");
        } catch (FileError e) {
            return null;
        }
    }

    /** `count` numbered lines of `path` from `first` */
    public string read (string path, int first, int count = SNIPPET_MAX) {
        var lines = lines_of (path);
        if (lines == null) {
            return "";
        }

        var text = new StringBuilder ();
        for (int i = int.max (first, 1); i < int.max (first, 1) + count && i <= lines.length; i++) {
            text.append ("%d: %s\n".printf (i, Diagnostics.clip_line (lines[i - 1])));
        }

        return text.str;
    }

    // The files a stack's functions can be in
    private async string[] code_files () {
        var listed = yield Run.command ({
            "git", "-C", folder, "ls-files", "*.vala", "*.c", "*.h", "*.cc", "*.cpp", "*.cxx", "*.hpp"
        });
        return listed.output.strip ().split ("\n");
    }

    private static string snake (string name) {
        var text = new StringBuilder ();
        for (int i = 0; i < name.length; i++) {
            var c = name[i];
            if (c.isupper () && i > 0 && (name[i - 1].islower () || (i + 1 < name.length && name[i + 1].islower ()))) {
                text.append_c ('_');
            }
            text.append_c (c.tolower ());
        }

        return text.str;
    }

    /** A function of the program that is in a crash's stack, and where it starts */
    public class Frame : Object {
        public string symbol { get; set; }
        public string path { get; set; }
        public int line { get; set; }
    }

    private class SourceFile {
        public string path;
        public string[] lines;
    }

    // A class or namespace of a Vala file
    private class Type {
        public SourceFile file;
        public string name;
        // With the namespaces around it, as its C functions are named: "ephy_window"
        public string prefix;
    }

    private static bool is_vala (SourceFile file) {
        return file.path.has_suffix (".vala");
    }

    private GenericArray<Type> types_of (GenericArray<SourceFile> files) {
        var types = new GenericArray<Type> ();
        try {
            var declaration = new Regex ("^\\s*(?:(?:public|private|internal|protected|abstract|sealed|partial)\\s+)*(class|namespace)\\s+([A-Za-z0-9_.]+)");
            foreach (unowned var file in files.data) {
                if (!is_vala (file)) {
                    continue;
                }

                var around = "";
                foreach (unowned var line in file.lines) {
                    MatchInfo match;
                    if (!declaration.match (line, 0, out match)) {
                        continue;
                    }

                    var full = match.fetch (2);
                    if (around != "" && match.fetch (1) == "class" && !full.contains (".")) {
                        full = around + "." + full;
                    }
                    if (match.fetch (1) == "namespace") {
                        around = full;
                    }

                    string[] words = {};
                    foreach (unowned var word in full.split (".")) {
                        words += snake (word);
                    }
                    types.add (new Type () {
                        file = file,
                        name = full.substring (full.last_index_of_char ('.') + 1),
                        prefix = string.joinv ("_", words)
                    });
                }
            }
        } catch (RegexError e) {
            critical ("%s", e.message);
        }

        return types;
    }

    /**
     * Where in the source the program's own frames of `stack` are, for Vala, C and C++. The names in the stack are
     * enough to find them without debug symbols. A library's frame is not found, as its function is not in the source.
     */
    public async GenericArray<Frame> locate (string stack, int most = 4) {
        var symbols = new GenericArray<Symbol> ();
        // Whether the frame is known to be in the program itself rather than in a library
        var own = new GenericArray<string> ();
        try {
            // "#12 0x00000000004215b6 drift_main_window_construct (com.example.Drift + 0x215b6)", without the
            // parenthesis when eu-stack printed it
            var frame_line = new Regex ("^#\\d+\\s+0x[0-9a-f]+\\s+(.+?)(?:\\s+\\(([^()\\s]+) \\+ 0x[0-9a-f]+\\))?(?:\\s+-\\s+\\d+)?\\s*$");
            foreach (unowned var line in stack.split ("\n")) {
                MatchInfo match;
                if (!frame_line.match (line, 0, out match)) {
                    continue;
                }

                var symbol = Symbol.parse (match.fetch (1));
                if (symbol == null || symbol.name == "main" || symbol.name == "_start") {
                    continue;
                }
                var module = match.fetch (2) ?? "";
                symbols.add (symbol);
                own.add (module != "" && !module.contains (".so") ? "program" : "");
            }
        } catch (RegexError e) {
            critical ("%s", e.message);
        }

        var found = new GenericArray<Frame> ();
        if (symbols.length == 0) {
            return found;
        }

        var files = new GenericArray<SourceFile> ();
        foreach (unowned var path in yield code_files ()) {
            var lines = lines_of (path);
            if (lines != null) {
                files.add (new SourceFile () { path = path, lines = lines });
            }
        }
        var types = types_of (files);

        for (int i = 0; i < symbols.length && found.length < most; i++) {
            var symbol = symbols[i];
            Frame? frame = null;
            if (symbol.scopes.length == 0) {
                frame = find_vala (symbol.name, types, own[i] == "program") ?? find_c (symbol.name, files);
            } else {
                frame = find_cpp (symbol, files);
            }
            if (frame != null) {
                frame.symbol = symbol.readable ();
                found.add (frame);
            }
        }

        return found;
    }

    // Vala names a C function after its namespace, class and method (drift_main_window_construct)
    private Frame? find_vala (string name, GenericArray<Type> types, bool in_program) {
        var symbol = name;
        while (symbol.has_prefix ("_")) {
            symbol = symbol.substring (1);
        }

        Type? best = null;
        var best_method = "";
        var best_length = 0;
        foreach (unowned var type in types.data) {
            var part = type.prefix + "_";
            var at = symbol.has_prefix (part) ? 0 : -1;
            // Without the namespace, only for the program's own frames: a library's gtk_window_show is not Ephy.Window's
            if (at < 0 && in_program) {
                part = "_%s_".printf (snake (type.name));
                at = symbol.index_of (part);
            }
            if (at >= 0 && part.length > best_length) {
                best = type;
                best_method = symbol.substring (at + part.length);
                best_length = part.length;
            }
        }

        if (best == null) {
            return null;
        }

        // What Vala adds to a method's name for its C functions
        foreach (unowned var suffix in new string[] { "_co", "_ready", "_finish" }) {
            if (best_method.has_suffix (suffix)) {
                best_method = best_method.substring (0, best_method.length - suffix.length);
            }
        }
        if (best_method.has_prefix ("real_")) {
            best_method = best_method.substring (5);
        }

        var constructor = best_method == "construct" || best_method == "new" || best_method == "constructor";
        var lines = best.file.lines;
        for (int i = 0; i < lines.length; i++) {
            var text = lines[i].strip ();
            if (constructor ? text.has_prefix ("public %s (".printf (best.name)) || text.has_prefix ("construct {")
                            : Regex.match_simple ("(^|\\s)%s \\(".printf (Regex.escape_string (best_method)), text)
                              && (text.has_suffix ("{") || text.has_suffix (",") || text.has_suffix ("("))) {
                return new Frame () { path = best.file.path, line = i + 1 };
            }
        }

        return null;
    }

    // Whether the parenthesis opened on `lines[at]` from `from` is followed by a body rather than ending a statement
    private static bool has_body (string[] lines, int at, int from) {
        var depth = 0;
        var closed = false;
        var start = from;
        for (int i = at; i < lines.length && i < at + 40; i++) {
            unowned var line = lines[i];
            for (int j = start; j < line.length; j++) {
                var c = line[j];
                if (c == '/' && j + 1 < line.length && line[j + 1] == '/') {
                    break;
                }
                if (!closed) {
                    if (c == '(') {
                        depth++;
                    } else if (c == ')') {
                        depth--;
                        closed = depth == 0;
                    }
                } else if (c == '{' || (c == ':' && !line.contains ("::"))) {
                    return true;
                } else if (c == ';' || c == '=' || c == ')' || c == ',') {
                    return false;
                }
            }
            start = 0;
        }

        return false;
    }

    // Where the parenthesis `pattern` ends on is, -1 when the line does not match it
    private static int opening (Regex pattern, string line) {
        MatchInfo match;
        int end = 0;
        return pattern.match (line, 0, out match) && match.fetch_pos (0, null, out end) ? end - 1 : -1;
    }

    private Frame? find_c (string name, GenericArray<SourceFile> files) {
        try {
            // At the start of the line, or after the return type that is
            var definition = new Regex ("^(?:[A-Za-z_][A-Za-z0-9_ \\t*]*[ \\t*])?%s[ \\t]*\\(".printf (Regex.escape_string (name)));
            foreach (unowned var file in files.data) {
                if (is_vala (file)) {
                    continue;
                }

                for (int i = 0; i < file.lines.length; i++) {
                    var from = file.lines[i].contains (name) ? opening (definition, file.lines[i]) : -1;
                    if (from >= 0 && has_body (file.lines, i, from)) {
                        return new Frame () { path = file.path, line = i + 1 };
                    }
                }
            }
        } catch (RegexError e) {
            critical ("%s", e.message);
        }

        return null;
    }

    // "Scope::name (" outside its class, "name (" inside it, or a function of a namespace
    private Frame? find_cpp (Symbol symbol, GenericArray<SourceFile> files) {
        var scope = symbol.scopes[symbol.scopes.length - 1];
        var name = Regex.escape_string (symbol.name);
        try {
            var outside = new Regex ("^\\s*(?:[A-Za-z0-9_:<>,*& \\t]*[*& \\t:])?%s(?:<[^()]*>)?::%s[ \\t]*\\(".printf (Regex.escape_string (scope), name));
            var declared = new Regex ("^\\s*(?:template\\s*<.*>\\s*)?(?:class|struct)\\s+(?:[A-Z_]+\\s+)?%s\\b[^;]*$".printf (Regex.escape_string (scope)));
            var inside = new Regex ("^\\s*(?:[A-Za-z0-9_:<>,*& \\t]*[*& \\t])?%s[ \\t]*\\(".printf (name));
            var namespaced = new Regex ("^\\s*(?:inline\\s+)?namespace\\s+(?:[A-Za-z0-9_]+::)*%s\\b".printf (Regex.escape_string (scope)));

            foreach (unowned var file in files.data) {
                if (is_vala (file)) {
                    continue;
                }

                unowned var lines = file.lines;
                // How deep in the braces of the class, -1 outside it
                var depth = -1;
                var opened = false;
                var in_namespace = false;
                for (int i = 0; i < lines.length; i++) {
                    unowned var line = lines[i];
                    var from = line.contains (symbol.name) ? opening (outside, line) : -1;
                    if (from < 0 && line.contains (symbol.name) && (depth == 1 || in_namespace)) {
                        from = opening (inside, line);
                    }
                    if (from >= 0 && has_body (lines, i, from)) {
                        return new Frame () { path = file.path, line = i + 1 };
                    }

                    in_namespace = in_namespace || namespaced.match (line);
                    if (depth < 0 && declared.match (line)) {
                        depth = 0;
                        opened = false;
                    }
                    if (depth >= 0) {
                        for (int j = 0; j < line.length; j++) {
                            if (line[j] == '{') {
                                depth++;
                                opened = true;
                            } else if (line[j] == '}') {
                                depth--;
                            }
                        }
                        if (opened && depth <= 0) {
                            depth = -1;
                        }
                    }
                }
            }
        } catch (RegexError e) {
            critical ("%s", e.message);
        }

        return null;
    }

    /** A link to a line at the commit that was read */
    private string link (string path, int line) {
        return "[`%s:%d`](%s%s/blob/%s/%s#L%d)".printf (path, line, ORGANIZATION, repository, commit, path, line);
    }

    /** The report's list of frames: what Feedback found itself */
    public string describe (GenericArray<Frame> frames) {
        var text = new StringBuilder ();
        var seen = new GenericSet<string> (str_hash, str_equal);
        foreach (unowned var frame in frames.data) {
            var place = "%s:%d".printf (frame.path, frame.line);
            if (place in seen) {
                continue;
            }
            seen.add (place);
            text.append ("- %s: `%s`\n".printf (link (frame.path, frame.line), frame.symbol));
        }

        return text.str;
    }

    /**
     * The lines a model names as suspect, each "path:line reason". Only files and lines that exist are kept, with the
     * line itself quoted, so that a made-up location never reaches the report.
     */
    public string cite (string suspects) {
        var text = new StringBuilder ();
        var seen = new GenericSet<string> (str_hash, str_equal);
        foreach (unowned var entry in suspects.split ("\n")) {
            MatchInfo match;
            try {
                if (!new Regex ("([A-Za-z0-9_][A-Za-z0-9_./-]*\\.[A-Za-z]+)(?::|#L|, line | line )(\\d+)(?:-\\d+)?(.*)$").match (entry, 0, out match)) {
                    continue;
                }
            } catch (RegexError e) {
                continue;
            }

            var path = match.fetch (1);
            var number = int.parse (match.fetch (2));
            var lines = lines_of (path);
            if (lines == null || number < 1 || number > lines.length || lines[number - 1].strip () == "") {
                continue;
            }

            if ("%s:%d".printf (path, number) in seen) {
                continue;
            }
            seen.add ("%s:%d".printf (path, number));

            var reason = match.fetch (3).strip ();
            while (reason.has_prefix (":") || reason.has_prefix ("-") || reason.has_prefix ("—") || reason.has_prefix ("`")) {
                reason = reason.substring (reason.index_of_nth_char (1)).strip ();
            }
            // A model often gives the line itself as its reason
            var quoted = lines[number - 1].strip ();
            if (reason.replace ("`", "").contains (quoted) || quoted.contains (reason)) {
                reason = "";
            }
            text.append ("- %s: `%s`%s\n".printf (link (path, number), Diagnostics.clip_line (lines[number - 1].strip ()).replace ("`", "'"),
                reason != "" ? " — " + reason : ""));
        }

        return text.str;
    }
}
