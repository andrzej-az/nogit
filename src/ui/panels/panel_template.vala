namespace NoGit.UI {

    public errordomain PanelTemplateError {
        INVALID_ID,
        INVALID_PREFIX
    }

    /**
     * Loads parameterized panel `.ui` fragments into an existing Gtk.Builder.
     * Every object `id` inside the fragment must carry the `@P@_` prefix so multiple
     * instances of the same panel kind never collide in one builder.
     */
    public class PanelTemplate : GLib.Object {
        private static GLib.Regex? _id_re = null;

        public static void load (
            Gtk.Builder builder,
            string resource_path,
            string prefix
        ) throws GLib.Error {
            var bytes = GLib.resources_lookup_data (
                resource_path,
                GLib.ResourceLookupFlags.NONE
            );
            string xml = bytes_to_string (bytes);
            load_string (builder, xml, resource_path, prefix);
        }

        public static void load_string (
            Gtk.Builder builder,
            string xml,
            string source_name,
            string prefix
        ) throws GLib.Error {
            if (prefix == "") {
                throw new PanelTemplateError.INVALID_PREFIX (
                    "%s: panel template prefix must not be empty",
                    source_name
                );
            }
            validate_ids (xml, source_name);
            string substituted = xml.replace ("@P@", prefix);
            builder.add_from_string (substituted, (ssize_t) substituted.length);
        }

        private static string bytes_to_string (GLib.Bytes bytes) {
            unowned uint8[] data = bytes.get_data ();
            var buf = new uint8[data.length + 1];
            if (data.length > 0) {
                GLib.Memory.copy (buf, data, (size_t) data.length);
            }
            buf[data.length] = 0;
            return (string) buf;
        }

        private static void validate_ids (string xml, string source_name) throws GLib.Error {
            if (_id_re == null) {
                _id_re = new GLib.Regex ("\\bid\\s*=\\s*[\"']([^\"']*)[\"']");
            }
            GLib.MatchInfo match;
            if (_id_re.match (xml, 0, out match)) {
                do {
                    string id = match.fetch (1);
                    if (!id.has_prefix ("@P@_")) {
                        throw new PanelTemplateError.INVALID_ID (
                            "%s: object id '%s' must start with '@P@_'",
                            source_name,
                            id
                        );
                    }
                } while (match.next ());
            }
        }
    }
}
