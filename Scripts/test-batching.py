#!/usr/bin/env python3
"""Check the real app's speech → batch → HTTP path using synthetic text only."""
import json
import re
import subprocess
import sys
import tempfile
import threading
import time
from collections import defaultdict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


requests = defaultdict(list)
instructions = defaultdict(list)
failures = []
active = 0
peak = 0
lock = threading.Lock()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        global active, peak
        counted = False
        try:
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            responses = "input" in body
            text = body["input"] if responses else body["messages"][-1]["content"]
            assert body["model"] == "fixture-model"
            assert self.headers.get("Authorization") == "Bearer fixture-key"
            assert self.path in ("/success", "/failure"), self.path
            with lock:
                active += 1
                counted = True
                peak = max(peak, active)
                entries = requests[(responses, self.path)]
                entries.append(text)
                instructions[(responses, self.path)].append(
                    body["instructions"] if responses else body["messages"][0]["content"])
                number = len(entries)
            error = self.path == "/failure" and number == 1
            result = ("SUCCESS" if self.path == "/success" else "RETRY") + f"_REPLY_{number}"
            time.sleep(0.15)  # Keep the request busy while synthetic speech accumulates.
            with lock:
                active -= 1
                counted = False
            if error:
                self.send_response(500)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            if responses:
                events = [{"type": "response.output_text.delta", "delta": result},
                          {"type": "response.completed"}]
            else:
                events = [{"choices": [{"delta": {"content": result}, "finish_reason": None}]},
                          {"choices": [{"delta": {}, "finish_reason": "stop"}]}]
            payload = "".join("data: " + json.dumps(event) + "\n\n" for event in events).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            self.wfile.flush()
        except Exception as error:
            failures.append(repr(error))
        finally:
            if counted:
                with lock:
                    active -= 1


def new_block_ids(text):
    new_part = text.split("Новые завершённые блоки — весь накопленный пакет", 1)[1]
    new_part = new_part.split("Явный запрос пользователя / задача на этот пакет:", 1)[0]
    return [int(value) for value in re.findall(r"BLOCK_(\d+):", new_part)]


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
try:
    for responses in (False, True):
        command = [sys.argv[1], "--test-batching", f"http://127.0.0.1:{server.server_port}"]
        if responses:
            command.append("--responses")
        with tempfile.TemporaryDirectory(prefix="MeetingAssist-journal-fixture-") as directory:
            command.extend(["--journal-fixture", directory])
            result = subprocess.run(command, capture_output=True, text=True, timeout=30)
            assert result.returncode == 0, (result.stdout, result.stderr)
            assert "BATCHING_MODEL_OK" in result.stdout, result.stdout
            for name in ("success", "failure", "cancelled"):
                # Meetings are saved into year/month/day subfolders.
                folders = [path for path in (Path(directory) / name).glob("*/*/*") if path.is_dir()]
                assert len(folders) == 1, folders
                folder = folders[0]
                files = list(folder.iterdir())
                assert len(files) == 4, files
                journal = json.loads(next(folder.glob("*-ИИ.json")).read_text())
                ordinary = json.loads(next(path for path in folder.glob("*.json") if not path.name.endswith("-ИИ.json")).read_text())
                assert journal["meetingID"] == ordinary["meetingID"]
                assert journal["savedAt"] == ordinary["savedAt"]
                assert journal["transcript"] == ordinary["transcript"]
                entries = journal["requests"]
                if name == "cancelled":
                    assert len(entries) == 1 and entries[0]["status"] == "cancelled"
                    assert entries[0].get("sentAt") is None and not entries[0]["answer"]
                else:
                    received = requests[(responses, "/" + name)]
                    assert [entry["input"] for entry in entries] == received, "Journal differs from actual HTTP input"
                    assert [entry["systemInstructions"] for entry in entries] == instructions[(responses, "/" + name)]
                    expected = ["completed"] * 5 if name == "success" else ["failed", "completed"]
                    assert [entry["status"] for entry in entries] == expected
                    for index, entry in enumerate(entries, start=1):
                        assert entry["sentAt"] and entry["finishedAt"]
                        prefix = "SUCCESS" if name == "success" else "RETRY"
                        answer = f"{prefix}_REPLY_{index}" if entry["status"] == "completed" else ""
                        assert entry["answer"] == answer
                        assert [int(re.search(r"BLOCK_(\d+):", block["text"])[1]) for block in entry["newBlocks"]] == new_block_ids(received[index - 1])
                for path in files:
                    text = path.read_text()
                    assert "fixture-key" not in text and "127.0.0.1" not in text, "Credentials or endpoint leaked"
        success = requests[(responses, "/success")]
        retry = requests[(responses, "/failure")]
        assert [new_block_ids(text) for text in success] == [[1, 2], [3, 4, 5], [6], [7], [8]]
        assert [new_block_ids(text) for text in retry] == [[9], [9, 10, 11]]
        assert "Вы: BLOCK_1" in success[0] and "Собеседники: BLOCK_2" in success[0]
        for index, text in enumerate(success[1:], start=1):
            assert "Нужно конспектировать эту встречу." in text
            assert f"SUCCESS_REPLY_{index}" in text
        assert "Сохраняй решения в конспекте." in success[1]
        print("PASS model batching, exact exported journal vs HTTP, context, threshold, manual sending, retry, Stop:",
              "Responses" if responses else "Chat Completions")
    assert not failures, failures
    assert peak == 1, f"Overlapping AI requests: {peak}"
    assert sum(map(len, requests.values())) == 14
    print("BATCHING_HTTP_CHECKS_OK: 14 requests, peak concurrency 1, every block accounted for")
finally:
    server.shutdown()
    server.server_close()
