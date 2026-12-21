/* Tests for the tray icon's menu: the DBusMenu replies trays read, clicks that
 * race with an update, and how TrayManager picks and labels headlines. Nothing
 * here connects to D-Bus. */

using Managers;
using Paperboy;

string clicked;

TrayMenuItem item(string label) {
    return new TrayMenuItem(label, label, () => { clicked = label; });
}

Gee.ArrayList<TrayMenuItem> menu_of(string joined) {
    var items = new Gee.ArrayList<TrayMenuItem>();
    foreach (string s in joined.split(",")) {
        if (s == "-") items.add(new TrayMenuItem.divider());
        else if (s.has_prefix("#")) items.add(new TrayMenuItem(s.substring(1)));
        else items.add(item(s));
    }
    return items;
}

GLib.Variant layout(TrayMenu menu, string[] names = {}, int depth = -1) {
    uint32 revision;
    GLib.Variant result;
    try {
        menu.get_layout(0, depth, names, out revision, out result);
    } catch (GLib.Error e) {
        assert_not_reached();
    }
    return result;
}

int id_at(TrayMenu menu, int index) {
    return layout(menu).get_child_value(2).get_child_value(index).get_variant().get_child_value(0).get_int32();
}

GLib.Variant properties_at(TrayMenu menu, int index, string[] names = {}) {
    return layout(menu, names).get_child_value(2).get_child_value(index).get_variant().get_child_value(1);
}

void click(TrayMenu menu, int id) throws GLib.Error {
    clicked = "";
    menu.event(id, "clicked", new GLib.Variant.int32(0), 0);
    while (GLib.MainContext.default().iteration(false)) { }
}

void test_layout() {
    var menu = new TrayMenu();
    assert_true(menu.set_items(menu_of("#My Feed,a_b,-,Quit")));
    var root = layout(menu);
    assert_cmpstr(root.get_type_string(), GLib.CompareOperator.EQ, "(ia{sv}av)");
    assert_cmpint((int) root.get_child_value(2).n_children(), GLib.CompareOperator.EQ, 4);
    assert_cmpstr(root.get_child_value(1).lookup_value("children-display", null).get_string(), GLib.CompareOperator.EQ, "submenu");

    assert_false(properties_at(menu, 0).lookup_value("enabled", null).get_boolean());
    assert_true(properties_at(menu, 1).lookup_value("enabled", null).get_boolean());
    assert_cmpstr(properties_at(menu, 1).lookup_value("label", null).get_string(), GLib.CompareOperator.EQ, "a__b");
    assert_cmpstr(properties_at(menu, 2).lookup_value("type", null).get_string(), GLib.CompareOperator.EQ, "separator");
    assert_cmpint((int) layout(menu, {}, 0).get_child_value(2).n_children(), GLib.CompareOperator.EQ, 0);
}

void test_property_filter() {
    var menu = new TrayMenu();
    menu.set_items(menu_of("a"));
    var properties = properties_at(menu, 0, { "type", "children-display" });
    assert_cmpint((int) properties.n_children(), GLib.CompareOperator.EQ, 1);
    assert_nonnull(properties.lookup_value("type", null));
}

void test_group_properties() {
    var menu = new TrayMenu();
    menu.set_items(menu_of("a,b"));
    GLib.Variant all, some;
    try {
        menu.get_group_properties({}, {}, out all);
        menu.get_group_properties({ id_at(menu, 1), 999 }, { "label" }, out some);
    } catch (GLib.Error e) {
        assert_not_reached();
    }
    assert_cmpstr(all.get_type_string(), GLib.CompareOperator.EQ, "a(ia{sv})");
    assert_cmpint((int) all.n_children(), GLib.CompareOperator.EQ, 2);
    assert_cmpint((int) some.n_children(), GLib.CompareOperator.EQ, 1);
}

void test_unchanged_menu_is_not_an_update() {
    var menu = new TrayMenu();
    int updates = 0;
    menu.layout_updated.connect(() => { updates++; });
    assert_true(menu.set_items(menu_of("a,-,Quit")));
    assert_false(menu.set_items(menu_of("a,-,Quit")));
    assert_true(menu.set_items(menu_of("b,-,Quit")));
    assert_cmpint(updates, GLib.CompareOperator.EQ, 2);
}

