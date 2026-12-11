using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * The Standard window's repository button (Stage 11.6): a popover with the recent repositories
     * (switch on click, "Open in New Window" on the icon) and "Open Repository…".
     */
    public class RepoSwitcher : GLib.Object {

        /** Binds the button in `builder` to `vm`'s label and attaches the popover. */
        public static void attach (Gtk.Builder builder, Gtk.Window window, RepositorySwitcherViewModel vm) {
            var label = builder.get_object ("standard_repo_switcher_label") as Gtk.Label;
            if (label != null) {
                vm.bind_property ("label", label, "label", GLib.BindingFlags.SYNC_CREATE);
            }
            attach_popover (builder, window, vm, vm.services);
        }

        /** Binds the switcher button for an empty main window (recent repos + Open Repository…). */
        public static void attach_empty (Gtk.Builder builder, Gtk.Window window, AppServices? services) {
            var label = builder.get_object ("standard_repo_switcher_label") as Gtk.Label;
            if (label != null) {
                label.set_label (_("No repository"));
            }
            attach_popover (builder, window, null, services);
        }

        private static void attach_popover (
            Gtk.Builder builder,
            Gtk.Window window,
            RepositorySwitcherViewModel? vm,
            AppServices? services
        ) {
            var btn = builder.get_object ("standard_repo_switcher_btn") as Gtk.MenuButton;
            if (btn == null) {
                return;
            }
            var pop = new Gtk.Popover ();
            pop.add_css_class ("sg-repo-switcher");
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            box.set_margin_top (6);
            box.set_margin_bottom (6);
            box.set_margin_start (6);
            box.set_margin_end (6);

            var list = new Gtk.ListBox ();
            list.set_selection_mode (Gtk.SelectionMode.NONE);
            list.add_css_class ("sg-repo-switcher-list");
            box.append (list);

            var sep = new Gtk.Separator (Gtk.Orientation.HORIZONTAL);
            box.append (sep);

            var open_btn = new Gtk.Button.with_label (_("Open Repository…"));
            open_btn.add_css_class ("flat");
            box.append (open_btn);

            pop.set_child (box);
            btn.set_popover (pop);

            var win_ref = new WeakWindowRef (window);
            var vm_ref = (vm != null) ? new WeakObjectRef (vm) : null;
            var svc_ref = (services != null) ? new WeakObjectRef (services) : null;
            var list_ref = new WeakObjectRef (list);
            var pop_ref = new WeakObjectRef (pop);
            pop.show.connect (() => {
                var l = list_ref.get_obj () as Gtk.ListBox;
                var v = (vm_ref != null) ? (vm_ref.get_obj () as RepositorySwitcherViewModel) : null;
                var s = (v != null) ? v.services : ((svc_ref != null) ? (svc_ref.get_obj () as AppServices) : null);
                if (l != null && s != null) {
                    string current_path = (v != null) ? v.current_path : "";
                    rebuild (l, s.registry, current_path, pop_ref, win_ref);
                }
            });
            // Connected once here; rebuild () only fills the list.
            list.row_activated.connect ((r) => {
                var it = r.get_data<RecentRepoItem> ("nogit-recent");
                var w = win_ref.get_window ();
                if (it != null && w != null) {
                    RepositorySwitch.request.begin (w, GLib.File.new_for_path (it.path), false);
                }
                var p = pop_ref.get_obj () as Gtk.Popover;
                if (p != null) {
                    p.popdown ();
                }
            });
            open_btn.clicked.connect (() => {
                var w = win_ref.get_window ();
                var p = pop_ref.get_obj () as Gtk.Popover;
                if (p != null) {
                    p.popdown ();
                }
                if (w != null && w.get_application () != null) {
                    w.get_application ().activate_action ("repo_open", null);
                }
            });
        }

        private static void rebuild (Gtk.ListBox list, RepositoryRegistry registry, string current_path,
                                     WeakObjectRef pop_ref, WeakWindowRef win_ref) {
            Widgets.clear_listbox (list);
            foreach (var item in RepositorySwitcherViewModel.recent_for (registry, current_path)) {
                var row = new Gtk.ListBoxRow ();
                row.set_data<RecentRepoItem> ("nogit-recent", item);
                row.set_sensitive (!item.missing);
                var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                var texts = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
                texts.set_hexpand (true);
                var name = new Gtk.Label (item.name);
                name.set_xalign (0);
                texts.append (name);
                var sub = new Gtk.Label (item.missing ? _("Missing") : item.path);
                sub.set_xalign (0);
                sub.set_ellipsize (Pango.EllipsizeMode.MIDDLE);
                sub.add_css_class ("sg-muted");
                texts.append (sub);
                line.append (texts);

                var new_btn = new Gtk.Button.from_icon_name ("window-new-symbolic");
                new_btn.set_tooltip_text (_("Open in New Window"));
                AccessibilityHelper.set_accessible_label (new_btn, _("Open %s in New Window").printf (item.name));
                new_btn.add_css_class ("flat");
                new_btn.set_sensitive (!item.missing);
                var item_ref = new WeakObjectRef (item);
                new_btn.clicked.connect (() => {
                    var w = win_ref.get_window ();
                    var it = item_ref.get_obj () as RecentRepoItem;
                    if (w != null && it != null) {
                        RepositorySwitch.request.begin (w, GLib.File.new_for_path (it.path), true);
                    }
                    var p = pop_ref.get_obj () as Gtk.Popover;
                    if (p != null) {
                        p.popdown ();
                    }
                });
                line.append (new_btn);
                row.set_child (line);
                list.append (row);
            }
        }
    }
}
