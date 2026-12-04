using NoGit.Services;
using NoGit.ViewModels;

namespace NoGit.UI {

    /**
     * First-run setup: main window style (three cards) and theme, bound to a
     * WelcomeWizardViewModel. Finish stores the choice and continues to repository selection.
     */
    public class WelcomeWizardView : View {
        public WelcomeWizardViewModel? view_model { get; private set; }

        protected override void configure () {
            view_model = new WelcomeWizardViewModel (context.services.settings);
            bind_widgets (builder, window, view_model);
        }

        protected override void cleanup () {
            if (view_model != null) {
                view_model.dispose_vm ();
                view_model = null;
            }
        }

        private static void bind_widgets (Gtk.Builder builder, Gtk.Window window, WelcomeWizardViewModel vm) {
            bind_card (builder, "welcome_card_standard", MainWindowStyle.STANDARD, vm);
            bind_card (builder, "welcome_card_log", MainWindowStyle.LOG, vm);
            bind_card (builder, "welcome_card_working_tree", MainWindowStyle.WORKING_TREE, vm);

            var theme = builder.get_object ("welcome_theme_dropdown") as Gtk.DropDown;
            if (theme != null) {
                vm.bind_property ("theme-index", theme, "selected",
                                  GLib.BindingFlags.SYNC_CREATE | GLib.BindingFlags.BIDIRECTIONAL);
            }

            var finish = builder.get_object ("welcome_finish_btn") as Gtk.Button;
            if (finish != null) {
                var vm_ref = new WeakObjectRef (vm);
                finish.clicked.connect (() => {
                    var v = vm_ref.get_obj () as WelcomeWizardViewModel;
                    if (v != null) {
                        v.finish ();
                    }
                });
            }
            continue_to_repository_selection (vm, window);
        }

        /* The card for `style` is active exactly when the view model's style is `style`. */
        private static void bind_card (Gtk.Builder builder, string id, MainWindowStyle style, WelcomeWizardViewModel vm) {
            var card = builder.get_object (id) as Gtk.ToggleButton;
            if (card == null) {
                return;
            }
            card.set_active (vm.style == style);
            var vm_ref = new WeakObjectRef (vm);
            card.toggled.connect ((b) => {
                var v = vm_ref.get_obj () as WelcomeWizardViewModel;
                if (v != null && b.get_active ()) {
                    v.style = style;
                }
            });
        }

        private static void continue_to_repository_selection (WelcomeWizardViewModel vm, Gtk.Window window) {
            var win_ref = new WeakWindowRef (window);
            vm.finished.connect (() => {
                var w = win_ref.get_window ();
                if (w != null) {
                    View.open_from (w, "repo_selection_view", false);
                    w.close ();
                }
            });
        }
    }
}
