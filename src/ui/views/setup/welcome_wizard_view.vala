using NoGit.Fixtures;

namespace NoGit.UI {

    /** First-run setup wizard. */
    public class WelcomeWizardView : View {

        protected override void configure () {
            ViewHelpers.wire_close_button (builder, "welcome_finish_btn", window);
        }


    }
}
