#!/usr/bin/env python3
# Copyright 2026 rcspam
# SPDX-License-Identifier: GPL-2.0-or-later
"""Hands one stream to the map's page, which may only read those whose server
allows it (CORS): a local relay of a stream script, say, does not.

Prints the address of the stream through this relay,
http://127.0.0.1:PORT/KEY/<scheme>/<rest>, then serves it. KEY is drawn at
random, so that no web page can use the relay. Only the server of the stream
is asked, and those its HLS lists (or a redirection) name, never one of the
local network but the stream's own. Ends with the process WATCH (the stream
script, leader of its group), or when nothing was asked for 10 minutes: that
group is then stopped too.
Usage: cors-relay.py URL [WATCH]"""
import ipaddress
import os
import re
import secrets
import signal
import socket
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

IDLE = 600
LIST_MAX = 5 * 1024 * 1024
KEY = secrets.token_urlsafe(24)
allowed = set()
last = time.monotonic()


def server_of(url):
    """(host, port) of an http(s) address, else None."""
    try:
        u = urllib.parse.urlsplit(url)
        port = u.port
    except ValueError:
        return None
    if u.scheme not in ("http", "https") or not u.hostname:
        return None
    return u.hostname.lower(), port or (443 if u.scheme == "https" else 80)


def public(host):
    """Whether host is out on the internet, by all its addresses."""
    try:
        found = {a[4][0].split("%")[0] for a in socket.getaddrinfo(host, None)}
        return bool(found) and all(ipaddress.ip_address(a).is_global for a in found)
    except (OSError, ValueError):
        return False


def allow(url):
    """Lets the server of url be asked, one a list or a redirection names."""
    server = server_of(url)
    if server is None:
        return False
    if server not in allowed and public(server[0]):
        allowed.add(server)
    return server in allowed


def relayed(url):
    """The address of url through this relay (an absolute one)."""
    scheme, rest = url.split("://", 1)
    return "/%s/%s/%s" % (KEY, scheme, rest)


def rewritten(text, base):
    """An HLS list with every address in it through this relay."""
    def through(address):
        url = urllib.parse.urljoin(base, address)
        return relayed(url) if allow(url) else address

    lines = []
    for line in text.splitlines():
        if line.startswith("#"):
            line = re.sub(r'URI="([^"]+)"', lambda m: 'URI="%s"' % through(m.group(1)), line)
        elif line.strip():
            line = through(line.strip())
        lines.append(line)
    return "\n".join(lines) + "\n"


class Redirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if not allow(newurl):
            raise urllib.error.HTTPError(newurl, 403, "not allowed", headers, fp)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


opener = urllib.request.build_opener(Redirect)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        global last
        last = time.monotonic()
        m = re.match(r"^/([\w-]+)/(https?)/(.+)$", self.path)
        if not m or not secrets.compare_digest(m.group(1), KEY):
            self.send_error(404)
            return
        url = "%s://%s" % (m.group(2), m.group(3))
        if server_of(url) not in allowed:
            self.fail(403)
            return
        headers = {"User-Agent": "Mozilla/5.0"}
        if self.headers.get("Range"):
            headers["Range"] = self.headers["Range"]
        try:
            with opener.open(urllib.request.Request(url, headers=headers), timeout=15) as r:
                self.hand(r, url)
        except urllib.error.HTTPError as e:
            self.fail(e.code)
        except (BrokenPipeError, ConnectionResetError):
            self.close_connection = True
        except Exception:
            # Not served yet, say (a script gives its address early).
            self.fail(502)

    def hand(self, r, url):
        """Passes the answer on: a list rewritten, the rest as it comes (a
        live MJPEG stream has no end)."""
        global last
        kind = r.headers.get("Content-Type", "application/octet-stream")
        if url.split("?")[0].endswith(".m3u8") or "mpegurl" in kind.lower():
            body = rewritten(r.read(LIST_MAX).decode("utf-8", "replace"), r.geturl()).encode()
            self.head(200, {"Content-Type": kind, "Content-Length": str(len(body))})
            self.wfile.write(body)
            return
        kept = {"Content-Type": kind}
        for name in ("Content-Length", "Content-Range", "Accept-Ranges"):
            if r.headers.get(name):
                kept[name] = r.headers[name]
        self.head(r.status, kept)
        try:
            while True:
                part = r.read1(65536)
                if not part:
                    return
                self.wfile.write(part)
                last = time.monotonic()
        except OSError:
            # One side gone, once the answer has begun: nothing more to say.
            self.close_connection = True

    def head(self, code, headers):
        self.send_response(code)
        for name, value in headers.items():
            self.send_header(name, value)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()

    def do_OPTIONS(self):
        """Asked first by the browser for a part of a file (Range)."""
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Range")
        self.end_headers()

    def fail(self, code):
        """An error the page may read, to ask again."""
        self.head(code, {"Content-Length": "0"})

    def log_message(self, *args):
        pass


def main():
    url = sys.argv[1] if len(sys.argv) > 1 else ""
    server = server_of(url)
    if server is None:
        sys.exit(2)
    allowed.add(server)   # the user's own script gave it: local ones too
    watch = int(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[2].isdigit() else 0
    http = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    http.daemon_threads = True
    print("http://127.0.0.1:%d%s" % (http.server_address[1], relayed(url)), flush=True)
    threading.Thread(target=http.serve_forever, daemon=True).start()
    while time.monotonic() - last < IDLE:
        time.sleep(1)
        if watch:
            try:
                os.kill(watch, 0)
            except OSError:
                return
    # Nobody watches any more (Plasma gone, say): the script neither.
    if watch > 1:
        try:
            os.killpg(watch, signal.SIGTERM)
        except OSError:
            pass


if __name__ == "__main__":
    main()
