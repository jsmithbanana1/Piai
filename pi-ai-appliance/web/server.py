#!/usr/bin/python3
import json
import mimetypes
import os
import sqlite3
import subprocess
import threading
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote, urlparse

ROOT = Path("/opt/pi-ai/web")
STATIC = ROOT / "static"
LLAMA_URL = "http://127.0.0.1:8080"
METADATA = Path("/opt/pi-ai/models/metadata.json")
MODEL_ENV = Path("/etc/pi-ai/model.env")
DOC_DB = Path("/var/lib/pi-ai/documents.db")
MAX_UPLOAD = 512 * 1024

DOC_DB.parent.mkdir(parents=True, exist_ok=True)
with sqlite3.connect(DOC_DB) as db:
    db.execute("PRAGMA journal_mode=WAL")
    db.execute("CREATE VIRTUAL TABLE IF NOT EXISTS documents USING fts5(name, body)")

def active_model():
    values = {}
    if MODEL_ENV.exists():
        for line in MODEL_ENV.read_text(encoding="ascii").splitlines():
            if "=" in line:
                k, v = line.split("=", 1)
                values[k] = v
    return values.get("MODEL_ID", "unknown")

class Handler(BaseHTTPRequestHandler):
    server_version = "PiAI/1.0"

    def log_message(self, fmt, *args):
        print("%s - %s" % (self.address_string(), fmt % args))

    def send_json(self, status, value):
        data = json.dumps(value).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def proxy_llama(self, path, body=None, streaming=False):
        req = urllib.request.Request(
            LLAMA_URL + path,
            data=body,
            headers={"Content-Type": "application/json"},
            method="POST" if body is not None else "GET",
        )
        try:
            with urllib.request.urlopen(req, timeout=300) as response:
                if streaming:
                    self.send_response(200)
                    self.send_header("Content-Type", "text/event-stream")
                    self.send_header("Cache-Control", "no-cache")
                    self.send_header("X-Accel-Buffering", "no")
                    self.end_headers()
                    while True:
                        chunk = response.read(4096)
                        if not chunk:
                            break
                        self.wfile.write(chunk)
                        self.wfile.flush()
                else:
                    data = response.read()
                    self.send_response(response.status)
                    self.send_header("Content-Type", response.headers.get("Content-Type", "application/json"))
                    self.send_header("Content-Length", str(len(data)))
                    self.end_headers()
                    self.wfile.write(data)
        except urllib.error.HTTPError as exc:
            self.send_json(exc.code, {"error": "The local AI service returned an error"})
        except (urllib.error.URLError, TimeoutError):
            self.send_json(503, {"error": "Local AI service is unavailable"})

    def do_GET(self):
        path = unquote(urlparse(self.path).path)
        if path == "/api/status":
            self.send_json(200, {"offline": True, "active_model": active_model()})
            return
        if path == "/api/models":
            try:
                data = json.loads(METADATA.read_text(encoding="utf-8"))
                self.send_json(200, {"models": data["models"], "active": active_model()})
            except Exception:
                self.send_json(500, {"error": "Model metadata is unavailable"})
            return
        if path.startswith("/api/doc/search"):
            query = urllib.parse.parse_qs(urlparse(self.path).query).get("q", [""])[0][:200]
            if not query:
                self.send_json(200, {"results": []})
                return
            try:
                with sqlite3.connect(DOC_DB) as db:
                    rows = db.execute(
                        "SELECT name, substr(body, 1, 300) FROM documents WHERE documents MATCH ? LIMIT 20",
                        (query,),
                    ).fetchall()
                self.send_json(200, {"results": [{"name": r[0], "snippet": r[1]} for r in rows]})
            except sqlite3.Error:
                self.send_json(400, {"error": "Invalid search query"})
            return
        if path == "/api/health":
            self.proxy_llama("/health")
            return
        if path == "/":
            path = "/index.html"
        target = (STATIC / path.lstrip("/")).resolve()
        if STATIC.resolve() not in target.parents:
            self.send_json(403, {"error": "Forbidden"})
            return
        if not target.is_file():
            self.send_json(404, {"error": "Not found"})
            return
        data = target.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", mimetypes.guess_type(target.name)[0] or "application/octet-stream")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        path = unquote(urlparse(self.path).path)
        length = int(self.headers.get("Content-Length", "0"))
        if length > MAX_UPLOAD:
            self.send_json(413, {"error": "Upload exceeds 512 KB"})
            return
        body = self.rfile.read(length)
        if path == "/api/model/switch":
            try:
                payload = json.loads(body)
                model_id = payload["id"]
                if not isinstance(model_id, str) or len(model_id) > 80 or not model_id.replace("-", "").replace("_", "").isalnum():
                    raise ValueError
                result = subprocess.run(
                    ["/usr/bin/sudo", "-n", "/opt/pi-ai/scripts/model-switch.sh", model_id],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    timeout=180,
                )
                if result.returncode == 0:
                    self.send_json(200, {"ok": True, "active": active_model()})
                else:
                    detail = result.stderr.decode("utf-8", "replace")[-500:]
                    self.send_json(500, {"error": "Model switch failed", "detail": detail})
            except (json.JSONDecodeError, KeyError, ValueError, subprocess.TimeoutExpired):
                self.send_json(400, {"error": "Invalid model request"})
            return
        if path == "/api/chat":
            try:
                payload = json.loads(body)
                messages = payload.get("messages")
                if not isinstance(messages, list) or len(messages) > 40:
                    raise ValueError
                clean = []
                for message in messages[-20:]:
                    if not isinstance(message, dict):
                        raise ValueError
                    role = message.get("role")
                    content = message.get("content")
                    if role not in ("system", "user", "assistant") or not isinstance(content, str):
                        raise ValueError
                    if len(content) > 12000:
                        raise ValueError
                    clean.append({"role": role, "content": content[:12000]})
                upstream = {
                    "model": active_model(),
                    "messages": clean,
                    "stream": True,
                    "temperature": 0.7,
                    "max_tokens": 256,
                }
                self.proxy_llama("/v1/chat/completions", json.dumps(upstream).encode("utf-8"), streaming=True)
            except (json.JSONDecodeError, ValueError):
                self.send_json(400, {"error": "Invalid chat request"})
            return
        if path == "/api/doc/add":
            try:
                payload = json.loads(body)
                name = Path(str(payload["name"])).name
                text = payload["text"]
                if not name or not isinstance(text, str) or len(text) > MAX_UPLOAD:
                    raise ValueError
                if name.lower().endswith((".png", ".jpg", ".jpeg", ".gif", ".pdf", ".exe", ".sh")):
                    raise ValueError
                with sqlite3.connect(DOC_DB) as db:
                    db.execute("DELETE FROM documents WHERE name=?", (name,))
                    db.execute("INSERT INTO documents(name, body) VALUES (?, ?)", (name, text[:MAX_UPLOAD]))
                self.send_json(200, {"ok": True, "name": name})
            except (json.JSONDecodeError, KeyError, ValueError, sqlite3.Error):
                self.send_json(400, {"error": "Invalid text document"})
            return
        self.send_json(404, {"error": "Not found"})

def main():
    host = os.environ.get("PI_AI_WEB_HOST", "0.0.0.0")
    port = int(os.environ.get("PI_AI_WEB_PORT", "3000"))
    ThreadingHTTPServer((host, port), Handler).serve_forever()

if __name__ == "__main__":
    main()
