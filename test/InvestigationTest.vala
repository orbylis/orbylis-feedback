/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop Project
 */

using Feedback;

const string CATALOG = """{"models":[
 {"id":"small","name":"Small","kind":"chat","debug_rank":10,"download_bytes":1,"fit":{"placement":"gpu"}},
 {"id":"mid","name":"Mid","kind":"coding","debug_rank":20,"download_bytes":2,"fit":{"placement":"gpu"}},
 {"id":"big","name":"Big","kind":"coding","debug_rank":30,"download_bytes":3,"fit":{"placement":"gpu-offload"}},
 {"id":"huge","name":"Huge","kind":"coding","debug_rank":40,"download_bytes":4,"fit":{"placement":"none"}},
 {"id":"draw","name":"Draw","kind":"image","debug_rank":99,"fit":{"placement":"gpu"}},
 {"id":"chatty","name":"Chatty","kind":"chat","fit":{"placement":"gpu"}}
]}""";

GenericSet<string> set_of (string id) {
    var set = new GenericSet<string> (str_hash, str_equal);
    set.add (id);
    return set;
}

void test_model_choice () {
    try {
        var ranked = ModelChoice.rank (CATALOG, set_of ("mid"));
        assert_cmpuint (ranked.length, CompareOperator.EQ, 4);
        assert_cmpstr (ModelChoice.best_installed (ranked).id, CompareOperator.EQ, "mid");
        // "huge" does not run here
        assert_cmpstr (ModelChoice.install_offer (ranked).id, CompareOperator.EQ, "big");
        var full = ModelChoice.rank (CATALOG, set_of ("big"));
        assert_true (ModelChoice.install_offer (full) == null);
        var old = ModelChoice.rank (
            """{"models":[{"id":"c","kind":"coding","fit":{"placement":"gpu"}},{"id":"d","kind":"chat","fit":{"placement":"gpu"}}]}""",
            set_of ("x")
        );
        assert_cmpuint (old.length, CompareOperator.EQ, 1);
        assert_true (ModelChoice.best_installed (old) == null);
    } catch (Error e) {
        error (e.message);
    }
}

void test_claude_events () {
    var tool = AgentEvents.claude ("""{"type":"assistant","session_id":"s1","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"journalctl -b"}}]}}""");
    assert_cmpstr (tool.progress, CompareOperator.EQ, "Bash: journalctl -b");
    assert_cmpstr (tool.session_id, CompareOperator.EQ, "s1");
    var done = AgentEvents.claude ("""{"type":"result","subtype":"success","is_error":false,"session_id":"s1","result":"","structured_output":{"type":"question","question":"When?"}}""");
    assert_true (Reply.parse (done.answer).is_question);
    var failed = AgentEvents.claude ("""{"type":"result","is_error":true,"result":"Not logged in"}""");
    assert_cmpstr (failed.error, CompareOperator.EQ, "Not logged in");
    assert_cmpstr (AgentEvents.claude ("not json").answer, CompareOperator.EQ, "");
}

void test_codex_events () {
    assert_cmpstr (AgentEvents.codex ("""{"type":"thread.started","thread_id":"t9"}""").session_id, CompareOperator.EQ, "t9");
    var command = AgentEvents.codex ("""{"type":"item.started","item":{"type":"command_execution","command":"coredumpctl list"}}""");
    assert_cmpstr (command.progress, CompareOperator.EQ, "coredumpctl list");
    var wrapped = AgentEvents.codex ("""{"type":"item.started","item":{"type":"command_execution","command":"/usr/bin/bash -lc 'coredumpctl info 7'"}}""");
    assert_cmpstr (wrapped.progress, CompareOperator.EQ, "coredumpctl info 7");
    var answer = AgentEvents.codex ("""{"type":"item.completed","item":{"type":"agent_message","text":"{\"type\":\"report\",\"what_happened\":\"x\"}"}}""");
    assert_false (Reply.parse (answer.answer).is_question);
    var failed = AgentEvents.codex ("""{"type":"turn.failed","error":{"message":"quota"}}""");
    assert_cmpstr (failed.error, CompareOperator.EQ, "quota");
}

