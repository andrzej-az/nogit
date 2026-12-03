using NoGit.Fixtures;

namespace NoGit.UI {

    /** Repository selection: groups, favourites and repository list. */
    public class RepoSelectionView : View {

        protected override void configure () {
            configure_repo_selection (builder);
        }

        internal static void configure_repo_selection (Gtk.Builder builder) {
            var repos = SampleData.repositories ();
            var groups_list = builder.get_object ("repo_selection_groups_list") as Gtk.ListBox;
            if (groups_list != null) {
                Widgets.clear_listbox (groups_list);
                int fav_count = 0;
                int orbital_count = 0;
                int ground_count = 0;
                int sandbox_count = 0;
                foreach (var r in repos) {
                    if (r.favorite) {
                        fav_count++;
                    }
                    if (r.group == "Orbital Systems") {
                        orbital_count++;
                    } else if (r.group == "Ground Systems") {
                        ground_count++;
                    } else if (r.group == "Sandbox") {
                        sandbox_count++;
                    }
                }
                string[,] groups = {
                    { "All Repositories", repos.size.to_string (), "sg-repo-symbolic" },
                    { "Favorites", fav_count.to_string (), "" },
                    { "Orbital Systems", orbital_count.to_string (), "sg-folder-symbolic" },
                    { "Ground Systems", ground_count.to_string (), "sg-folder-symbolic" },
                    { "Sandbox", sandbox_count.to_string (), "sg-folder-symbolic" }
                };
                for (int i = 0; i < groups.length[0]; i++) {
                    var row = new Gtk.ListBoxRow ();
                    var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                    if (groups[i, 2] != "") {
                        var img = new Gtk.Image.from_icon_name (groups[i, 2]);
                        img.set_pixel_size (14);
                        box.append (img);
                    } else {
                        box.append (Widgets.make_label ("*", "sg-secondary"));
                    }
                    box.append (Widgets.make_label (groups[i, 0], null, 0.0f, true, Pango.EllipsizeMode.END));
                    box.append (Widgets.make_label (groups[i, 1], "sg-muted"));
                    row.set_child (box);
                    groups_list.append (row);
                }
                Widgets.select_row (groups_list, 0);
            }

            var repos_list = builder.get_object ("repo_selection_list") as Gtk.ListBox;
            if (repos_list != null) {
                Widgets.clear_listbox (repos_list);
                for (int idx = 0; idx < repos.size; idx++) {
                    var repo = repos.get (idx);
                    var row = new Gtk.ListBoxRow ();
                    if (idx % 2 == 1) {
                        row.add_css_class ("sg-row-alt");
                    }
                    var hbox = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
                    var star_lbl = Widgets.make_label (repo.favorite ? "*" : " ", null, 0.5f, false, null, false, 14);
                    star_lbl.set_valign (Gtk.Align.CENTER);
                    hbox.append (star_lbl);

                    var img = new Gtk.Image.from_icon_name ("sg-repo-symbolic");
                    img.set_pixel_size (16);
                    img.set_valign (Gtk.Align.CENTER);
                    hbox.append (img);

                    var col = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
                    col.set_hexpand (true);

                    var top = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                    top.append (Widgets.make_label (repo.name, null, 0.0f, false, Pango.EllipsizeMode.END));
                    top.append (Widgets.make_pill (repo.group, "sg-pill-remote"));
                    top.append (Widgets.make_pill (repo.branch, repo.active ? "sg-pill-head" : "sg-pill-local"));
                    if (repo.ahead > 0 || repo.behind > 0) {
                        string txt;
                        if (repo.ahead > 0 && repo.behind == 0) {
                            txt = "+%d".printf (repo.ahead);
                        } else if (repo.behind > 0 && repo.ahead == 0) {
                            txt = "-%d".printf (repo.behind);
                        } else {
                            txt = "+%d-%d".printf (repo.ahead, repo.behind);
                        }
                        top.append (Widgets.make_pill (txt, "sg-badge-ahead"));
                    }
                    col.append (top);
                    col.append (Widgets.make_label (
                        "%s · %s".printf (repo.path, repo.status),
                        "sg-muted",
                        0.0f,
                        false,
                        Pango.EllipsizeMode.END
                    ));
                    hbox.append (col);
                    row.set_child (hbox);
                    repos_list.append (row);
                }
                Widgets.select_row (repos_list, 0);
            }
        }
    }
}
