#!/usr/bin/env python3
"""A pretend gateway for screenshots: invented people and titles, drawn posters, and the
TreasurrKit test fixtures for the rest. Listens on this machine only.
Usage: pretend-server.py [port]"""
import json, struct, sys, zlib
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

FIXTURES = Path(__file__).resolve().parent.parent / "TreasurrKit/Tests/TreasurrKitTests/Fixtures"
NAMES = ["The Long Harbor", "Night Train North", "Paper Lanterns", "Small Hours", "A Winter Orchard", "Saltwater",
         "The Lighthouse Keeper's Daughter", "Copper Sky", "Two Rivers", "Evergreen", "The Cartographer", "Low Tide"]


def at(hours):
    return (datetime.now(timezone.utc) + timedelta(hours=hours)).strftime("%Y-%m-%dT%H:%M:%SZ")


def fixture(name):
    return json.loads((FIXTURES / f"{name}.json").read_text())


def title(n, stage="ready", **status):
    kind = "tv" if n % 3 == 2 else "movie"
    return {"kind": kind, "tmdbId": n, "title": NAMES[(n - 1) % len(NAMES)], "year": str(2012 + n), "poster": f"/v1/img/p/{n}",
            "overview": "A boat comes home with nobody aboard, and a town decides what to say about it.",
            "status": {"stage": stage, **status}, "itemId": f"i{n}" if stage == "ready" else None}


def video(n, seconds, position):
    t = title(n)
    return {"itemId": f"i{n}", "kind": t["kind"], "tmdbId": n, "title": t["title"], "poster": t["poster"], "seconds": seconds,
            "position": position, "resume": position, "at": position, "watched": False,
            **({"season": 1, "episode": 4, "name": "Slack Water"} if t["kind"] == "tv" else {})}


def movie(n):
    return {"id": n, "title": NAMES[n - 1], "year": 2012 + n, "tmdbId": n, "hasFile": n % 4 != 0, "monitored": n != 6, "isAvailable": True,
            "status": "released", "sizeOnDisk": 0 if n % 4 == 0 else 7_400_000_000, "runtime": 118, "qualityProfileId": 4, "studio": "Harbor Pictures",
            "certification": "PG-13", "genres": ["Drama", "Mystery"], "added": at(-900), "overview": title(1)["overview"], "rootFolderPath": "/films",
            "images": [{"coverType": "poster", "url": f"/radarr/MediaCover/{n}/poster.jpg"}], "tags": [],
            "ratings": {"imdb": {"value": 7.8, "votes": 9000, "type": "user"}, "rottenTomatoes": {"value": 91, "votes": 0, "type": "user"}}}


def channels():
    shows = ["Evening News", "Harbor United at Northport", "The Great Garden", "Late Film: Saltwater", "World Cooking", "Trains of the Alps"]
    return [{"id": f"c{i}", "name": name, "number": str(i + 1), "logo": None, "now": {"title": shows[i], "start": at(-0.6), "end": at(0.9)},
             "next": {"title": shows[(i + 1) % 6], "start": at(0.9), "end": at(2)}}
            for i, name in enumerate(["City One", "Sports Network", "Home & Garden", "Film Four Five", "Kitchen", "Discovery Road"])]


def dashboard():
    d = fixture("dashboard")
    d["asOf"] = at(0)
    for f in d["freshness"].values():
        f["asOf"] = at(0)
    for s in d["services"]:
        s.update(up=True, status="up")
    for i, r in enumerate(d["recentlyAdded"]):
        r.update(title=NAMES[i % 12], poster=f"/v1/img/p/{i + 1}")
    for i, r in enumerate(d["streams"]):
        r["poster"] = f"/v1/img/p/{i + 4}"
    d["transfer"]["downBps"] = 18_400_000
    return d


