#!/usr/bin/env python3
"""Local web UI for yt-dlp (macOS version).

Standard library only; works with the python3 that ships with the Xcode
Command Line Tools (3.9) or Homebrew. Listens on 127.0.0.1 only.
"""
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

WEB_DIR = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(WEB_DIR)          # downloads are saved here
PORT = int(os.environ.get("YT_WEB_PORT", "8765"))
NO_BROWSER = os.environ.get("YT_WEB_NO_BROWSER") == "1"
LOG_OUT = os.path.join(tempfile.gettempdir(), "yt-web-out.log")
LOG_ERR = os.path.join(tempfile.gettempdir(), "yt-web-err.log")
GRACE_SECONDS = 3          # lets a page reload reconnect before we exit
URL_RE = re.compile(r'^https?://[^\s"]+$')
# Rejecting other Host headers blocks DNS-rebinding attacks from other websites.
ALLOWED_HOSTS = {"localhost:%d" % PORT, "127.0.0.1:%d" % PORT}

# A .command file opened from Finder may not have Homebrew on PATH yet.
for d in ("/opt/homebrew/bin", "/usr/local/bin"):
    if os.path.isdir(d) and d not in os.environ.get("PATH", "").split(os.pathsep):
        os.environ["PATH"] = d + os.pathsep + os.environ.get("PATH", "")

# yt-dlp scans every PATH folder for a JS runtime and crashes on an unreachable
# network path (seen on Windows: a stale \\wsl.localhost\... entry -> WinError 1326).
os.environ["PATH"] = os.pathsep.join(
    p for p in os.environ.get("PATH", "").split(os.pathsep)
    if p and not p.startswith("\\\\"))


def find_ytdlp():
    """Return (path, can_self_update)."""
    override = os.environ.get("YT_DLP")          # for testing
    if override:
        return override, True
    local = os.path.join(ROOT, "yt-dlp_macos")   # standalone binary updates itself with -U
    if os.path.isfile(local):
        return local, True
    found = shutil.which("yt-dlp")                # Homebrew/pip installs update via brew/pip
    return found, False


YTDLP, CAN_UPDATE = find_ytdlp()
VERBOSE = ["-vU"] if CAN_UPDATE else ["-v"]
# A playlist page (/playlist?list=...) downloads every item in order.
# --no-playlist only matters for watch?v=...&list=... links: those fetch the one video.
COMMON = ["--no-playlist"]
MODES = {
    "mp4": VERBOSE + COMMON + ["-f", "bestvideo+bestaudio", "--merge-output-format", "mp4"],
    "mp3": VERBOSE + COMMON + ["-x", "--audio-format", "mp3"],
}
ITEM_RE = re.compile(r"Downloading item (\d+) of (\d+)")
PLAYLIST_RE = re.compile(r"Downloading playlist: ([^\r\n]+)")
ERROR_RE = re.compile(r"^ERROR:", re.M)

lock = threading.Lock()
state = {"proc": None, "job": None, "clients": 0, "ever_connected": False}
stopping = threading.Event()


def read_file(path):
    try:
        with open(path, "rb") as f:
            return f.read().decode("utf-8", errors="replace")
    except OSError:
        return ""


def read_log(err_text, out_text):
    text = err_text + "\n" + out_text + "\n"
    lines = [l for l in re.split(r"\r\n|\r|\n", text) if l.strip()]
    return "\n".join(lines[-200:])


def playlist_progress(err_text, out_text):
    """Parse yt-dlp's playlist messages; None if this is not a playlist."""
    items = ITEM_RE.findall(out_text)
    if not items:
        return None
    index, total = items[-1]
    title = PLAYLIST_RE.search(out_text)
    return {
        "title": title.group(1).strip() if title else "",
        "index": int(index),
        "total": int(total),
        "errors": len(ERROR_RE.findall(err_text)),
        "finished": "Finished downloading playlist" in out_text,
    }


def get_status():
    with lock:
        proc, job = state["proc"], state["job"]
    running, exit_code = False, None
    if proc is not None:
        code = proc.poll()
        running = code is None
        exit_code = code
    err_text, out_text = read_file(LOG_ERR), read_file(LOG_OUT)
    return {"running": running, "exitCode": exit_code, "job": job,
            "playlist": playlist_progress(err_text, out_text),
            "log": read_log(err_text, out_text), "folder": ROOT}