private void test_log_lines () {
    var files = "org.orbylis.files";
    assert_true (Feedback.Diagnostics.mentions ("Dec 24 08:00:00 pc org.orbylis.files[12]: broke", files));
    assert_true (Feedback.Diagnostics.mentions ("Dec 24 08:00:00 pc org.orbylis.files[12]: broke", files));
    assert_true (Feedback.Diagnostics.mentions ("Dec 24 08:00:00 pc systemd[1]: app-flatpak-org.orbylis.files-9.scope: Failed", files));
    assert_false (Feedback.Diagnostics.mentions ("Dec 24 08:00:00 pc podman[12]: createFiles=abc, files=3", files));
    assert_cmpint (Feedback.Diagnostics.clip_line (string.nfill (5000, 'a')).length, CompareOperator.LT, 400);
}

private void test_crash_record () {
    var found = new GenericArray<string> ();
    var run = new StringBuilder ();
    var core = "\x01MR(app:12): GLib-GIO-ERR\x01\x01MRtop.App:12): GLib-GIO-ERROR **: 08:59:09.3: Settings schema 'x' is not installed\x01"
        + "(com.example.App:12): GLib-GIO-ERROR **: 08:59:09.3: Settings schema 'x' is not installed\x01%s:%d: assertion failed: %s\x01"
        + "thread 'main' pani";
    // Cut in the middle of a message, as two reads would
    Feedback.CrashRecord.scan (core.data, run, found);
    Feedback.CrashRecord.scan ("cked at src/main.rs:4: no\x01".data, run, found);
    assert_cmpint (found.length, CompareOperator.EQ, 2);
    assert_true (found[0].has_prefix ("(com.example.App:12): GLib-GIO-ERROR"));
    assert_cmpstr (found[1], CompareOperator.EQ, "thread 'main' panicked at src/main.rs:4: no");

    var entry = new Json.Object ();
    entry.set_string_member ("COREDUMP_SIGNAL_NAME", "SIGABRT");
    entry.set_string_member ("COREDUMP_EXE", "/usr/bin/app");
    entry.set_string_member ("COREDUMP_TID", "7");
    entry.set_string_member ("COREDUMP_ENVIRON", "API_TOKEN=secret\nG_DEBUG=fatal-warnings\nHOME=/home/sam");
    entry.set_string_member ("COREDUMP_PACKAGE_JSON",
        """{"libc.so.6":{"name":"glibc","version":"2.42"},"libother.so":{"name":"other","version":"1"}}""");
    entry.set_string_member ("COREDUMP_PROC_MAPS",
        "1-2 r-xp 0 0:1 1 /usr/lib64/libc.so.6\n2-3 r-xp 0 0:1 2 /opt/hook/libhook.so\n3-4 r--p 0 0:1 3 /home/sam/letter.txt");
    entry.set_string_member ("COREDUMP_OPEN_FDS", "0:/dev/null\npos:\t0\n\n1:/home/sam/letter.txt\npos:\t0");
    entry.set_string_member ("MESSAGE", "Process 7 dumped core.\n\nModule libc.so.6 from rpm glibc\n"
        + "Stack trace of thread 9:\n#0  poll (libc.so.6 + 0x1)\nStack trace of thread 7:\n#0  abort (libc.so.6 + 0x2)");
    var text = Feedback.CrashRecord.format (entry, { "gave up" }, "last words", "", 3);
    assert_true (text.contains ("crashed 3 times"));
    assert_true (text.contains ("gave up"));
    assert_true (text.contains ("last words"));
    assert_true (text.index_of ("abort (libc") < text.index_of ("poll (libc"));
    assert_true (text.contains ("libc.so.6: glibc 2.42"));
    assert_false (text.contains ("other 1"));
    assert_true (text.contains ("G_DEBUG=fatal-warnings"));
    assert_false (text.contains ("secret"));
    assert_true (text.contains ("/opt/hook/libhook.so"));
    assert_true (text.contains ("Open files: 2"));
    assert_false (text.contains ("letter.txt"));

    // A sandboxed program's threads are numbered from 1, and its stacks name whole paths
    entry.set_string_member ("MESSAGE", "Stack trace of thread 2:\n#0  n/a (/usr/lib64/libc.so.6 + 0x2)\n"
        + "Stack trace of thread 5:\n#0  poll (libc.so.6 + 0x1)");
    text = Feedback.CrashRecord.format (entry, {}, "", "", 1);
    assert_true (text.contains ("crashed:\n#0  n/a"));
    assert_true (text.contains ("libc.so.6: glibc 2.42"));
}

