#!/usr/bin/env python3
"""Exercise the real HTTP client against a loopback-only protocol fixture."""
import json
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


requests = []
failures = []


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        try:
            request = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
            requests.append(self.path)
            assert self.headers.get("Authorization") is None
            assert request["model"] == "fixture-model"
            assert request["stream"] is True
            responses = "responses" in self.path
            assert ("input" if responses else "messages") in request
            effort = self.path.split("/")[2] if self.path.startswith("/reasoning/") else None
            if effort:
                if responses:
                    assert request["reasoning"] == {"effort": effort}
                    assert "reasoning_effort" not in request
                    if effort == "none":
                        assert request["max_output_tokens"] == 800
                    else:
                        assert "max_output_tokens" not in request
                else:
                    assert request["reasoning_effort"] == effort
                    assert "reasoning" not in request
            else:
                assert "reasoning" not in request and "reasoning_effort" not in request
            if self.path.startswith("/error/"):
                self.send_response(int(self.path.split("/")[-1]))
                self.end_headers()
                return
            if self.path == "/redirect":
                self.send_response(307)
                self.send_header("Location", "/unexpected-redirect")
                self.end_headers()
                return
            if responses:
                events = [
                    {"type": "response.output_text.delta", "delta": "Готово"},
                    {"type": "response.completed"},
                ]
                full = {"status": "completed", "output": [{"content": [{"type": "output_text", "text": "Готово"}]}]}
            else:
                events = [
                    {"choices": [{"index": 0, "delta": {"content": "Готово"}, "finish_reason": None}]},
                    {"choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}]},
                ]
                full = {"choices": [{"message": {"content": "Готово"}, "finish_reason": "stop"}]}
            if effort and effort != "none":
                if responses:
                    events.insert(0, {"type": "response.reasoning_summary_text.delta", "delta": "REASONING_ONLY"})
                else:
                    events.insert(0, {"choices": [{"index": 0, "delta": {"reasoning_content": "REASONING_ONLY"}, "finish_reason": None}]})
            if "truncated" in self.path:
                events = events[:1]
            if "length" in self.path:
                events[-1]["choices"][0]["finish_reason"] = "length"
            if "json" in self.path:
                body = json.dumps(full, ensure_ascii=False).encode()
                content_type = "application/json"
            else:
                body = "".join("data: " + json.dumps(event, ensure_ascii=False) + "\r\n\r\n" for event in events).encode()
                if "no-blank" in self.path:
                    body = body.rstrip(b"\r\n")
                content_type = "text/event-stream"
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            # Split inside UTF-8 characters and SSE delimiters to exercise byte streaming.
            for offset in range(0, len(body), 7):
                self.wfile.write(body[offset:offset + 7])
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception as error:
            failures.append(repr(error))


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
base = "http://127.0.0.1:" + str(server.server_port)
cases = [
    ("/v1", False, True),
    ("/v1", True, True),
    ("/custom/no-blank", False, True),
    ("/custom/json", False, True),
    ("/custom/responses-json", True, True),
    ("/custom/truncated", False, False),
    ("/custom/length", False, False),
    ("/error/400", False, False),
    ("/error/401", False, False),
    ("/error/404", False, False),
    ("/error/responses/422", True, False),
    ("/error/429", False, False),
    ("/redirect", False, False),
]
cases = [(path, responses, success, None) for path, responses, success in cases]
cases += [(f"/reasoning/{effort}/{'responses' if responses else 'chat'}", responses, True, effort)
          for responses in (False, True)
          for effort in ("none", "minimal", "low", "medium", "high", "xhigh", "max")]
try:
    for path, responses, success, effort in cases:
        command = [sys.argv[1], "--test-api", base + path]
        if responses:
            command.append("--responses")
        if effort:
            command += ["--reasoning", effort]
        result = subprocess.run(command, capture_output=True, text=True, timeout=15)
        assert (result.returncode == 0) == success, (path, result.stdout, result.stderr)
        if success:
            assert "API_DELTA: Готово" in result.stdout, (path, result.stdout)
            assert "API_TEST_OK" in result.stdout
            assert "REASONING_ONLY" not in result.stdout
        if path in ("/error/400", "/error/responses/422"):
            assert "По умолчанию сервера" in result.stderr
        print("PASS", path, "Responses" if responses else "Chat Completions")
    assert "/unexpected-redirect" not in requests
    assert len(requests) == len(cases), requests
    assert not failures, failures
    print("HTTP_API_CHECKS_OK:", len(cases))
finally:
    server.shutdown()
    server.server_close()
