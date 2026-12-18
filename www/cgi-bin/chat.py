#!/usr/bin/env python3
"""CGI 转发：POST JSON -> llama-server /v1/chat/completions"""
import json
import os
import sys
import urllib.error
import urllib.request

LLAMA_URL = os.environ.get("LLAMA_URL", "http://127.0.0.1:8080/v1/chat/completions")


def send_json(obj, status: int = 200):
    data = json.dumps(obj, ensure_ascii=False).encode("utf-8")
    out = sys.stdout.buffer
    out.write(f"Status: {status} OK\r\n".encode())
    out.write(b"Content-Type: application/json; charset=utf-8\r\n")
    out.write(b"Content-Length: " + str(len(data)).encode() + b"\r\n\r\n")
    out.write(data)


def read_body() -> bytes:
    try:
        length = int(os.environ.get("CONTENT_LENGTH") or 0)
    except ValueError:
        length = 0
    if length <= 0:
        return b""
    return sys.stdin.buffer.read(length)


def main():
    if os.environ.get("REQUEST_METHOD", "GET") != "POST":
        send_json({"error": "use POST"}, 405)
        return

    try:
        payload = json.loads(read_body().decode("utf-8") or "{}")
    except Exception:
        payload = {}

    prompt = (payload.get("prompt") or "").strip()
    if not prompt:
        send_json({"error": "empty prompt"}, 400)
        return

    max_tokens = int(payload.get("max_tokens") or 512)

    req_body = json.dumps({
        "model": "local",
        "messages": [
            {"role": "system", "content": "You are a helpful assistant. Answer concisely."},
            {"role": "user", "content": prompt},
        ],
        "max_tokens": max_tokens,
        "temperature": 0.6,
        "stream": False,
    }).encode("utf-8")

    req = urllib.request.Request(
        LLAMA_URL, data=req_body, headers={"Content-Type": "application/json"}
    )

    try:
        with urllib.request.urlopen(req, timeout=900) as resp:
            data = resp.read()
        # 原样转发 llama-server 的 JSON
        out = sys.stdout.buffer
        out.write(b"Status: 200 OK\r\n")
        out.write(b"Content-Type: application/json; charset=utf-8\r\n")
        out.write(b"Content-Length: " + str(len(data)).encode() + b"\r\n\r\n")
        out.write(data)
    except urllib.error.HTTPError as e:
        send_json({"error": f"llama-server {e.code}", "detail": e.read().decode("utf-8", "ignore")}, 502)
    except Exception as e:
        send_json({"error": str(e)}, 502)


if __name__ == "__main__":
    main()
