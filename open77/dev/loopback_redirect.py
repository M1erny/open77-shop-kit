#!/usr/bin/env python3
"""A loopback bridge for OAuth logins in a local test (see TROUBLESHOOTING.md, "A login that ends on
127.0.0.1").

    python3 dev/loopback_redirect.py --listen 127.0.0.1:8977 --prefix /shop/auth/ --target http://127.0.0.1:11781

An OAuth provider sends the browser back to a redirect URI that was registered once, e.g.
http://127.0.0.1:8977/shop/auth/callback?code=...&state=... . Nothing listens there in a local test,
and pasting that URL into the game does not work. This answers every GET under --prefix with a 302 to
the same path and query on --target: the OPEN//77 server's HTTP handlers (httpHandlers.listenUrl in
server.jsonc), where the resource's Open77.http.listen route finishes the login.

It only redirects: it never reads, logs or keeps the code or the state (only the path is printed).
Bind it to 127.0.0.1. Standard library only.
"""
import argparse
import http.server


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--listen", default="127.0.0.1:8977")
    ap.add_argument("--prefix", required=True, help="the only path prefix forwarded, e.g. /shop/auth/")
    ap.add_argument("--target", default="http://127.0.0.1:11781", help="the server's HTTP handlers")
    a = ap.parse_args()
    host, port = a.listen.rsplit(":", 1)
    target = a.target.rstrip("/")

    class Bridge(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if not self.path.startswith(a.prefix):
                self.send_error(404)
                return
            self.send_response(302)
            self.send_header("Location", target + self.path)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()

        def log_message(self, fmt, *args):
            print("loopback:", self.command, self.path.split("?")[0], flush=True)

    server = http.server.HTTPServer((host, int(port)), Bridge)
    print(f"loopback: {a.listen}{a.prefix}* -> {target}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
