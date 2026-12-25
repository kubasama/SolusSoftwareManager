/*
 * snapd's REST API over /run/snapd.socket, as plain HTTP/1.1.
 * Replies are {"type": "sync"|"async"|"error", "status-code": N,
 * "result": ..., "change": "id"}.
 */
namespace SolSM.Snap {

    public class Reply {
        public string type = "";
        public int status = 0;
        public Json.Node? result = null;
        public string? change = null;

        public Json.Array array () {
            return result != null && result.get_node_type () == Json.NodeType.ARRAY
                ? result.get_array () : new Json.Array ();
        }

        public Json.Object object () {
            return result != null && result.get_node_type () == Json.NodeType.OBJECT
                ? result.get_object () : new Json.Object ();
        }
    }

    public class SnapdClient : Object {
        public string socket_path { get; construct; }

        public SnapdClient (string socket_path) {
            Object (socket_path: socket_path);
        }

        /* Seconds without a sign of life until a read is given up: snapd itself, and when it asks the store. */
        public uint timeout = 15;
        public uint store_timeout = 45;

        public bool exists () {
            return FileUtils.test (socket_path, FileTest.EXISTS);
        }

        public async Reply get_json (string path, Cancellable? c = null) throws Error {
            return yield request ("GET", path, null, c);
        }

        public async Reply post (string path, Json.Object body, Cancellable? c = null) throws Error {
            var gen = new Json.Generator ();
            var root = new Json.Node (Json.NodeType.OBJECT);
            root.set_object (body);
            gen.root = root;
            return yield request ("POST", path, gen.to_data (null), c);
        }

        public async Reply request (string method, string path, string? body, Cancellable? c = null) throws Error {
            var client = new SocketClient ();
            // Only for lists. Starting a change waits for the password, and following one must not
            // end early because snapd is busy with it.
            if (method == "GET" && path.has_prefix ("/v2/find")) client.timeout = store_timeout;
            else if (method == "GET" && path.has_prefix ("/v2/snaps")) client.timeout = timeout;
            var conn = yield client.connect_async (new UnixSocketAddress (socket_path), c);

            var req = new StringBuilder ();
            req.append ("%s %s HTTP/1.1\r\nHost: snapd\r\nConnection: close\r\n".printf (method, path));
            req.append ("User-Agent: sol-sm\r\n");
            // Lets snapd ask polkit instead of failing.
            req.append ("X-Allow-Interaction: true\r\n");
            if (body != null) {
                req.append ("Content-Type: application/json\r\n");
                req.append ("Content-Length: %d\r\n".printf (body.length));
            }
            req.append ("\r\n");
            if (body != null) req.append (body);
            size_t written;
            yield conn.output_stream.write_all_async (req.str.data, Priority.DEFAULT, c, out written);

            var raw = new ByteArray ();
            var buf = new uint8[64 * 1024];
            while (true) {
                var n = yield conn.input_stream.read_async (buf, Priority.DEFAULT, c);
                if (n <= 0) break;
                raw.append (buf[0:n]);
            }
            yield conn.close_async (Priority.DEFAULT, c);
            return parse_response (raw.data);
        }

        /* Public for tests. */
        public static Reply parse_response (uint8[] data) throws Error {
            // Split headers and body.
            int split = -1;
            for (int i = 0; i + 3 < data.length; i++) {
                if (data[i] == '\r' && data[i + 1] == '\n' && data[i + 2] == '\r' && data[i + 3] == '\n') { split = i; break; }
            }
            if (split < 0) throw new BackendError.FAILED ("snapd: malformed reply");
            var head = text_of (data[0:split]);
            uint8[] body = data[split + 4:data.length];

            bool chunked = false;
            foreach (var line in head.split ("\r\n")) {
                var l = line.down ();
                if (l.has_prefix ("transfer-encoding:") && "chunked" in l) chunked = true;
            }
            if (chunked) body = dechunk (body);

            var o = JsonUtil.parse_object (text_of (body));
            var r = new Reply ();
            r.type = o.get_string_member_with_default ("type", "");
            r.status = (int) o.get_int_member_with_default ("status-code", 0);
            if (o.has_member ("result")) r.result = o.get_member ("result").copy ();
            if (o.has_member ("change") && !o.get_null_member ("change")) r.change = o.get_string_member ("change");

            if (r.type == "error") {
                var res = r.object ();
                var msg = res.get_string_member_with_default ("message", "snapd error %d".printf (r.status));
                var kind = res.get_string_member_with_default ("kind", "");
                if (r.status == 401 || r.status == 403 || kind == "login-required" || kind == "auth-cancelled")
                    throw new BackendError.NOT_AUTHORIZED ("%s", msg);
                if (r.status == 404 || kind == "snap-not-found" || kind == "snap-not-installed")
                    throw new BackendError.NOT_FOUND ("%s", msg);
                if (kind == "snap-change-conflict")
                    throw new BackendError.LOCKED ("%s", msg);
                throw new BackendError.FAILED ("%s", msg);
            }
            return r;
        }

        /* Byte slices aren't NUL-terminated, so copy before using them as text. */
        private static string text_of (uint8[] bytes) {
            var sb = new StringBuilder.sized (bytes.length + 1);
            sb.append_len ((string) bytes, bytes.length);
            return sb.str;
        }

        private static uint8[] dechunk (uint8[] b) {
            var out = new ByteArray ();
            int i = 0;
            while (i < b.length) {
                int eol = i;
                while (eol + 1 < b.length && !(b[eol] == '\r' && b[eol + 1] == '\n')) eol++;
                var size_str = text_of (b[i:eol]).strip ();
                var semi = size_str.index_of (";");
                if (semi >= 0) size_str = size_str.substring (0, semi);
                int64 size = 0;
                if (!int64.try_parse (size_str, out size, null, 16)) size = 0;
                i = eol + 2;
                if (size <= 0 || i >= b.length) break;
                // A truncated reply must not read past the end of the buffer.
                int n = (int) int64.min (size, b.length - i);
                out.append (b[i:i + n]);
                i += n + 2;
            }
            return out.data;
        }
    }
}
