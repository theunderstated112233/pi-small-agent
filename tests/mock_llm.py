"""Scripted OpenAI-compatible chat endpoint, for testing Pi extensions without API credit.

    python3 mock_llm.py PORT SCRIPT.json LOG.jsonl

SCRIPT.json is a list of steps: ["tool_name", {arguments}] for a tool call, or null for a
final text answer. Each request gets the step whose index is the number of tool results
already in the conversation. Every request body is appended to LOG.jsonl.
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT, SCRIPT_PATH, LOG_PATH = int(sys.argv[1]), sys.argv[2], sys.argv[3]
SCRIPT = json.load(open(SCRIPT_PATH))


def reply_for(step, n):
    if step is None:
        return {"role": "assistant", "content": "Done with the scripted test."}, "stop"
    name, args = step
    call = {"id": f"call_{n}", "type": "function", "function": {"name": name, "arguments": json.dumps(args)}}
    return {"role": "assistant", "content": None, "tool_calls": [call]}, "tool_calls"


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("content-length", 0))))
        with open(LOG_PATH, "a") as f:
            f.write(json.dumps(body) + "\n")
        n = sum(1 for m in body.get("messages", []) if m.get("role") == "tool")
        msg, finish = reply_for(SCRIPT[min(n, len(SCRIPT) - 1)], n)
        usage = {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2}
        if body.get("stream"):
            delta = {"role": "assistant"}
            if msg.get("content"):
                delta["content"] = msg["content"]
            if msg.get("tool_calls"):
                delta["tool_calls"] = [dict(tc, index=i) for i, tc in enumerate(msg["tool_calls"])]
            chunks = [
                {"id": "x", "object": "chat.completion.chunk", "model": "mock",
                 "choices": [{"index": 0, "delta": delta, "finish_reason": None}]},
                {"id": "x", "object": "chat.completion.chunk", "model": "mock",
                 "choices": [{"index": 0, "delta": {}, "finish_reason": finish}], "usage": usage},
            ]
            self.send_response(200)
            self.send_header("content-type", "text/event-stream")
            self.end_headers()
            for c in chunks:
                self.wfile.write(f"data: {json.dumps(c)}\n\n".encode())
            self.wfile.write(b"data: [DONE]\n\n")
        else:
            data = json.dumps({"id": "x", "object": "chat.completion", "model": "mock", "usage": usage,
                               "choices": [{"index": 0, "message": msg, "finish_reason": finish}]}).encode()
            self.send_response(200)
            self.send_header("content-type", "application/json")
            self.send_header("content-length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)


HTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
