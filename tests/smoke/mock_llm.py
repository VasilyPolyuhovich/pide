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
"""
import json
import sys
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
    def log_message(self, *args):
        pass

    def do_GET(self):
        body = json.dumps({"object": "list", "data": [{"id": "mock-model", "object": "model"}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        req = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        with open(LOG, "a") as f:
            f.write(json.dumps({"path": self.path, "request": req}) + "\n")
        done = sum(1 for m in req.get("messages", []) if m.get("role") == "tool")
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
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()
        for e in events:
            self.wfile.write(b"data: " + json.dumps(e).encode() + b"\n\n")
        usage = {"id": "mock-1", "object": "chat.completion.chunk", "created": 0, "model": "mock-model",
                 "choices": [], "usage": {"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15}}
        self.wfile.write(b"data: " + json.dumps(usage).encode() + b"\n\ndata: [DONE]\n\n")
        self.wfile.flush()


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
