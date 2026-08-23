#!/usr/bin/env python3
"""Transparent Ollama HTTP proxy that records provider-emitted reasoning.

OpenCode 1.18.x drops Ollama's streamed ``delta.reasoning`` field. This proxy
keeps the response byte-for-byte equivalent for OpenCode while copying only
the reasoning chunks to a host-side JSONL file. It also sets ``think: true``
on OpenAI-compatible chat-completion requests so the capture is explicit.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import threading
import urllib.error
import urllib.request
import uuid
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any


HOP_BY_HOP_HEADERS = {
    "connection",
    "content-length",
    "host",
    "keep-alive",
    "proxy-authenticate",
    "proxy-authorization",
    "te",
    "trailer",
    "transfer-encoding",
    "upgrade",
}


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def normalize_text(value: str) -> str:
    return value.replace("\r\n", "\n").replace("\r", "\n").rstrip()


def collect_strings(value: Any) -> list[str]:
    if isinstance(value, str):
        return [value]
    if isinstance(value, list):
        result: list[str] = []
        for item in value:
            result.extend(collect_strings(item))
        return result
    if isinstance(value, dict):
        result = []
        for item in value.values():
            result.extend(collect_strings(item))
        return result
    return []


class JsonlCapture:
    def __init__(self, path: Path, expected_instructions: Path | None = None) -> None:
        self.path = path
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.Lock()
        self._sequence: dict[str, int] = {}
        self.expected_instructions_path = expected_instructions
        self.expected_instructions_text: str | None = None
        self.expected_instructions_sha256: str | None = None
        if expected_instructions is not None:
            raw = expected_instructions.read_bytes()
            self.expected_instructions_text = normalize_text(raw.decode("utf-8-sig"))
            self.expected_instructions_sha256 = hashlib.sha256(raw).hexdigest()
        self.path.write_text("", encoding="utf-8")

    def write(self, event: dict[str, Any]) -> None:
        request_id = str(event.get("request_id", ""))
        with self._lock:
            if request_id:
                sequence = self._sequence.get(request_id, 0) + 1
                self._sequence[request_id] = sequence
                event["sequence"] = sequence
            with self.path.open("a", encoding="utf-8", newline="\n") as handle:
                handle.write(json.dumps(event, ensure_ascii=False) + "\n")

    def capture_payload(self, payload: Any, request_id: str) -> None:
        if not isinstance(payload, dict):
            return
        for choice in payload.get("choices", []):
            if not isinstance(choice, dict):
                continue
            message = choice.get("delta") or choice.get("message") or {}
            if not isinstance(message, dict):
                continue
            for field in ("reasoning", "reasoning_content", "thinking"):
                text = message.get(field)
                if isinstance(text, str) and text:
                    self.write(
                        {
                            "type": "provider_reasoning",
                            "timestamp_utc": utc_now(),
                            "request_id": request_id,
                            "field": field,
                            "text": text,
                        }
                    )

    def capture_context_verification(self, payload: Any, request_id: str) -> None:
        if self.expected_instructions_text is None or not isinstance(payload, dict):
            return
        matched_roles: list[str] = []
        for message in payload.get("messages", []):
            if not isinstance(message, dict):
                continue
            content = normalize_text("\n".join(collect_strings(message.get("content"))))
            if self.expected_instructions_text in content:
                matched_roles.append(str(message.get("role", "unknown")))
        self.write(
            {
                "type": "provider_context_verification",
                "timestamp_utc": utc_now(),
                "request_id": request_id,
                "expected_instructions_path": str(self.expected_instructions_path),
                "expected_instructions_sha256": self.expected_instructions_sha256,
                "exact_instructions_present": bool(matched_roles),
                "matched_message_roles": matched_roles,
            }
        )


def make_handler(upstream: str, capture: JsonlCapture):
    class ReasoningProxyHandler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format: str, *args: Any) -> None:
            return

        def do_GET(self) -> None:  # noqa: N802
            if self.path == "/health":
                data = b'{"status":"ok"}\n'
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return
            self._forward()

        def do_POST(self) -> None:  # noqa: N802
            self._forward()

        def _forward(self) -> None:
            request_id = uuid.uuid4().hex
            length = int(self.headers.get("Content-Length", "0"))
            body = self.rfile.read(length) if length else None
            model = None
            thinking_requested = False
            request_json_for_context: dict[str, Any] | None = None

            if body and self.path.rstrip("/").endswith("/chat/completions"):
                try:
                    request_json = json.loads(body)
                    if isinstance(request_json, dict):
                        model = request_json.get("model")
                        request_json_for_context = request_json
                        request_json["think"] = True
                        thinking_requested = True
                        body = json.dumps(request_json, ensure_ascii=False).encode("utf-8")
                except (UnicodeDecodeError, json.JSONDecodeError):
                    pass

            capture.write(
                {
                    "type": "provider_request_start",
                    "timestamp_utc": utc_now(),
                    "request_id": request_id,
                    "method": self.command,
                    "path": self.path,
                    "model": model,
                    "think_injected": thinking_requested,
                }
            )
            if request_json_for_context is not None:
                capture.capture_context_verification(request_json_for_context, request_id)

            headers = {
                name: value
                for name, value in self.headers.items()
                if name.lower() not in HOP_BY_HOP_HEADERS
            }
            headers["Accept-Encoding"] = "identity"
            upstream_request = urllib.request.Request(
                upstream.rstrip("/") + self.path,
                data=body,
                headers=headers,
                method=self.command,
            )

            try:
                with urllib.request.urlopen(upstream_request, timeout=3600) as response:
                    content_type = response.headers.get("Content-Type", "")
                    if "text/event-stream" in content_type:
                        self._stream_response(response, capture, request_id)
                    else:
                        self._buffered_response(response, capture, request_id)
            except urllib.error.HTTPError as error:
                self._buffered_response(error, capture, request_id)
            except Exception as error:  # noqa: BLE001
                message = json.dumps({"error": str(error)}).encode("utf-8")
                self.send_response(502)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(message)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(message)
                capture.write(
                    {
                        "type": "provider_request_error",
                        "timestamp_utc": utc_now(),
                        "request_id": request_id,
                        "error": str(error),
                    }
                )
            finally:
                self.close_connection = True

        def _send_upstream_headers(self, response: Any, content_length: int | None) -> None:
            self.send_response(response.status)
            for name, value in response.headers.items():
                if name.lower() not in HOP_BY_HOP_HEADERS:
                    self.send_header(name, value)
            if content_length is not None:
                self.send_header("Content-Length", str(content_length))
            self.send_header("Connection", "close")
            self.end_headers()

        def _buffered_response(self, response: Any, capture: JsonlCapture, request_id: str) -> None:
            data = response.read()
            try:
                capture.capture_payload(json.loads(data), request_id)
            except (UnicodeDecodeError, json.JSONDecodeError):
                pass
            self._send_upstream_headers(response, len(data))
            self.wfile.write(data)
            capture.write(
                {
                    "type": "provider_request_finish",
                    "timestamp_utc": utc_now(),
                    "request_id": request_id,
                    "status": response.status,
                }
            )

        def _stream_response(self, response: Any, capture: JsonlCapture, request_id: str) -> None:
            self._send_upstream_headers(response, None)
            for line in response:
                if line.startswith(b"data:"):
                    raw = line[5:].strip()
                    if raw and raw != b"[DONE]":
                        try:
                            capture.capture_payload(json.loads(raw), request_id)
                        except (UnicodeDecodeError, json.JSONDecodeError):
                            pass
                self.wfile.write(line)
                self.wfile.flush()
            capture.write(
                {
                    "type": "provider_request_finish",
                    "timestamp_utc": utc_now(),
                    "request_id": request_id,
                    "status": response.status,
                }
            )

    return ReasoningProxyHandler


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=11435)
    parser.add_argument("--upstream", default="http://127.0.0.1:11434")
    parser.add_argument("--log", type=Path, required=True)
    parser.add_argument("--expected-instructions", type=Path)
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    expected = args.expected_instructions.resolve() if args.expected_instructions else None
    capture = JsonlCapture(args.log.resolve(), expected)
    server = ThreadingHTTPServer((args.host, args.port), make_handler(args.upstream, capture))
    print(f"reasoning proxy ready on {args.host}:{args.port}; log={capture.path}", flush=True)
    try:
        server.serve_forever(poll_interval=0.2)
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
