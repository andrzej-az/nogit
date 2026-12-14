using NoGit.UI;
using NoGit.App;
using NoGit.Fixtures;

namespace NoGitTests {

    public static string? _cli_bin_path = null;


    public static int count_listbox_rows (Gtk.ListBox listbox) {
        int count = 0;
        var row = listbox.get_first_child ();
        while (row != null) {
            if (row is Gtk.ListBoxRow) {
                count++;
            }
            row = row.get_next_sibling ();
        }
        return count;
    }


    public static Gtk.Button? find_button_by_name (Gtk.Widget root, string name) {
        if (root is Gtk.Button && root.get_name () == name) {
            return (Gtk.Button) root;
        }
        for (var ch = root.get_first_child (); ch != null; ch = ch.get_next_sibling ()) {
            var found = find_button_by_name (ch, name);
            if (found != null) {
                return found;
            }
        }
        return null;
    }


    public static void run_git (string dir, string subcmd) throws GLib.Error {
        int st;
        string out_s, err_s;
        Process.spawn_command_line_sync ("git -C %s %s".printf (Shell.quote (dir), subcmd), out out_s, out err_s, out st);
        if (st != 0) {
            error ("git %s failed: %s", subcmd, err_s);
        }
    }


    public static string git_out (string dir, string subcmd) throws GLib.Error {
        int st;
        string out_s, err_s;
        Process.spawn_command_line_sync ("git -C %s %s".printf (Shell.quote (dir), subcmd), out out_s, out err_s, out st);
        if (st != 0) {
            error ("git %s failed: %s", subcmd, err_s);
        }
        return out_s.strip ();
    }


    public static bool menu_contains_label (GLib.MenuModel menu, string label) {
        for (int i = 0; i < menu.get_n_items (); i++) {
            string? item_label = null;
            menu.get_item_attribute (i, GLib.Menu.ATTRIBUTE_LABEL, "s", out item_label);
            if (item_label == label) {
                return true;
            }
            var sec = menu.get_item_link (i, GLib.Menu.LINK_SECTION);
            if (sec != null && menu_contains_label (sec, label)) {
                return true;
            }
            var sub = menu.get_item_link (i, GLib.Menu.LINK_SUBMENU);
            if (sub != null && menu_contains_label (sub, label)) {
                return true;
            }
        }
        return false;
    }


}
