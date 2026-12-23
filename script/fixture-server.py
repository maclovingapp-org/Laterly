#!/usr/bin/env python3
"""Laterly's local test server for the in-app journeys (Debug builds only).

    python3 script/fixture-server.py [--port 47613] [--out docs/design-review]

Serves the extractor fixture pages (/pages/<name>.html), the 2,000-row Pocket export
(/pocket-export-2000.csv) and a few special pages: /dead (404), /paid (a paywalled teaser),
/report.pdf (a PDF), /watch (a video page), /photo-article (an article with pictures served from
here, for offline reading). Accepts PUT /upload?name=… from the app (screenshots, the journey report)
and writes them to --out. POST /offline makes it refuse every page afterwards, like a dropped
connection. Listens on 127.0.0.1 only.
"""
import argparse
import os
import sys
import urllib.parse
import zlib
import struct
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FIXTURES = os.path.join(ROOT, "Packages/LaterlyKit/Tests/LaterlyCoreTests/Fixtures")
STATE = {"offline": False}


def png(width, height, colour):
    """A plain PNG of one colour with a darker lower third, built by hand (no dependencies)."""
    r, g, b = colour
    rows = []
    for y in range(height):
        shade = 0.6 if y > height * 2 // 3 else 1.0
        rows.append(b"\x00" + bytes([int(r * shade), int(g * shade), int(b * shade)]) * width)
    raw = b"".join(rows)

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + \
        chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


def pdf():
    """A one-page PDF with a title and a sentence of text."""
    text = b"BT /F1 14 Tf 72 700 Td (The harbour report counts ferries, boats and visitors for the year.) Tj ET"
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
        b"<< /Length " + str(len(text)).encode() + b" >>\nstream\n" + text + b"\nendstream",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        b"<< /Title (Harbour Report 2026) /Author (Harbour Authority) >>",
    ]
    out = b"%PDF-1.4\n"
    offsets = []
    for index, body in enumerate(objects, 1):
        offsets.append(len(out))
        out += str(index).encode() + b" 0 obj\n" + body + b"\nendobj\n"
    xref = len(out)
    out += b"xref\n0 " + str(len(objects) + 1).encode() + b"\n0000000000 65535 f \n"
    for offset in offsets:
        out += ("%010d 00000 n \n" % offset).encode()
    out += b"trailer\n<< /Size " + str(len(objects) + 1).encode() + b" /Root 1 0 R /Info 6 0 R >>\nstartxref\n" + str(xref).encode() + b"\n%%EOF\n"
    return out


PHOTO_ARTICLE = """<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Morning at the quay</title>
<meta property="og:title" content="Morning at the quay"><meta property="og:site_name" content="Local Fixtures">
<meta name="author" content="Test Writer"><meta property="og:image" content="/images/lead.png"></head>
<body><nav><a href="/">Home</a> <a href="/about">About</a></nav><main><article><h1>Morning at the quay</h1>
<p>The harbour wakes before the town does, and by six the first boats have already cleared the breakwater, their engines low and steady.</p>
<figure><img src="/images/1.png" width="1200" height="800" alt="Boats at dawn"><figcaption>Boats at dawn.</figcaption></figure>
<p>Researchers who study small towns often say that routine is a kind of infrastructure, as real as roads or pipes, because it carries information, trust and help from one household to the next.</p>
<p>Nobody planned the market that grew along the quay, yet every stall seems to know its place, from the baker with flour on her sleeves to the man who sharpens knives.</p>
<figure><img src="/images/2.png" width="1200" height="700" alt="The market"><figcaption>The market at nine.</figcaption></figure>
<p>When the storm came in late October, the tide rose higher than anyone could remember, flooding cellars and lifting benches from the promenade.</p>
<p>By the evening the quay was quiet again, the stalls folded, the boats tied up, and only the gulls still arguing over what the fishmongers left behind.</p>
</article></main><footer>About us Careers Contact</footer></body></html>"""

