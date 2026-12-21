namespace NoGit.Services {
    /**
     * Named group in the saved repositories list.
     */
    public class RepositoryGroup : GLib.Object {
        public string id { get; set; }
        public string name { get; set; }
        public string? parent_id { get; set; default = null; }
        public bool expanded { get; set; default = true; }
        public Gee.ArrayList<string> extra_keys = new Gee.ArrayList<string> ();
        internal Json.Object? extra_json = null;

        public RepositoryGroup (string id, string name, bool expanded = true, string? parent_id = null) {
            this.id = id;
            this.name = name;
            this.expanded = expanded;
            this.parent_id = (parent_id != null && parent_id != "") ? parent_id : null;
        }

        public Json.Node to_json_node () {
            var obj = new Json.Object ();
            if (extra_json != null) {
                extra_json.foreach_member ((o, k, node) => {
                    obj.set_member (k, node.copy ());
                });
            }
            obj.set_string_member ("id", id);
            obj.set_string_member ("name", name);
            if (parent_id != null && parent_id != "") {
                obj.set_string_member ("parent_id", parent_id);
            }
            obj.set_boolean_member ("expanded", expanded);
            var n = new Json.Node (Json.NodeType.OBJECT);
            n.take_object (obj);
            return n;
        }

        public static RepositoryGroup? from_json_object (Json.Object obj) {
            if (!obj.has_member ("id") || !obj.has_member ("name")) {
                return null;
            }
            string id = obj.get_string_member ("id") ?? "";
            string name = obj.get_string_member ("name") ?? "";
            if (id == "") {
                return null;
            }
            string? pid = obj.has_member ("parent_id") ? obj.get_string_member ("parent_id") : null;
            bool expanded = obj.has_member ("expanded") ? obj.get_boolean_member ("expanded") : true;
            var group = new RepositoryGroup (id, name, expanded, pid);
            var extras = new Json.Object ();
            obj.foreach_member ((o, k, node) => {
                if (k != "id" && k != "name" && k != "expanded" && k != "parent_id") {
                    extras.set_member (k, node.copy ());
                }
            });
            if (extras.get_size () > 0) {
                group.extra_json = extras;
            }
            return group;
        }
    }

    /**
     * Persistent registry entry describing a user-known repository.
     */
    public class RepositoryEntry : GLib.Object {
        public string id { get; set; }
        public string path { get; set; }
        public string name { get; set; }
        public string? group_id { get; set; default = null; }
        public GLib.DateTime? last_opened { get; set; default = null; }
        public string? last_branch { get; set; default = null; }
        public bool missing { get; set; default = false; }
        public bool favorite { get; set; default = false; }
        /**
         * A submodule the user opened on its own with Repository → Open…. Submodules are otherwise
         * never listed (they show under their parent), and stray submodule entries are dropped.
         */
        public bool explicit_submodule { get; set; default = false; }
        internal Json.Object? extra_json = null;

        public RepositoryEntry (string id,
                                string path,
                                string? name = null,
                                string? group_id = null) {
            this.id = id;
            this.path = path;
            this.name = (name != null && name != "")
                ? name
                : (GLib.Path.get_basename (path) != "" ? GLib.Path.get_basename (path) : path);
            this.group_id = group_id;
        }

        public Json.Node to_json_node () {
            var obj = new Json.Object ();
            if (extra_json != null) {
                extra_json.foreach_member ((o, k, node) => {
                    obj.set_member (k, node.copy ());
                });
            }
            obj.set_string_member ("id", id);
            obj.set_string_member ("path", path);
            obj.set_string_member ("name", name);
            if (group_id != null && group_id != "") {
                obj.set_string_member ("group_id", group_id);
            }
            if (last_opened != null) {
                obj.set_string_member ("last_opened", last_opened.format_iso8601 ());
            }
            if (last_branch != null && last_branch != "") {
                obj.set_string_member ("last_branch", last_branch);
            }
            if (favorite) {
                obj.set_boolean_member ("favorite", true);
            }
            if (explicit_submodule) {
                obj.set_boolean_member ("explicit_submodule", true);
            }
            var n = new Json.Node (Json.NodeType.OBJECT);
            n.take_object (obj);
            return n;
        }

        public static RepositoryEntry? from_json_object (Json.Object obj) {
            if (!obj.has_member ("path")) {
                return null;
            }
            string raw_path = obj.get_string_member ("path") ?? "";
            if (raw_path == "") {
                return null;
            }
            string id = obj.has_member ("id") ? (obj.get_string_member ("id") ?? "") : "";
            if (id == "") {
                id = GLib.Uuid.string_random ();
            }
            string? name = obj.has_member ("name") ? obj.get_string_member ("name") : null;
            string? gid = obj.has_member ("group_id") ? obj.get_string_member ("group_id") : null;
            var entry = new RepositoryEntry (id, raw_path, name, gid);

            if (obj.has_member ("last_opened")) {
                string? iso = obj.get_string_member ("last_opened");
                if (iso != null && iso != "") {
                    entry.last_opened = new GLib.DateTime.from_iso8601 (iso, new GLib.TimeZone.utc ());
                }
            }
            if (obj.has_member ("last_branch")) {
                entry.last_branch = obj.get_string_member ("last_branch");
            }
            if (obj.has_member ("favorite")) {
                entry.favorite = obj.get_boolean_member ("favorite");
            }
            if (obj.has_member ("explicit_submodule")) {
                entry.explicit_submodule = obj.get_boolean_member ("explicit_submodule");
            }

            var extras = new Json.Object ();
            obj.foreach_member ((o, k, node) => {
                if (k != "id" && k != "path" && k != "name" &&
                    k != "group_id" && k != "last_opened" && k != "last_branch" && k != "favorite" &&
                    k != "explicit_submodule") {
                    extras.set_member (k, node.copy ());
                }
            });
            if (extras.get_size () > 0) {
                entry.extra_json = extras;
            }
            return entry;
        }
    }
}
