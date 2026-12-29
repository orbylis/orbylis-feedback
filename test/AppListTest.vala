/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop Project
 */

using Feedback.AppList;

GenericSet<string> preinstalled () {
    return parse_preinstall ("# defaults\n\norg.gnome.Papers\norg.orbylis.web\n");
}

GenericSet<string> from_orbylis () {
    return parse_origins ("com.valvesoftware.Steam\torbylis\norg.xodusgaming.nexus\tflathub\n");
}

void test_preinstall_list () {
    var apps = preinstalled ();
    assert_true (apps.contains ("org.gnome.Papers"));
    assert_true (apps.contains ("org.orbylis.web"));
    assert_cmpuint (apps.length, CompareOperator.EQ, 2);
}

void test_sources () {
    assert_true (origin_of ("/var/lib/flatpak/exports/share/applications/a.desktop") == Origin.FLATPAK);
    assert_true (origin_of ("/home/x/.local/share/flatpak/exports/share/applications/a.desktop") == Origin.FLATPAK);
    assert_true (origin_of ("/usr/share/applications/htop.desktop") == Origin.IMAGE);
    assert_true (origin_of ("/home/x/.local/share/applications/webapp.desktop") == Origin.OTHER);
}

void test_flatpak_apps () {
    assert_true (should_list ("org.orbylis.quill", Origin.FLATPAK, true, preinstalled (), from_orbylis ()));
    // Captive Network Assistant is hidden from the launcher
    assert_true (should_list ("org.orbylis.capnet-assist", Origin.FLATPAK, false, preinstalled (), from_orbylis ()));
    assert_true (should_list ("org.gnome.Papers", Origin.FLATPAK, true, preinstalled (), from_orbylis ()));
    // From the Orbylis source, so ours to fix
    assert_true (should_list ("com.valvesoftware.Steam", Origin.FLATPAK, true, preinstalled (), from_orbylis ()));
    assert_false (should_list ("org.xodusgaming.nexus", Origin.FLATPAK, true, preinstalled (), from_orbylis ()));
}

void test_image_and_user_apps () {
    assert_true (should_list ("htop", Origin.IMAGE, true, preinstalled (), from_orbylis ()));
    assert_false (should_list ("some-helper", Origin.IMAGE, false, preinstalled (), from_orbylis ()));
    assert_false (should_list ("org.orbylis.web.WebApp_1", Origin.OTHER, true, preinstalled (), from_orbylis ()));
}

private void test_crashed () {
    var ids = new GenericSet<string> (str_hash, str_equal);
    ids.add ("org.orbylis.web");
    var programs = new HashTable<string, string> (str_hash, str_equal);
    programs["org.orbylis.files"] = "org.orbylis.files";

    assert_cmpstr (Feedback.AppList.crashed ("/app/bin/web", "org.orbylis.web", "", ids, programs), CompareOperator.EQ, "org.orbylis.web");
    assert_cmpstr (Feedback.AppList.crashed ("/app/bin/steam", "com.valvesoftware.Steam", "", ids, programs), CompareOperator.EQ, "");
    assert_cmpstr (Feedback.AppList.crashed ("/usr/bin/org.orbylis.files", "", "orbylis-files", ids, programs), CompareOperator.EQ, "org.orbylis.files");
    programs["bash"] = "scripted";
    assert_cmpstr (Feedback.AppList.crashed ("/usr/bin/bash", "", "bash", ids, programs), CompareOperator.EQ, "");
    assert_cmpstr (Feedback.AppList.crashed ("/usr/bin/gala", "", "orbylis-gala", ids, programs), CompareOperator.EQ, "gala");
    assert_cmpstr (Feedback.AppList.crashed ("/usr/bin/mutter", "", "mutter", ids, programs), CompareOperator.EQ, "");
    assert_cmpstr (Feedback.AppList.crashed ("/home/sam/build/org.orbylis.files", "", "", ids, programs), CompareOperator.EQ, "");
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/crashes/which", test_crashed);
    Test.add_func ("/app-list/preinstall", test_preinstall_list);
    Test.add_func ("/app-list/sources", test_sources);
    Test.add_func ("/app-list/flatpak", test_flatpak_apps);
    Test.add_func ("/app-list/image", test_image_and_user_apps);
    return Test.run ();
}