PAID = """<!DOCTYPE html><html><head><title>Rates hold steady | The Ledger</title>
<script type="application/ld+json">{"@type":"NewsArticle","headline":"Rates hold steady as the harbour budget grows","isAccessibleForFree":false}</script></head>
<body><article><h1>Rates hold steady as the harbour budget grows</h1><p>The council kept harbour rates where they were for another year, a decision that surprised traders, fishermen and the ferry company alike.</p>
<div class="paywall"><p>Subscribe to keep reading.</p></div></article></body></html>"""

VIDEO = """<!DOCTYPE html><html><head><title>Truing a wheel in ten minutes - Video</title>
<meta property="og:type" content="video.other"><meta property="og:title" content="Truing a wheel in ten minutes">
<meta property="og:description" content="A quick walk through truing a bicycle wheel with a spoke key and a zip tie.">
<meta property="og:image" content="/images/lead.png"><meta property="video:duration" content="612"></head>
<body><div id="player"></div><div id="description"><p>A quick walk through truing a bicycle wheel with a spoke key and a zip tie, filmed in one take.</p></div></body></html>"""


class Handler(BaseHTTPRequestHandler):
    out = os.path.join(ROOT, "docs/design-review")

    def log_message(self, format, *args):
        pass

    def send(self, status, body, content_type):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = urllib.parse.urlparse(self.path).path
        if STATE["offline"]:
            self.connection.close()
            return
        if path.startswith("/pages/"):
            name = os.path.basename(path)
            file = os.path.join(FIXTURES, "pages", name)
            if os.path.exists(file):
                with open(file, "rb") as handle:
                    return self.send(200, handle.read(), "text/html")
            return self.send(404, b"Not found", "text/html")
        if path == "/pocket-export-2000.csv":
            with open(os.path.join(FIXTURES, "pocket-export-2000.csv"), "rb") as handle:
                # The fixture names port 8765; point its links at this server's port.
                body = handle.read().replace(b"127.0.0.1:8765", f"127.0.0.1:{self.server.server_address[1]}".encode())
                return self.send(200, body, "text/csv")
        if path == "/dead":
            return self.send(404, b"<h1>Not found</h1>", "text/html")
        if path == "/paid":
            return self.send(200, PAID.encode(), "text/html; charset=utf-8")
        if path == "/report.pdf":
            return self.send(200, pdf(), "application/pdf")
        if path == "/watch":
            return self.send(200, VIDEO.encode(), "text/html; charset=utf-8")
        if path == "/photo-article":
            return self.send(200, PHOTO_ARTICLE.encode(), "text/html; charset=utf-8")
        if path.startswith("/images/"):
            colours = {"lead.png": (47, 94, 168), "1.png": (62, 116, 80), "2.png": (217, 165, 62)}
            return self.send(200, png(240, 160, colours.get(os.path.basename(path), (120, 120, 120))), "image/png")
        return self.send(404, b"Not found", "text/plain")

    def do_PUT(self):
        query = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
        name = os.path.basename(query.get("name", ["upload.bin"])[0])
        length = int(self.headers.get("Content-Length", "0"))
        data = self.rfile.read(length)
        os.makedirs(self.out, exist_ok=True)
        with open(os.path.join(self.out, name), "wb") as handle:
            handle.write(data)
        print(f"received {name} ({len(data)} bytes)", flush=True)
        self.send(200, b"ok", "text/plain")

    def do_POST(self):
        if urllib.parse.urlparse(self.path).path == "/offline":
            STATE["offline"] = True
            print("now refusing pages (offline)", flush=True)
        self.send(200, b"ok", "text/plain")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=47613)
    parser.add_argument("--out", default=os.path.join(ROOT, "docs/design-review"))
    args = parser.parse_args()
    Handler.out = os.path.abspath(args.out)
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    print(f"Laterly fixture server on http://127.0.0.1:{args.port}, writing uploads to {Handler.out}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        sys.exit(0)


if __name__ == "__main__":
    main()