private void test_what_is_known () {
    var local = Feedback.CrashRecord.installed_from ("/home/sam/build/app", "", "");
    assert_true (local.contains ("local build"));
    assert_cmpstr (Feedback.CrashRecord.installed_from ("/app/bin/web", "org.orbylis.web", ""), CompareOperator.EQ, "the Flatpak org.orbylis.web");
    assert_cmpstr (Feedback.CrashRecord.installed_from ("/usr/bin/mutter", "", "mutter-50-1"), CompareOperator.EQ, "the OS package mutter-50-1");

    var brief = new Feedback.Brief () { component_name = "Drift", installed_as = "a Flatpak 1.0", area = "Pantheon desktop" };
    assert_true (brief.description ().contains ("Installed as: a Flatpak 1.0\nArea: Pantheon desktop"));

    assert_cmpstr (Feedback.CrashRecord.first_thread ("PID 7 - core\nTID 7:\n#0  0x1 abort\n    /s/a.c:3\nTID 8:\n#0  0x2 poll\n"), CompareOperator.EQ, "#0  0x1 abort\n    /s/a.c:3\n");
}

/* A GLib fixture: a folder for the source to be in */
private string scratch;

private void scratch_up () {
    try {
        scratch = DirUtils.make_tmp ("source-XXXXXX");
    } catch (FileError e) {
        error ("%s", e.message);
    }
}

private void scratch_down () {
    DirUtils.remove (scratch);
}

private void test_source () {
    assert_cmpstr (Feedback.SourceTree.repository_of ("org.orbylis.Drift"), CompareOperator.EQ, "orbylis-drift");
    assert_cmpstr (Feedback.SourceTree.repository_of ("org.gnome.Papers"), CompareOperator.EQ, "");
    assert_cmpstr (Feedback.SourceTree.tag_of ("orbylis-files-27.0-13.fc45"), CompareOperator.EQ, "27.0-13");

    try {
        var folder = scratch;
        DirUtils.create (Path.build_filename (folder, "src"), 0700);
        var file = Path.build_filename (folder, "src", "A.vala");
        FileUtils.set_contents (file, "class A {\n    settings = new Settings (id);\n}\n");
        FileUtils.symlink ("/etc/hostname", Path.build_filename (folder, "src", "B.vala"));
        var source = new Feedback.SourceTree ("orbylis-a", folder, "abc");

        var cited = source.cite ("src/A.vala:2 no schema\nsrc/A.vala:99 made up\nsrc/Nope.vala:1 made up\n"
            + "../../etc/passwd.txt:1 outside\nsrc/B.vala:1 a link out");
        assert_cmpstr (cited, CompareOperator.EQ, "- [`src/A.vala:2`](https://github.com/orbylis/orbylis-a/blob/abc/src/A.vala#L2): "
            + "`settings = new Settings (id);` — no schema\n");
        assert_false (source.cite ("src/A.vala:2 settings = new Settings (id);").contains ("—"));

        FileUtils.unlink (Path.build_filename (folder, "src", "B.vala"));
        FileUtils.unlink (file);
        DirUtils.remove (Path.build_filename (folder, "src"));
    } catch (Error e) {
        assert_not_reached ();
    }
}

private void put (string name, string text) throws Error {
    FileUtils.set_contents (Path.build_filename (scratch, name), text);
}

private void git (string[] args) throws Error {
    string[] argv = { "git", "-C", scratch };
    foreach (unowned var arg in args) {
        argv += arg;
    }
    new Subprocess.newv (argv, SubprocessFlags.STDOUT_SILENCE).wait_check ();
}

private GenericArray<Feedback.SourceTree.Frame> located (Feedback.SourceTree source, string stack) {
    var loop = new MainLoop ();
    GenericArray<Feedback.SourceTree.Frame>? found = null;
    source.locate.begin (stack, 10, (object, result) => {
        found = source.locate.end (result);
        loop.quit ();
    });
    loop.run ();
    return found;
}

private string searched (Feedback.SourceTree source, string text) {
    var loop = new MainLoop ();
    var found = "";
    source.search.begin (text, (object, result) => {
        found = source.search.end (result);
        loop.quit ();
    });
    loop.run ();
    return found;
}

private string places (GenericArray<Feedback.SourceTree.Frame> frames) {
    var text = new StringBuilder ();
    foreach (unowned var frame in frames.data) {
        text.append ("%s %s:%d\n".printf (frame.symbol, frame.path, frame.line));
    }
    return text.str;
}

