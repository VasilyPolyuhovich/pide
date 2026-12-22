#!/usr/bin/env python3
"""Minimal OpenAI-compatible chat-completions server for pide smoke runs.

Replays a script of steps (JSON list): each step is either
  {"tool": "<name>", "args": {...}}   -> one streamed tool call
  {"text": "..."}                     -> streamed final text
The step is chosen by the number of tool results already in the request, so
every round trip advances the script; past its end the reply is plain text. "$path" in args is replaced by the
path parameter name the tool declares (AFT uses filePath, Pi uses path).
A script may instead be {"sequences": [{"match": "...", "steps": [...]}, ...]}:
the first sequence whose "match" occurs in the request's first user message
is used (a subagent child gets its own task as that message), "" matches all.
Every request is appended to <log> as one JSON line.

Usage: mock_llm.py <port> <script.json> <log.jsonl>
With MOCK_TLS_CERT and MOCK_TLS_KEY set, it serves HTTPS. Each logged request
carries its Authorization header, so a test can check which key arrived.
MOCK_DELAY_FIRST (seconds) delays the first response, to test long waits.
"""
import json
import os
import ssl
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT, SCRIPT, LOG = int(sys.argv[1]), sys.argv[2], sys.argv[3]
with open(SCRIPT) as f:
    SCRIPT_DATA = json.load(f)
SEQUENCES = SCRIPT_DATA["sequences"] if isinstance(SCRIPT_DATA, dict) else [{"match": "", "steps": SCRIPT_DATA}]


def text_of(content):
    if isinstance(content, list):
        return " ".join(p.get("text", "") for p in content if isinstance(p, dict))
    return content or ""


def steps_for(messages):
    first = next((text_of(m.get("content")) for m in messages if m.get("role") == "user"), "")
    for seq in SEQUENCES:
        if seq.get("match", "") in first:
            return seq["steps"]
    return [{"text": "mock: no sequence matches " + first[:80]}]


def path_param(tools, name):
    for t in tools or []:
        fn = t.get("function", {})
        if fn.get("name") == name:
            props = fn.get("parameters", {}).get("properties", {})
            for key in ("path", "filePath", "file_path"):
                if key in props:
                    return key
    return "path"


def chunk(delta, finish=None):
    return {
        "id": "mock-1",
        "object": "chat.completion.chunk",
        "created": 0,
        "model": "mock-model",
        "choices": [{"index": 0, "delta": delta, "finish_reason": finish}],
    }


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *args):
        pass

    def do_GET(self):
        body = json.dumps({"object": "list", "data": [{"id": "mock-model", "object": "model"}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def read_body(self):
        # Plain or chunked: srt's TLS-terminating proxy forwards bodies chunked.
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            body = b""
            while True:
                size = int(self.rfile.readline().split(b";")[0].strip(), 16)
                if size == 0:
                    while self.rfile.readline() not in (b"\r\n", b"\n", b""):
                        pass
                    return body
                body += self.rfile.read(size)
                self.rfile.readline()
        return self.rfile.read(int(self.headers.get("Content-Length", 0)))

    def do_POST(self):
        req = json.loads(self.read_body() or b"{}")
        with open(LOG, "a") as f:
            f.write(json.dumps({"path": self.path, "authorization": self.headers.get("Authorization", ""),
                                "request": req}) + "\n")
        done = sum(1 for m in req.get("messages", []) if m.get("role") == "tool")
        delay = float(os.environ.get("MOCK_DELAY_FIRST", "0") or 0)
        if delay and done == 0:
            time.sleep(delay)
        steps = steps_for(req.get("messages", []))
        # Past the end of the script: finish with text instead of repeating
        # the last step (a repeated tool call would loop forever).
        step = steps[done] if done < len(steps) else {"text": "SMOKE-END"}
        if "tool" in step:
            args = {}
            for k, v in step["args"].items():
                args[path_param(req.get("tools"), step["tool"]) if k == "$path" else k] = v
            call = {"index": 0, "id": f"call_{done}", "type": "function",
                    "function": {"name": step["tool"], "arguments": json.dumps(args)}}
            events = [chunk({"role": "assistant", "tool_calls": [call]}), chunk({}, "tool_calls")]
        else:
            events = [chunk({"role": "assistant", "content": step["text"]}), chunk({}, "stop")]
        # HTTP/1.1 chunked, like vLLM: one chunk per SSE event.
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        usage = {"id": "mock-1", "object": "chat.completion.chunk", "created": 0, "model": "mock-model",
                 "choices": [], "usage": {"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15}}
        frames = [b"data: " + json.dumps(e).encode() + b"\n\n" for e in events + [usage]] + [b"data: [DONE]\n\n"]
        for frame in frames:
            self.wfile.write(b"%x\r\n%s\r\n" % (len(frame), frame))
            self.wfile.flush()
        self.wfile.write(b"0\r\n\r\n")
        self.wfile.flush()


server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
if os.environ.get("MOCK_TLS_CERT"):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(os.environ["MOCK_TLS_CERT"], os.environ["MOCK_TLS_KEY"])
    server.socket = ctx.wrap_socket(server.socket, server_side=True)
server.serve_forever()