STATS = ["disk", "growth", "heatmap", "library", "playback", "streaks", "top-movies", "top-shows", "torrents", "upcoming", "uptime", "users", "watch"]
ROUTES = {
    "/v1/dashboard": dashboard,
    "/v1/seerr/api/v1/request": lambda: fixture("seerr-requests"),
    "/v1/seerr/api/v1/request/count": lambda: {"pending": 1, "total": 3},
    "/v1/channels/requests": lambda: fixture("channel-requests"),
    "/v1/livetv/lineup": lambda: fixture("livetv-lineup"),
    "/v1/livetv/holds": lambda: {"holds": [{"id": "h1", "userId": "0", "channelId": "c1", "title": "Harbor United at Northport", "start": at(20), "end": at(23)}]},
    "/v1/family/people": lambda: fixture("family-people"),
    "/v1/radarr/api/v3/queue": lambda: fixture("radarr-queue"),
    "/v1/sonarr/api/v3/queue": lambda: fixture("sonarr-queue"),
    "/v1/radarr/api/v3/wanted/missing": lambda: fixture("radarr-missing"),
    "/v1/sonarr/api/v3/wanted/missing": lambda: fixture("sonarr-missing"),
    "/v1/qbit/api/v2/torrents/info": lambda: fixture("qbit-torrents"),
    "/v1/arr/radarr/library": lambda: [movie(n) for n in range(1, 13)],
    "/v1/arr/radarr/options": lambda: {"profiles": [{"id": 4, "name": "HD"}], "folders": [{"id": 1, "path": "/films", "accessible": True}], "tags": []},
    "/v1/radarr/api/v3/movie/1": lambda: movie(1),
    "/v1/radarr/api/v3/moviefile": lambda: [],
    "/v1/radarr/api/v3/extrafile": lambda: [],
    "/v1/family/me": lambda: {"person": {"id": "1", "name": "Ada"}, "liveTV": True, "canRequest": True},
    "/v1/family/home": lambda: {
        "requests": [{**title(3, "downloading", progress=0.45), "id": 3, "created": at(-5)}, {**title(7, "waiting"), "id": 7, "created": at(-20)}],
        "picks": [title(n, "none") for n in (8, 9, 10)], "new": [title(n) for n in (1, 4, 5, 6)]},
    "/v1/family/library": lambda: {"titles": [title(n) for n in range(1, 13)]},
    "/v1/family/search": lambda: {"results": [title(n) for n in range(1, 7)]},
    "/v1/family/continue": lambda: {"videos": [video(2, 3120, 1500), video(4, 6900, 2400)]},
    "/v1/family/suggestions": lambda: {"rows": [{"here": True, "titles": [title(n) for n in (6, 9, 11, 12)]},
                                                 {"because": "Small Hours", "titles": [title(n, "none") for n in (10, 7, 3)]}]},
    "/v1/family/leaving": lambda: {"titles": [{**title(5), "itemId": "i5", "goes": at(24 * 6)[:10]}]},
    "/v1/family/friends": lambda: {"people": [{"id": "2", "name": "Bo"}]},
    "/v1/family/sent": lambda: {"sent": []},
    "/v1/family/channels": lambda: {"requests": []},
    "/v1/family/replay": lambda: {"recordings": []},
    "/v1/family/livetv": lambda: {"channels": channels()},
    "/v1/family/livetv/reservations": lambda: {"reservations": []},
    "/v1/family/livetv/games": lambda: {"games": [
        {"channelId": "c1", "sport": "soccer", "league": "Coast League", "title": "Coast League", "teams": ["Harbor United", "Northport"], "start": at(-0.6), "end": at(0.9)},
        {"channelId": "c1", "sport": "basketball", "league": "City Basketball", "title": "City Basketball", "teams": ["Eastvale", "Two Rivers"], "start": at(3), "end": at(5)}]},
    "/v1/family/titles/movie/1": lambda: {**title(1), "backdrop": None, "tagline": "Every tide brings something back.", "genres": ["Drama", "Mystery"],
                                          "rating": 7.8, "runtime": 118, "requestedByYou": False},
    "/v1/family/titles/movie/1/play": lambda: video(1, 7080, 1900),
    "/v1/family/titles/movie/1/similar": lambda: {"titles": [title(n, "none") for n in (3, 4, 6, 7)]},
    **{f"/v1/seerr/api/v1/{path}": (lambda n=n, path=path: {"id": int(path.split("/")[1]), "title": NAMES[n], "name": NAMES[n], "posterPath": f"/{n}.jpg", "overview": title(1)["overview"]})
       for n, path in enumerate(["movie/693134", "tv/95480", "movie/1022789"])},
    **{f"/v1/stats/{s}": (lambda s=s: fixture(f"stat-{s}")) for s in STATS},
    "/v1/stats/suggestions": lambda: fixture("stat-suggestions"),
}


def poster(n, w=200, h=300):
    """A sky, a sun and a hill, in colors of its own."""
    top = [(n * 67) % 150 + 30, (n * 41) % 120 + 40, (n * 97) % 130 + 70]
    rows = bytearray()
    for y in range(h):
        rows.append(0)
        shade = [min(255, int(c * (0.55 + 0.9 * y / h))) for c in top]
        for x in range(w):
            sun = (x - 40 - (n * 37) % 120) ** 2 + (y - 90) ** 2 < 900
            hill = y > h * 0.68 + 24 * ((x - w / 2) / w) ** 2 * (n % 5 - 2)
            rows += bytes((244, 225, 190) if sun else [c // 3 for c in top] if hill else shade)

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(rows), 1)) + chunk(b"IEND", b""))


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        path = urlparse(self.path).path
        if path.startswith("/v1/img/"):
            digits = "".join(c for c in path.removeprefix("/v1/img/").replace("poster-500", "").replace("v3", "") if c.isdigit())
            return self.answer(200, "image/png", poster(int(digits[-3:] or 1)))
        if path in ROUTES:
            return self.answer(200, "application/json", json.dumps(ROUTES[path]()).encode())
        print("nothing for", path, flush=True)
        self.answer(404, "application/json", b'{"error":{"code":"not_found","message":"Not here"}}')

    def do_POST(self):
        self.answer(204, "application/json", b"")

    def answer(self, status, kind, body):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8099), Handler).serve_forever()