private void test_symbols () {
    var symbol = Feedback.Symbol.parse ("_ZN6WebKit25WebLocalFrameLoaderClient13committedLoadEPN7WebCore14DocumentLoaderE");
    assert_cmpstr (symbol.readable (), CompareOperator.EQ, "WebKit::WebLocalFrameLoaderClient::committedLoad");
    assert_cmpstr (Feedback.Symbol.parse ("_ZN3App6WindowC2Ev").readable (), CompareOperator.EQ, "App::Window::Window");
    assert_cmpstr (Feedback.Symbol.parse ("_ZN3App6WindowD0Ev").readable (), CompareOperator.EQ, "App::Window::~Window");
    assert_cmpstr (Feedback.Symbol.parse ("_ZNK3WTF6VectorINS_6StringELm0ELb1EE2atEm").readable (), CompareOperator.EQ, "WTF::Vector::at");
    assert_cmpstr (Feedback.Symbol.parse ("_ZL5startv").readable (), CompareOperator.EQ, "start");
    assert_cmpstr (Feedback.Symbol.parse ("_ZN12_GLOBAL__N_14stopEv").readable (), CompareOperator.EQ, "stop");
    assert_cmpstr (Feedback.Symbol.parse ("void App::List<int>::add(int const&) const [clone .cold]").readable (), CompareOperator.EQ, "App::List::add");
    assert_cmpstr (Feedback.Symbol.parse ("ephy_window_real_show.part.0.lto_priv.0").readable (), CompareOperator.EQ, "ephy_window_real_show");
    assert_null (Feedback.Symbol.parse ("_ZN3App6WindowplEi"));
    assert_null (Feedback.Symbol.parse ("n/a"));
}

private void test_frames () {
    try {
        put ("window.vala", "namespace Ephy {\npublic sealed class Window : Gtk.Window {\n    public override void show () {\n    }\n}\n}\n");
        put ("plain.c", "static void run_it (int a);\n\nstatic void\nrun_it (int a)\n{\n  run_it (a);\n}\n\nint quick (void) { return 0; }\n");
        put ("list.cpp", "class List {\n  void add(int);\n  int size() const { return 0; }\n};\n\nvoid List::add(int a)\n{\n}\n\nList::List()\n    : a(0)\n{\n}\n");
        put ("page.blp", "Gtk.Box page {}\n");
        put ("meson.build", "project('page')\n");
        git ({ "init", "--quiet" });
        git ({ "add", "-A" });

        var source = new Feedback.SourceTree ("orbylis-a", scratch, "abc");
        var frames = located (source,
            "#0  0x0000000000000001 gtk_window_show (libgtk-4.so.1 + 0x1)\n"
            + "#1  0x0000000000000002 ephy_window_real_show.part.0 (libephymain.so + 0x2)\n"
            + "#2  0x0000000000000003 run_it (libapp.so + 0x3)\n"
            + "#3  0x0000000000000004 quick (app + 0x4)\n"
            + "#4  0x0000000000000005 _ZN4List3addEi (libapp.so + 0x5)\n"
            + "#5  0x0000000000000006 _ZNK4List4sizeEv (libapp.so + 0x6)\n"
            + "#6  0x0000000000000007 List::List()\n");
        assert_cmpstr (places (frames), CompareOperator.EQ, "ephy_window_real_show window.vala:3\n"
            + "run_it plain.c:4\nquick plain.c:9\nList::add list.cpp:6\nList::size list.cpp:3\nList::List list.cpp:10\n");

        assert_true (searched (source, "override void show").has_prefix ("window.vala:3:"));
        assert_true (searched (source, "return 0").contains ("plain.c:9:"));
        assert_true (searched (source, "Gtk.Box").has_prefix ("page.blp:1:"));
        assert_true (source.read ("meson.build", 1).contains ("project('page')"));
        assert_true (source.read ("page.blp", 1).contains ("Gtk.Box"));

        Process.spawn_sync (null, { "rm", "-rf", Path.build_filename (scratch, ".git") }, null, SpawnFlags.SEARCH_PATH, null);
        foreach (unowned var name in new string[] { "window.vala", "plain.c", "list.cpp", "page.blp", "meson.build" }) {
            FileUtils.unlink (Path.build_filename (scratch, name));
        }
    } catch (Error e) {
        error ("%s", e.message);
    }
}

