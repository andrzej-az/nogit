namespace NoGit.Core {

    public delegate bool LruKeyPredicate<K> (K key);

    /**
     * O(1) Least-Recently-Used cache bounded by entry count and total byte cost.
     */
    public class LruCache<K, V> : GLib.Object {
        private class Node<K, V> {
            public K key;
            public V value;
            public uint64 cost;
            public unowned Node<K, V>? prev = null;
            public Node<K, V>? next = null;

            public Node (K key, V value, uint64 cost) {
                this.key = key;
                this.value = value;
                this.cost = cost;
            }
        }

        private Gee.HashMap<K, unowned Node<K, V>> map;
        private Node<K, V>? head = null;
        private unowned Node<K, V>? tail = null;

        public uint max_entries { get; private set; }
        public uint64 max_cost { get; private set; }
        public uint count { get; private set; default = 0; }
        public uint64 total_cost { get; private set; default = 0; }

        public LruCache (uint max_entries = 2000, uint64 max_cost = 64 * 1024 * 1024) {
            this.max_entries = max_entries;
            this.max_cost = max_cost;
            this.map = new Gee.HashMap<K, unowned Node<K, V>> ();
        }

        ~LruCache () {
            clear ();
        }

        public new V? get (K key) {
            unowned Node<K, V>? node = map.get (key);
            if (node == null) {
                return null;
            }
            move_to_front (node);
            return node.value;
        }

        public bool contains (K key) {
            return map.has_key (key);
        }

        public new void set (K key, V value, uint64 cost = 1) {
            if (max_cost > 0 && cost > max_cost) {
                remove (key);
                return;
            }

            unowned Node<K, V>? existing = map.get (key);
            if (existing != null) {
                total_cost -= existing.cost;
                existing.value = value;
                existing.cost = cost;
                total_cost += cost;
                move_to_front (existing);
                evict_if_needed ();
                return;
            }

            var node = new Node<K, V> (key, value, cost);
            unowned Node<K, V> node_ref = node;
            insert_front ((owned) node);
            map.set (key, node_ref);
            count++;
            total_cost += cost;
            evict_if_needed ();
        }

        public bool remove (K key) {
            unowned Node<K, V>? node = map.get (key);
            if (node == null) {
                return false;
            }
            map.unset (key);
            unlink_and_free (node);
            return true;
        }

        public void remove_where (owned LruKeyPredicate<K> pred) {
            var to_remove = new Gee.ArrayList<K> ();
            foreach (var entry in map.entries) {
                if (pred (entry.key)) {
                    to_remove.add (entry.key);
                }
            }
            foreach (var k in to_remove) {
                remove (k);
            }
        }

        public void clear () {
            map.clear ();
            while (head != null) {
                var next = (owned) head.next;
                head = (owned) next;
            }
            tail = null;
            count = 0;
            total_cost = 0;
        }

        private void insert_front (owned Node<K, V> node) {
            node.prev = null;
            node.next = (owned) head;
            if (node.next != null) {
                node.next.prev = node;
            } else {
                tail = node;
            }
            head = (owned) node;
        }

        private void move_to_front (Node<K, V> node) {
            if (head == node) {
                return;
            }
            Node<K, V>? next_owned = (owned) node.next;
            if (next_owned != null) {
                next_owned.prev = node.prev;
            } else {
                tail = node.prev;
            }
            Node<K, V> owned_node;
            if (node.prev != null) {
                owned_node = (owned) node.prev.next;
                node.prev.next = (owned) next_owned;
            } else {
                owned_node = (owned) head;
                head = (owned) next_owned;
            }
            insert_front ((owned) owned_node);
        }

        private void unlink_and_free (Node<K, V> node) {
            count--;
            total_cost -= node.cost;
            Node<K, V>? next_owned = (owned) node.next;
            if (next_owned != null) {
                next_owned.prev = node.prev;
            } else {
                tail = node.prev;
            }
            if (node.prev != null) {
                node.prev.next = (owned) next_owned;
            } else {
                head = (owned) next_owned;
            }
        }

        private void evict_if_needed () {
            while (tail != null && (
                (max_entries > 0 && count > max_entries) ||
                (max_cost > 0 && total_cost > max_cost)
            )) {
                unowned Node<K, V> victim = tail;
                map.unset (victim.key);
                unlink_and_free (victim);
            }
        }
    }
}