def start_download(url, mode):
    with lock:
        proc = state["proc"]
        if proc is not None and proc.poll() is None:
            return 409, {"error": "busy"}
        if mode not in MODES:
            mode = "mp4"
        url = (url or "").strip()
        if not URL_RE.match(url):
            return 400, {"error": "invalid url"}
        args = [YTDLP] + MODES[mode] + [url]   # list form: no shell, no quoting issues
        print("[%s] %s  %s" % (time.strftime("%H:%M:%S"), mode, url), flush=True)
        with open(LOG_OUT, "wb") as fo, open(LOG_ERR, "wb") as fe:
            state["proc"] = subprocess.Popen(
                args, cwd=ROOT, stdout=fo, stderr=fe, stdin=subprocess.DEVNULL,
                start_new_session=True)    # own process group, so stop can kill ffmpeg too
        state["job"] = {"url": url, "mode": mode}
    return 200, {"ok": True}


def stop_download():
    with lock:
        proc = state["proc"]
    if proc is not None and proc.poll() is None:
        if os.name == "posix":
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        else:
            subprocess.run(["taskkill", "/T", "/F", "/PID", str(proc.pid)],
                           capture_output=True)
    return 200, {"ok": True}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send_bytes(self, code, ctype, body):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def send_json(self, code, obj):
        self.send_bytes(code, "application/json; charset=utf-8",
                        json.dumps(obj).encode("utf-8"))

    def host_ok(self):
        if self.headers.get("Host", "") in ALLOWED_HOSTS:
            return True
        self.send_bytes(403, "text/plain", b"Forbidden")
        return False

    def do_GET(self):
        if not self.host_ok():
            return
        path = self.path.split("?", 1)[0]
        if path in ("/", "/index.html"):
            with open(os.path.join(WEB_DIR, "index.html"), "rb") as f:
                self.send_bytes(200, "text/html; charset=utf-8", f.read())
        elif path == "/status":
            self.send_json(200, get_status())
        elif path == "/events":
            self.serve_events()
        else:
            self.send_bytes(404, "text/plain", b"Not found")

    def do_POST(self):
        if not self.host_ok():
            return
        # Requiring a JSON body forces a CORS preflight, so other websites cannot trigger this.
        if not self.headers.get("Content-Type", "").startswith("application/json"):
            self.send_json(415, {"error": "JSON body required"})
            return
        length = int(self.headers.get("Content-Length") or 0)
        try:
            body = json.loads(self.rfile.read(length) or b"{}")
        except ValueError:
            body = {}
        path = self.path.split("?", 1)[0]
        if path == "/run":
            code, obj = start_download(str(body.get("url", "")), str(body.get("mode", "")))
        elif path == "/stop":
            code, obj = stop_download()
        else:
            code, obj = 404, {"error": "not found"}
        self.send_json(code, obj)

    def serve_events(self):
        """Hold the connection open; a failed write means the page was closed."""
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        with lock:
            state["clients"] += 1
            state["ever_connected"] = True
        try:
            self.wfile.write(b"retry: 1000\n\n")
            self.wfile.flush()
            while not stopping.is_set():
                time.sleep(1)
                self.wfile.write(b": ping\n\n")
                self.wfile.flush()
        except OSError:      # BrokenPipe / ConnectionReset: page closed
            pass
        finally:
            with lock:
                state["clients"] -= 1
            self.close_connection = True


def should_exit(empty_since):
    """Return (exit_now, empty_since)."""
    with lock:
        proc = state["proc"]
        downloading = proc is not None and proc.poll() is None
        idle = state["ever_connected"] and state["clients"] == 0 and not downloading
    if not idle:
        return False, None
    if empty_since is None:
        empty_since = time.monotonic()
    return time.monotonic() - empty_since >= GRACE_SECONDS, empty_since


def main():
    if not YTDLP:
        print("yt-dlp not found. Install it with:  brew install yt-dlp ffmpeg")
        return 1
    if not shutil.which("ffmpeg"):
        print("Warning: ffmpeg not found. MP4 merging and MP3 conversion need it:")
        print("         brew install ffmpeg")
    try:
        server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    except OSError as e:
        print("Cannot listen on port %d: %s" % (PORT, e))
        print("Is the downloader already running in another window?")
        return 1
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()

    url = "http://127.0.0.1:%d/" % PORT
    print("YT downloader: " + url)
    print("yt-dlp: %s%s" % (YTDLP, "" if CAN_UPDATE else "  (update with: brew upgrade yt-dlp)"))
    print("Closing the web page stops the server and this window.")
    print("(If a download is running, it finishes first.)")
    if not NO_BROWSER:
        webbrowser.open(url)

    empty_since = None
    try:
        while True:
            time.sleep(0.5)
            exit_now, empty_since = should_exit(empty_since)
            if exit_now:
                break
    except KeyboardInterrupt:
        stop_download()
    stopping.set()
    server.shutdown()
    server.server_close()
    print("Page closed. Server stopped.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
