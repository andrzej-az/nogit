using NoGit.Core;
using NoGit.Git;
using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * Banner shown below {@link OperationBanner} when submodules are out of date relative to
     * parent recorded commits: Update (guarded), Show, and Ignore.
     */
    public class SubmoduleSyncBanner : GLib.Object {
        public Gtk.Revealer revealer { get; private set; }
        public SubmoduleSyncBannerViewModel view_model { get; private set; }
        public Gtk.Button update_button { get; private set; }
        public Gtk.Button show_button { get; private set; }
        public Gtk.Button ignore_button { get; private set; }

        private Gtk.Label title_lbl;
        private Gtk.Label detail_lbl;

        private SubmoduleSyncBanner (Gtk.Window win, SubmoduleSyncBannerViewModel vm, AppServices? services) {
            this.view_model = vm;

            revealer = new Gtk.Revealer ();
            revealer.set_transition_type (Gtk.RevealerTransitionType.SLIDE_DOWN);
            revealer.set_transition_duration (120);

            var outer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            outer.set_margin_start (6);
            outer.set_margin_end (6);
            outer.set_margin_top (4);
            outer.set_margin_bottom (4);
            outer.add_css_class ("sg-banner-info");

            var icon = new Gtk.Image.from_icon_name ("sg-submodule-symbolic");
            icon.set_pixel_size (16);
            icon.set_valign (Gtk.Align.CENTER);
            outer.append (icon);

            var text_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            text_box.set_hexpand (true);
            text_box.set_valign (Gtk.Align.CENTER);

            title_lbl = new Gtk.Label ("");
            title_lbl.set_xalign (0);
            title_lbl.add_css_class ("heading");
            text_box.append (title_lbl);

            detail_lbl = new Gtk.Label ("");
            detail_lbl.set_xalign (0);
            detail_lbl.add_css_class ("sg-secondary");
            text_box.append (detail_lbl);
            outer.append (text_box);

            var btn_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            btn_box.set_valign (Gtk.Align.CENTER);

            update_button = new Gtk.Button.with_label (_("Update"));
            update_button.add_css_class ("sg-compact-btn");
            update_button.add_css_class ("sg-primary-btn");
            update_button.set_tooltip_text (_("Check out the commits recorded by the parent repository"));
            btn_box.append (update_button);

            show_button = new Gtk.Button.with_label (_("Show"));
            show_button.add_css_class ("sg-compact-btn");
            show_button.set_tooltip_text (_("Show out-of-sync submodules in Repositories panel"));
            btn_box.append (show_button);

            ignore_button = new Gtk.Button.with_label (_("Ignore"));
            ignore_button.add_css_class ("sg-compact-btn");
            ignore_button.set_tooltip_text (_("Hide until parent submodule pointers change again"));
            btn_box.append (ignore_button);

            outer.append (btn_box);
            revealer.set_child (outer);

            var w_ref = new WeakWindowRef (win);
            var vm_ref = new WeakObjectRef (vm);
            var srv_ref = services != null ? new WeakObjectRef (services) : null;

            update_button.clicked.connect (() => {
                var w = w_ref.get_window ();
                var v = vm_ref.get_obj () as SubmoduleSyncBannerViewModel;
                var sv = srv_ref != null ? (srv_ref.get_obj () as AppServices) : null;
                if (v != null) {
                    if (v.is_uninitialised_notice) {
                        SubmoduleCommands.run_init_update.begin (
                            v.session, v.uninitialised_paths (), true, true, SubmoduleUpdateMode.RECORDED
                        );
                    } else {
                        var req = new SubmoduleUpdateRequest () {
                            paths = v.out_of_sync_paths (),
                            init = true,
                            recursive = true,
                            mode = SubmoduleUpdateMode.RECORDED
                        };
                        SubmoduleActions.update_with_guard.begin (w, sv, v.session, req);
                    }
                }
            });

            show_button.clicked.connect (() => {
                var w = w_ref.get_window ();
                var v = vm_ref.get_obj () as SubmoduleSyncBannerViewModel;
                if (w != null) {
                    var view = View.for_window (w);
                    var am = w as GLib.ActionMap;
                    var act = am != null ? (am.lookup_action ("panel_repositories") as GLib.SimpleAction) : null;
                    if (act != null && !act.state.get_boolean ()) {
                        act.change_state (new GLib.Variant.boolean (true));
                    }
                    if (view != null) {
                        view.window.present ();
                    }
                }
                if (v != null) {
                    v.request_show ();
                }
            });

            ignore_button.clicked.connect (() => {
                var v = vm_ref.get_obj () as SubmoduleSyncBannerViewModel;
                if (v != null) {
                    v.ignore_current ();
                }
            });

            vm.auto_update_requested.connect ((paths) => {
                var w = w_ref.get_window ();
                var v = vm_ref.get_obj () as SubmoduleSyncBannerViewModel;
                var sv = srv_ref != null ? (srv_ref.get_obj () as AppServices) : null;
                if (v != null) {
                    var req = new SubmoduleUpdateRequest () {
                        paths = paths,
                        init = true,
                        recursive = true,
                        mode = SubmoduleUpdateMode.RECORDED
                    };
                    SubmoduleActions.update_with_guard.begin (w, sv, v.session, req, (o, r) => {
                        SubmoduleActions.update_with_guard.end (r);
                        var cur = vm_ref.get_obj () as SubmoduleSyncBannerViewModel;
                        if (cur != null) {
                            cur.mark_auto_update_finished ();
                        }
                    });
                }
            });

            vm.bind_property ("visible", revealer, "reveal-child", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("visible", revealer, "visible", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("title", title_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("detail", detail_lbl, "label", GLib.BindingFlags.SYNC_CREATE);
            vm.bind_property ("action-label", update_button, "label", GLib.BindingFlags.SYNC_CREATE);
        }

        public static SubmoduleSyncBanner? attach_before (
            Gtk.Widget? sibling,
            Gtk.Window win,
            SubmoduleSyncBannerViewModel vm,
            AppServices? services = null
        ) {
            if (sibling == null) {
                return null;
            }
            var parent_box = sibling.get_parent () as Gtk.Box;
            if (parent_box == null) {
                return null;
            }
            var banner = new SubmoduleSyncBanner (win, vm, services);
            var prev = sibling.get_prev_sibling ();
            if (prev != null) {
                parent_box.insert_child_after (banner.revealer, prev);
            } else {
                parent_box.prepend (banner.revealer);
            }
            return banner;
        }
    }
}