// The menu can change between it being drawn and being clicked.
void test_click_after_update_runs_clicked_item() {
    var menu = new TrayMenu();
    menu.set_items(menu_of("old,Quit"));
    int old_id = id_at(menu, 0);
    menu.set_items(menu_of("new,old,Quit"));
    try {
        click(menu, old_id);
        assert_cmpstr(clicked, GLib.CompareOperator.EQ, "old");
        click(menu, id_at(menu, 0));
        assert_cmpstr(clicked, GLib.CompareOperator.EQ, "new");
        menu.event(id_at(menu, 2), "hovered", new GLib.Variant.int32(0), 0);
        assert_cmpstr(clicked, GLib.CompareOperator.EQ, "new");
    } catch (GLib.Error e) {
        assert_not_reached();
    }
    bool failed = false;
    try {
        click(menu, 999);
    } catch (GLib.Error e) {
        failed = true;
    }
    assert_true(failed);
}

void test_opening_can_update() {
    var menu = new TrayMenu();
    menu.set_items(menu_of("a"));
    string next = "a";
    menu.opening.connect(() => { menu.set_items(menu_of(next)); });
    try {
        assert_false(menu.about_to_show(0));
        next = "b";
        assert_true(menu.about_to_show(0));
    } catch (GLib.Error e) {
        assert_not_reached();
    }
}

// --- Headlines ----------------------------------------------------------

RssArticleCache.CachedArticle cached(string title, string? published, string? url = null) {
    var a = RssArticleCache.CachedArticle();
    a.title = title;
    a.url = url ?? "https://x.example/" + title;
    a.published_date = published;
    a.feed_url = "f";
    return a;
}

void test_activation_token_waits_to_be_taken() {
    var item = new TrayItem("icon", "");
    assert_null(item.take_activation_token());
    try {
        item.provide_xdg_activation_token("refresh");
        item.provide_xdg_activation_token("open");
        assert_cmpstr(item.take_activation_token(), GLib.CompareOperator.EQ, "open");
        assert_null(item.take_activation_token());
        item.provide_xdg_activation_token("");
        assert_null(item.take_activation_token());
    } catch (GLib.Error e) {
        assert_not_reached();
    }
}

void test_change_icon() {
    var item = new TrayItem("plain", "");
    int updates = 0;
    item.new_icon.connect(() => { updates++; });
    item.change_icon("dot");
    assert_true(item.icon_name == "dot" && updates == 1);
    // A second notification leaves the dot as it is.
    item.change_icon("dot");
    assert_true(updates == 1);
    item.change_icon("plain");
    assert_true(item.icon_name == "plain" && updates == 2);
}

void test_pick_headlines() {
    var all = new Gee.ArrayList<RssArticleCache.CachedArticle?>();
    all.add(cached("old", "1000"));
    all.add(cached("undated", null));
    all.add(cached("newest", "3000"));
    all.add(cached("read", "4000"));
    all.add(cached("elsewhere", "5000"));
    all.add(cached("middle", "2000"));
    all.add(cached("middle", "2500", "https://x.example/copy"));
    var wanted = new Gee.HashSet<string>();
    foreach (var a in all) if (a.title != "elsewhere") wanted.add(UrlUtils.normalize_article_url(a.url));
    string read = UrlUtils.normalize_article_url("https://x.example/read");

    string joined = "";
    foreach (var a in TrayManager.pick_headlines(all, wanted, (url) => { return url == read; }, 3)) joined += a.title + ",";
    assert_cmpstr(joined, GLib.CompareOperator.EQ, "newest,middle,old,");
}

void test_headline_label() {
    assert_cmpstr(TrayManager.headline_label("Title", "BBC"), GLib.CompareOperator.EQ, "Title · BBC");
    assert_cmpstr(TrayManager.headline_label("Title", null), GLib.CompareOperator.EQ, "Title");
    string label = TrayManager.headline_label(string.nfill(200, 'x').replace("x", "é"), "BBC");
    assert_true(label.validate());
    assert_true(label.has_suffix("… · BBC"));
    assert_cmpint(label.char_count(), GLib.CompareOperator.EQ, 70);
}

int main(string[] args) {
    GLib.Test.init(ref args);
    GLib.Test.add_func("/tray/menu/layout", test_layout);
    GLib.Test.add_func("/tray/menu/property-filter", test_property_filter);
    GLib.Test.add_func("/tray/menu/group-properties", test_group_properties);
    GLib.Test.add_func("/tray/menu/unchanged", test_unchanged_menu_is_not_an_update);
    GLib.Test.add_func("/tray/menu/click-after-update", test_click_after_update_runs_clicked_item);
    GLib.Test.add_func("/tray/menu/opening", test_opening_can_update);
    GLib.Test.add_func("/tray/item/activation-token", test_activation_token_waits_to_be_taken);
    GLib.Test.add_func("/tray/item/change-icon", test_change_icon);
    GLib.Test.add_func("/tray/headlines/pick", test_pick_headlines);
    GLib.Test.add_func("/tray/headlines/label", test_headline_label);
    return GLib.Test.run();
}