private void test_web () {
    var web = new Feedback.WebSearch ();
    var html = "<h2 class=\"result__title\"><a rel=\"nofollow\" class=\"result__a\" href=\"https://example.org/a?id=1&amp;x=2\">A <b>fix</b></a></h2>"
        + "<a class=\"result__snippet\" href=\"https://example.org\">It doesn&#x27;t <b>work</b></a>"
        + "<h2 class=\"result__title\"><a class=\"result__a\" href=\"https://duckduckgo.com/y.js?ad=1\">Ad</a></h2>"
        + "<h2 class=\"result__title\"><a class=\"result__a\" href=\"//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.net%2Fb\">B</a></h2>";
    assert_cmpstr (web.results (html), CompareOperator.EQ,
        "A fix\nhttps://example.org/a?id=1&x=2\nIt doesn't work\n\nB\nhttps://example.net/b");
    assert_cmpstr (web.results ("<p>anomaly</p>"), CompareOperator.EQ, "Nothing was found.");

    foreach (unowned var near in new string[] { "127.0.0.1", "10.0.0.1", "192.168.1.1", "100.100.1.1", "169.254.1.1",
                                                 "0.0.0.0", "::1", "fd00::1", "fe80::1", "::ffff:127.0.0.1" }) {
        assert_false (Feedback.WebSearch.is_public (new InetAddress.from_string (near)));
    }
    assert_true (Feedback.WebSearch.is_public (new InetAddress.from_string ("93.184.216.34")));
    assert_true (Feedback.WebSearch.is_public (new InetAddress.from_string ("2606:4700::1111")));

    var loop = new MainLoop ();
    var said = "";
    web.read.begin ("https://example.org/a?id=1&x=2&secret=abc", 100, null, (object, result) => {
        said = web.read.end (result);
        loop.quit ();
    });
    loop.run ();
    assert_true (said.has_prefix ("Only a link"));

    assert_cmpstr (Feedback.WebSearch.query_of ("a\nb"), CompareOperator.EQ, "a b");
    assert_cmpstr (Feedback.WebSearch.page_text ("<head><title>t</title></head><body><nav>menu</nav><p>One &amp; two</p><script>x()</script></body>"),
        CompareOperator.EQ, "One & two");

    var brief = new Feedback.Brief ();
    assert_true (Feedback.Investigator.source_instructions (brief, true).contains ("Do not ask"));
    brief.source = new Feedback.SourceTree ("orbylis-a", "/nowhere", "abc");
    assert_true (Feedback.Investigator.source_instructions (brief, true).contains ("orbylis-a is already downloaded"));
    assert_true (Feedback.Investigator.source_instructions (brief, false).contains ("Do not ask"));
}

private void test_who_investigated () {
    assert_cmpstr (Feedback.Investigator.ran_on ("Qwen3.5 9B", "qwen3.5-9b", "local"), CompareOperator.EQ, "Qwen3.5 9B (`qwen3.5-9b`), run on this computer");
    var paired = Feedback.Investigator.ran_on ("Qwen4", "shed:qwen4", "paired:Sam's PC");
    assert_cmpstr (paired, CompareOperator.EQ, "Qwen4 (`qwen4`), run on a paired computer");
    var claude = Feedback.AgentEvents.claude ("{\"type\":\"assistant\",\"message\":{\"model\":\"claude-x\",\"content\":[]}}");
    assert_cmpstr (claude.model, CompareOperator.EQ, "claude-x");
}

public int main (string[] args) {
    Test.add_func ("/report/who", test_who_investigated);
    Test.add_func ("/crash/known", test_what_is_known);
    Test.add_func ("/crash/record", test_crash_record);
    Test.init (ref args);
    var source = new TestSuite ("source");
    source.add (new TestCase ("cite", scratch_up, test_source, scratch_down));
    source.add (new TestCase ("frames", scratch_up, test_frames, scratch_down));
    TestSuite.get_root ().add_suite ((owned) source);
    Test.add_func ("/crash/symbols", test_symbols);
    Test.add_func ("/web/search", test_web);
    Test.add_func ("/logs/lines", test_log_lines);
    Test.add_func ("/models/choice", test_model_choice);
    Test.add_func ("/agents/claude", test_claude_events);
    Test.add_func ("/agents/codex", test_codex_events);
    return Test.run ();
}
