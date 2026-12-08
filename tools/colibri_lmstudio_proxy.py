#!/usr/bin/env python3
"""LM Studio-compatible multi-model proxy for colibri.

The stock lm-chat APK only knows LM Studio: it calls `/api/v1/models`, reads
`loaded_instances`, and treats a non-LM-Studio server as loaded-on-demand. This
proxy makes the official APK work with colibri and lets it choose any model
found in `~/colibri-models`:

  * `GET  /api/v1/models`        lists every local model;
  * `POST /api/v1/models/load`   starts that model's `coli serve`;
  * `POST /api/v1/models/unload` stops the active model;
  * `/v1/*`, `/health`, `/experts`, `/profile`, `/power` are forwarded;
  * SSE is streamed unchanged;
  * `response_format` and token penalties rejected by qwen36 are dropped.

Only one colibri model runs at a time (colibri is one model per process), so
loading another model stops the previous one first.

Typical use:

    python3 tools/colibri_lmstudio_proxy.py \
        --coli /home/user/colibri/c/coli \
        --models-dir /home/user/colibri-models \
        --listen-host 0.0.0.0 --listen-port 8000 \
        --backend-host 127.0.0.1 --backend-port 8011

Then point the official APK at `http://LAN_IP:8000`.
"""

from __future__ import annotations

import argparse
import base64
import http.client
import http.server
import io
import json
import os
import queue
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import urllib.parse
import uuid
from dataclasses import dataclass


# --------------------------------------------------------------------------- #
# Model catalog and process manager
# --------------------------------------------------------------------------- #


@dataclass
class ModelEntry:
    key: str
    path: str
    display_name: str
    context: int
    gguf: bool = False
    actual_id: str | None = None
    vision: bool = False


def _model_has_vision(path: str, gguf: bool) -> bool:
    """True when the model directory links a multimodal projector.

    colibri reads the projector from `gguf.json` (`mmproj`) or from a
    `mmproj.gguf` file next to the container. The proxy checks the metadata
    so the model list can advertise vision before the engine is loaded.
    """
    model_dir = os.path.dirname(path) if gguf else path
    mmproj = os.path.join(model_dir, "mmproj.gguf")
    if os.path.isfile(mmproj):
        return True
    try:
        with open(os.path.join(model_dir, "gguf.json"), "r", encoding="utf-8") as handle:
            info = json.load(handle)
    except (OSError, ValueError):
        return False
    link = info.get("mmproj") if isinstance(info, dict) else None
    return bool(link) and os.path.isfile(str(link))


# Image attachments from the phone are often full-resolution photos. The
# vision tower is the slowest part on CPU, so shrink them before they reach
# colibri. 768 px keeps enough detail and cuts the prefill by an order of
# magnitude. Set COLIBRI_PROXY_IMAGE_MAX=0 to disable.
MAX_IMAGE_DIMENSION = int(os.environ.get("COLIBRI_PROXY_IMAGE_MAX", "512") or 0)
VISION_MAX_TOKENS = int(os.environ.get("COLIBRI_PROXY_VISION_MAX_TOKENS", "0") or 0)
THINKING_MODE = os.environ.get("COLIBRI_PROXY_THINKING", "auto").strip().lower()


def _shrink_images(payload: dict) -> None:
    """Resize data-URL images in an OpenAI chat payload in place."""
    if MAX_IMAGE_DIMENSION <= 0:
        return
    try:
        from PIL import Image
    except Exception:  # noqa: BLE001 - the proxy works without Pillow
        return
    messages = payload.get("messages")
    if not isinstance(messages, list):
        return
    has_image = False
    for message in messages:
        content = message.get("content") if isinstance(message, dict) else None
        if not isinstance(content, list):
            continue
        for part in content:
            if not isinstance(part, dict) or part.get("type") != "image_url":
                continue
            image = part.get("image_url")
            url = image.get("url") if isinstance(image, dict) else image
            if not isinstance(url, str) or not url.startswith("data:image/"):
                continue
            header, _, encoded = url.partition(",")
            if ";base64" not in header:
                continue
            try:
                raw = base64.b64decode(encoded)
                img = Image.open(io.BytesIO(raw))
                img.load()
                if max(img.size) > MAX_IMAGE_DIMENSION:
                    img.thumbnail(
                        (MAX_IMAGE_DIMENSION, MAX_IMAGE_DIMENSION),
                        Image.LANCZOS,
                    )
                if img.mode not in ("RGB", "L"):
                    img = img.convert("RGB")
                out = io.BytesIO()
                img.save(out, format="JPEG", quality=85, optimize=True)
                part["image_url"] = {
                    "url": "data:image/jpeg;base64,"
                    + base64.b64encode(out.getvalue()).decode("ascii")
                }
                has_image = True
            except Exception:  # noqa: BLE001 - keep the original image
                continue
    if has_image and VISION_MAX_TOKENS > 0:
        current = payload.get("max_tokens")
        if not isinstance(current, (int, float)) or current <= 0:
            payload["max_tokens"] = VISION_MAX_TOKENS
        elif current > VISION_MAX_TOKENS:
            payload["max_tokens"] = VISION_MAX_TOKENS


def _read_context(path: str, default: int) -> int:
    config = os.path.join(path, "config.json")
    if not os.path.isfile(config):
        return default
    try:
        with open(config, "r", encoding="utf-8") as handle:
            data = json.load(handle)
        candidates = [data]
        if isinstance(data.get("text_config"), dict):
            candidates.append(data["text_config"])
        for value in candidates:
            for key in (
                "max_position_embeddings",
                "max_sequence_length",
                "seq_length",
                "context_length",
                "n_ctx",
            ):
                number = value.get(key)
                if isinstance(number, int) and number > 0:
                    return number
    except Exception:  # noqa: BLE001 - a malformed config keeps the default
        pass
    return default


class ModelManager:
    def __init__(
        self,
        coli_bin: str,
        models_dir: str,
        backend_host: str,
        backend_port: int,
        context: int,
        log_path: str,
    ) -> None:
        self.coli_bin = coli_bin
        self.models_dir = os.path.expanduser(models_dir)
        self.backend_host = backend_host
        self.backend_port = backend_port
        self.context = context
        self.log_path = log_path
        self.lock = threading.RLock()
        self.models: list[ModelEntry] = []
        self.active_key: str | None = None
        self.active_context: int | None = None
        self.process: subprocess.Popen | None = None
        self.scan()

    # -------------------------------------------------------------- catalog

    def scan(self) -> None:
        found: list[tuple[str, bool]] = []
        if not os.path.isdir(self.models_dir):
            self.models = []
            return
        root_depth = self.models_dir.rstrip(os.sep).count(os.sep)
        for current, dirs, files in os.walk(self.models_dir):
            depth = current.rstrip(os.sep).count(os.sep) - root_depth
            if depth > 5:
                dirs[:] = []
                continue
            dirs[:] = [d for d in dirs if not d.startswith(".")]
            if "config.json" in files:
                found.append((current, False))
                dirs[:] = []
                continue
            # A lone GGUF file only works when colibri can also find the
            # tokenizer next to it. The `gguf/<model>/` download folders
            # usually contain just the weights; listing them would create
            # duplicate, non-runnable entries.
            has_tokenizer = os.path.isfile(
                os.path.join(current, "tokenizer.json")
            )
            for name in files:
                if name.lower().endswith(".gguf") and has_tokenizer:
                    found.append((os.path.join(current, name), True))

        # A rescan must not lose the id the engine actually serves under.
        # The panel refreshes /health and /v1/models regularly, and without
        # this map the next chat would send the directory name instead and
        # get a 404 model_not_found from the engine.
        previous_ids = {
            item.path: item.actual_id
            for item in self.models
            if item.actual_id
        }
        seen: set[str] = set()
        models: list[ModelEntry] = []
        for path, gguf in found:
            path = os.path.abspath(path)
            if path in seen:
                continue
            seen.add(path)
            name = os.path.basename(path)
            if gguf and name.lower().endswith(".gguf"):
                display = name[:-5]
            else:
                display = name
            key = display
            suffix = 2
            while any(item.key == key for item in models):
                key = f"{display} #{suffix}"
                suffix += 1
            context = _read_context(path, self.context) if not gguf else self.context
            models.append(
                ModelEntry(
                    key=key,
                    path=path,
                    display_name=display,
                    context=context,
                    gguf=gguf,
                    actual_id=previous_ids.get(path),
                    vision=_model_has_vision(path, gguf),
                )
            )
        models.sort(key=lambda item: item.display_name.lower())
        self.models = models

    def refresh(self) -> None:
        """Re-read the models directory.

        Installing, removing or moving a model on disk must become visible
        without restarting the proxy: a restart would kill a running answer
        and drop every resumable job.
        """
        with self.lock:
            self.scan()

    def find(self, value: str | None) -> ModelEntry | None:
        if not value:
            return None
        for model in self.models:
            if value in (
                model.key,
                model.display_name,
                model.path,
                model.actual_id,
            ):
                return model
        # The APK sometimes trims or lowercases the id.
        lowered = value.lower()
        for model in self.models:
            if lowered in (
                model.key.lower(),
                model.display_name.lower(),
                model.path.lower(),
                (model.actual_id or "").lower(),
            ):
                return model
        return None

    def active_model(self) -> ModelEntry | None:
        if not self.active_key:
            return None
        return self.find(self.active_key)

    # -------------------------------------------------------------- process

    def _http_json(self, path: str, timeout: float = 5.0) -> dict:
        conn = http.client.HTTPConnection(
            self.backend_host, self.backend_port, timeout=timeout
        )
        try:
            conn.request(
                "GET",
                path,
                headers={"Host": f"{self.backend_host}:{self.backend_port}"},
            )
            response = conn.getresponse()
            body = response.read()
            if response.status != 200:
                raise RuntimeError(
                    f"backend {path} returned {response.status}: "
                    f"{body.decode('utf-8', 'replace')[:300]}"
                )
            value = json.loads(body)
            if not isinstance(value, dict):
                raise RuntimeError(f"backend {path} did not return an object")
            return value
        finally:
            conn.close()

    def _log_tail(self, lines: int = 12) -> str:
        try:
            with open(self.log_path, "r", encoding="utf-8", errors="replace") as handle:
                return "".join(handle.readlines()[-lines:])
        except OSError:
            return ""

    def _wait_ready(self, timeout: float = 600.0) -> dict:
        deadline = time.time() + timeout
        while time.time() < deadline:
            if self.process is not None and self.process.poll() is not None:
                raise RuntimeError(
                    "coli serve завершился при запуске.\n" + self._log_tail()
                )
            try:
                models = self._http_json("/v1/models", timeout=3.0)
                data = models.get("data")
                if isinstance(data, list) and data:
                    return data[0]
            except Exception:  # noqa: BLE001 - the server is still loading
                pass
            time.sleep(1)
        raise TimeoutError(f"модель не загрузилась за {int(timeout)} с")

    def _stop_locked(self) -> None:
        process = self.process
        self.process = None
        self.active_key = None
        self.active_context = None
        if process is not None and process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    pass

    def stop(self) -> None:
        with self.lock:
            self._stop_locked()

    def _ensure_locked(
        self,
        value: str | None,
        context_override: int | None = None,
    ) -> ModelEntry:
        model = self.find(value)
        if model is None:
            raise ValueError(f"модель не найдена: {value!r}")
        if (
            self.active_key == model.key
            and self.process is not None
            and self.process.poll() is None
        ):
            if not model.actual_id:
                # A rescan may have replaced the entry while the engine kept
                # running; ask the engine for the id it really serves.
                try:
                    data = self._http_json("/v1/models", timeout=3.0).get("data")
                    if isinstance(data, list) and data:
                        model.actual_id = str(data[0].get("id") or model.key)
                except Exception:  # noqa: BLE001 - keep the key as a fallback
                    pass
            return model

        # The model's config usually contains the architectural maximum
        # (often 262144 or more); starting there can waste a lot of RAM.
        # Use the requested context, otherwise the configured default,
        # capped by the model's maximum.
        target_context = context_override or self.context
        if model.context:
            target_context = min(target_context, model.context)
        if target_context <= 0:
            target_context = self.context

        self._stop_locked()
        os.makedirs(os.path.dirname(self.log_path), exist_ok=True)
        log = open(self.log_path, "ab", buffering=0)
        cmd = [
            self.coli_bin,
            "serve",
            "--model",
            model.path,
            "--host",
            self.backend_host,
            "--port",
            str(self.backend_port),
            "--ctx",
            str(target_context),
        ]
        if THINKING_MODE == "on":
            cmd.append("--think")
        elif THINKING_MODE == "off":
            cmd.append("--no-think")
        self.process = subprocess.Popen(
            cmd,
            stdout=log,
            stderr=log,
            start_new_session=(os.name != "nt"),
            close_fds=True,
        )
        log.close()
        self.active_key = model.key
        self.active_context = target_context
        try:
            info = self._wait_ready()
        except Exception:
            self._stop_locked()
            raise
        actual = str(info.get("id") or model.key)
        model.actual_id = actual
        context = info.get("context_length") or info.get("max_model_len")
        if isinstance(context, int) and context > 0:
            model.context = context
            self.active_context = context
        return model

    def ensure(
        self,
        value: str | None,
        context_override: int | None = None,
    ) -> ModelEntry:
        with self.lock:
            return self._ensure_locked(value, context_override)

    def recover(self) -> ModelEntry | None:
        """Restart the active model after the backend returned 503 or died.

        Called only from a failing request, never from a timer.
        """
        with self.lock:
            key = self.active_key
            if key is None:
                return None
            self._stop_locked()
            return self._ensure_locked(key)


# --------------------------------------------------------------------------- #
# Resumable chat jobs
# --------------------------------------------------------------------------- #

CHAT_JOB_TTL = 3600
MAX_CHAT_JOBS = 8
MAX_CHAT_EVENTS = 20000
MAX_CHAT_JOB_BYTES = 64 * 1024 * 1024
CHAT_TIMEOUT = 600


class ChatJob:
    """A chat completion that keeps running after the client disconnects."""

    def __init__(
        self,
        job_id: str,
        payload: dict[str, object],
        manager: "ModelManager",
    ) -> None:
        self.id = job_id
        self.payload = payload
        self.manager = manager
        self.payload_size = len(
            json.dumps(payload, ensure_ascii=False).encode("utf-8")
        )
        self.events: list[dict[str, object]] = []
        self.done = False
        self.error: str | None = None
        self.cancelled = False
        self.created = time.time()
        self.finished: float | None = None
        self.usage: dict[str, object] | None = None
        self.cond = threading.Condition()
        self.conn: http.client.HTTPConnection | None = None

    def add(self, content: str, reasoning: str) -> None:
        if not content and not reasoning:
            return
        with self.cond:
            if self.done or self.cancelled:
                return
            if len(self.events) >= MAX_CHAT_EVENTS:
                self.done = True
                self.error = (
                    f"ответ превысил лимит событий ({MAX_CHAT_EVENTS}); "
                    "сократите ответ"
                )
                self.finished = time.time()
                self.cond.notify_all()
                return
            self.events.append(
                {
                    "seq": len(self.events) + 1,
                    "content": content,
                    "reasoning": reasoning,
                }
            )
            self.cond.notify_all()

    def finish(self, error: str | None = None) -> None:
        with self.cond:
            self.done = True
            self.error = error
            self.finished = time.time()
            self.cond.notify_all()

    def wait_for(self, since: int, seconds: float) -> None:
        deadline = time.time() + max(0.0, seconds)
        with self.cond:
            while len(self.events) <= since and not self.done and not self.cancelled:
                remaining = deadline - time.time()
                if remaining <= 0:
                    break
                self.cond.wait(timeout=min(remaining, 5.0))


_chat_jobs: dict[str, ChatJob] = {}
_chat_jobs_lock = threading.Lock()


def _cleanup_chat_jobs() -> None:
    now = time.time()
    with _chat_jobs_lock:
        for job_id, job in list(_chat_jobs.items()):
            if job.finished is not None and now - job.finished > CHAT_JOB_TTL:
                _chat_jobs.pop(job_id, None)
        if len(_chat_jobs) < MAX_CHAT_JOBS:
            return
        finished = sorted(
            (job for job in _chat_jobs.values() if job.done),
            key=lambda job: job.finished or 0,
        )
        while len(_chat_jobs) >= MAX_CHAT_JOBS and finished:
            job = finished.pop(0)
            _chat_jobs.pop(job.id, None)


def _chat_job(job_id: str) -> ChatJob | None:
    with _chat_jobs_lock:
        return _chat_jobs.get(job_id)


def _valid_job_id(value: str) -> bool:
    return 1 <= len(value) <= 64 and all(
        char.isalnum() or char in "-_" for char in value
    )


def _cancel_chat_job(job: ChatJob) -> None:
    with job.cond:
        job.cancelled = True
        job.cond.notify_all()
    conn = job.conn
    if conn is not None and conn.sock is not None:
        try:
            conn.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass


def _run_chat_job(job: ChatJob) -> None:
    manager = job.manager
    conn: http.client.HTTPConnection | None = None
    try:
        name = job.payload.get("model")
        model = manager.find(str(name)) if name else None
        if model is None and manager.active_key:
            model = manager.find(manager.active_key)
        if model is None:
            raise RuntimeError(f"model not found: {name!r}")
        model = manager.ensure(model.key)
        payload = dict(job.payload)
        payload["model"] = model.actual_id or model.key
        for key in (
            "job",
            "response_format",
            "frequency_penalty",
            "presence_penalty",
        ):
            payload.pop(key, None)
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")

        response: http.client.HTTPResponse | None = None
        for attempt in range(2):
            conn = http.client.HTTPConnection(
                manager.backend_host,
                manager.backend_port,
                timeout=CHAT_TIMEOUT,
            )
            try:
                conn.request(
                    "POST",
                    "/v1/chat/completions",
                    body=body,
                    headers={
                        "Content-Type": "application/json",
                        "Accept": "text/event-stream",
                    },
                )
                response = conn.getresponse()
                if response.status == 503 and attempt == 0:
                    response.read()
                    conn.close()
                    manager.recover()
                    continue
                break
            except Exception:
                conn.close()
                if attempt == 0:
                    manager.recover()
                    continue
                raise
        if response is None:
            raise RuntimeError("backend did not return a response")
        job.conn = conn
        if response.status != 200:
            text = response.read().decode("utf-8", "replace")
            raise RuntimeError(f"backend {response.status}: {text[:300]}")

        while not job.cancelled and not job.done:
            raw = response.readline()
            if not raw:
                break
            line = raw.decode("utf-8", "replace").strip()
            if not line.startswith("data:"):
                continue
            data = line[5:].strip()
            if not data:
                continue
            if data == "[DONE]":
                break
            try:
                parsed = json.loads(data)
            except ValueError:
                continue
            if not isinstance(parsed, dict):
                continue
            error = parsed.get("error")
            if error:
                if isinstance(error, dict):
                    message = str(
                        error.get("message") or error.get("code") or "ошибка"
                    )
                else:
                    message = str(error)
                raise RuntimeError(message)
            usage = parsed.get("usage")
            if isinstance(usage, dict):
                with job.cond:
                    job.usage = usage
                    job.cond.notify_all()
            choices = parsed.get("choices")
            if not isinstance(choices, list) or not choices:
                continue
            first = choices[0]
            if not isinstance(first, dict):
                continue
            delta = first.get("delta")
            if not isinstance(delta, dict):
                continue
            job.add(
                str(delta.get("content") or ""),
                str(
                    delta.get("reasoning_content")
                    or delta.get("reasoning")
                    or ""
                ),
            )
        job.finish(job.error)
    except Exception as exc:  # noqa: BLE001 - reported to the client as text
        if job.cancelled:
            job.finish()
        else:
            job.finish(str(exc) or exc.__class__.__name__)
    finally:
        job.conn = None
        if conn is not None:
            try:
                conn.close()
            except Exception:  # noqa: BLE001
                pass


# --------------------------------------------------------------------------- #
# HTTP proxy
# --------------------------------------------------------------------------- #


class ProxyHandler(http.server.BaseHTTPRequestHandler):
    # HTTP/1.1 lets SSE use chunked transfer, so clients render tokens as they
    # arrive instead of waiting for the proxy to close the connection.
    protocol_version = "HTTP/1.1"
    server_version = "colibri-lmstudio-proxy/2.1"

    def log_message(self, fmt: str, *args: object) -> None:
        sys.stderr.write("%s - %s\n" % (self.address_string(), fmt % args))

    # ---------------------------------------------------------------- helpers

    def _send_json(self, status: int, value: object) -> None:
        # Keep the JSON body pure ASCII. Clients that rebuild an HTTP response
        # from a relay/E2E frame can lose the Content-Type charset and decode
        # the body as Latin-1; \uXXXX escapes still arrive as correct text
        # after jsonDecode, while raw UTF-8 would turn into mojibake.
        data = json.dumps(value, ensure_ascii=True).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        self.end_headers()
        try:
            self.wfile.write(data)
        except BrokenPipeError:
            pass

    def _read_body(self) -> bytes:
        transfer = self.headers.get("Transfer-Encoding", "").lower()
        if "chunked" in transfer:
            chunks: list[bytes] = []
            while True:
                line = self.rfile.readline()
                if not line:
                    break
                size_text = line.split(b";", 1)[0].strip()
                try:
                    size = int(size_text, 16)
                except ValueError:
                    break
                if size == 0:
                    # Consume optional trailers up to the blank line.
                    while True:
                        trailer = self.rfile.readline()
                        if trailer in (b"", b"\r\n", b"\n"):
                            break
                    break
                chunks.append(self.rfile.read(size))
                self.rfile.read(2)  # trailing CRLF
            return b"".join(chunks)
        length = self.headers.get("Content-Length")
        if length is None:
            return b""
        try:
            size = int(length)
        except ValueError:
            return b""
        return self.rfile.read(size) if size > 0 else b""

    def _authorized(self) -> bool:
        token = self.server.client_token
        if not token:
            return True
        return (
            self.headers.get("Authorization", "") == f"Bearer {token}"
            or self.headers.get("x-api-key", "") == token
        )

    def _backend_headers(self, content_type: str | None) -> dict[str, str]:
        headers = {
            "Host": f"{self.server.manager.backend_host}:"
            f"{self.server.manager.backend_port}",
            "Accept": self.headers.get("Accept", "*/*"),
        }
        if content_type:
            headers["Content-Type"] = content_type
        return headers

    def _backend_json(self, path: str) -> dict:
        manager = self.server.manager
        conn = http.client.HTTPConnection(
            manager.backend_host, manager.backend_port, timeout=5
        )
        try:
            conn.request(
                "GET",
                path,
                headers={
                    "Host": f"{manager.backend_host}:{manager.backend_port}"
                },
            )
            response = conn.getresponse()
            body = response.read()
            if response.status != 200:
                raise RuntimeError(
                    f"backend {path} returned {response.status}: "
                    f"{body.decode('utf-8', 'replace')[:300]}"
                )
            value = json.loads(body)
            if not isinstance(value, dict):
                raise RuntimeError(f"backend {path} did not return an object")
            return value
        finally:
            conn.close()

    def _lmstudio_models(self) -> dict:
        manager = self.server.manager
        manager.refresh()
        models = []
        for model in manager.models:
            loaded = (
                manager.active_key == model.key
                and manager.process is not None
                and manager.process.poll() is None
            )
            config = {"context_length": model.context} if model.context else {}
            models.append(
                {
                    "key": model.key,
                    "display_name": model.display_name,
                    "type": "llm",
                    "max_context_length": model.context,
                    "capabilities": {"vision": model.vision},
                    "loaded_instances": (
                        [{"id": f"{model.key}@colibri", "config": config}]
                        if loaded
                        else []
                    ),
                    "state": "loaded" if loaded else "not-loaded",
                }
            )
        return {"models": models}

    def _openai_models(self) -> dict:
        manager = self.server.manager
        manager.refresh()
        data = []
        for model in manager.models:
            loaded = (
                manager.active_key == model.key
                and manager.process is not None
                and manager.process.poll() is None
            )
            entry = {
                "id": model.key,
                "object": "model",
                "owned_by": "colibri",
                "context_length": model.context,
                "max_context_length": model.context,
                "capabilities": ["chat"] + (["vision"] if model.vision else []),
                "input_modalities": ["text"] + (["image"] if model.vision else []),
                "loaded_instances": (
                    [
                        {
                            "id": f"{model.key}@colibri",
                            "config": {"context_length": model.context},
                        }
                    ]
                    if loaded
                    else []
                ),
            }
            data.append(entry)
        return {"object": "list", "data": data}

    # ---------------------------------------------------------------- routes

    def do_OPTIONS(self) -> None:
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self) -> None:
        self._handle("GET")

    def do_POST(self) -> None:
        self._handle("POST")

    def _handle(self, method: str) -> None:
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path

        if not self._authorized():
            self._send_json(
                401,
                {
                    "error": {
                        "message": "Invalid or missing API key.",
                        "type": "authentication_error",
                        "code": "invalid_api_key",
                    }
                },
            )
            return

        if method == "GET" and path in ("/api/v1/models", "/api/v0/models"):
            self._send_json(200, self._lmstudio_models())
            return

        if method == "GET" and path == "/v1/models":
            self._send_json(200, self._openai_models())
            return

        if method == "POST" and path in (
            "/api/v1/models/load",
            "/api/v0/models/load",
        ):
            self._load_model()
            return

        if method == "POST" and path in (
            "/api/v1/models/unload",
            "/api/v0/models/unload",
        ):
            self._read_body()
            self.server.manager.stop()
            self._send_json(200, {"status": "unloaded"})
            return

        if method == "GET" and path == "/health":
            manager = self.server.manager
            manager.refresh()
            payload: dict = {
                "status": "ok",
                "ok": True,
                "lms": "colibri-proxy",
                "api": 2,
                # The fork probes this and uses resumable /chat jobs when
                # "chat" is present. The official APK keeps using
                # /v1/chat/completions.
                "features": ["chat"],
                # Lets the local control panel know the model catalog can be
                # rescanned without restarting the proxy.
                "control": 2,
                "models": len(manager.models),
            }
            if manager.active_key and manager.process is not None:
                try:
                    payload.update(self._backend_json("/health"))
                except Exception:  # noqa: BLE001 - keep the synthetic health
                    pass
            payload["ok"] = True
            payload["lms"] = "colibri-proxy"
            payload["api"] = 2
            # The fork uses the bridge chat job API, so `/chat` is available.
            payload["features"] = ["chat"]
            payload["control"] = 2
            self._send_json(200, payload)
            return

        if method == "POST" and path == "/chat":
            self._start_chat_job()
            return
        if method == "POST" and path.startswith("/chat/") and path.endswith(
            "/cancel"
        ):
            job_id = path[len("/chat/"):-len("/cancel")].strip("/")
            self._cancel_chat_job_request(job_id)
            return
        if method == "GET" and path.startswith("/chat/"):
            job_id = path[len("/chat/"):].strip("/")
            self._poll_chat_job(job_id, parsed)
            return

        if path in ("/api/v1/chat",):
            self._send_json(
                404,
                {
                    "error": {
                        "message": "the LM Studio native chat endpoint is not "
                        "supported by this proxy",
                        "type": "not_found",
                    }
                },
            )
            return

        # The app probes the optional lms_gpu_bridge. colibri has no bridge,
        # but /load and /unload are easy to map onto the model manager; /chat
        # stays 404 so the app falls back to /v1/chat/completions.
        if method == "POST" and path == "/load":
            self._bridge_load()
            return
        if method == "POST" and path == "/unload":
            self._bridge_unload()
            return
        if method == "POST" and path == "/estimate":
            self._send_json(
                200,
                {
                    "ok": True,
                    "output": "colibri manages memory on the server; "
                    "no GPU estimate is available.",
                },
            )
            return
        if method == "GET" and path == "/ps":
            manager = self.server.manager
            self._send_json(
                200,
                {
                    "ok": True,
                    "models": [
                        {
                            "model": item.key,
                            "loaded": manager.active_key == item.key,
                        }
                        for item in manager.models
                    ],
                },
            )
            return
        if method == "POST" and path in (
            "/v1/chat/completions",
            "/v1/completions",
            "/v1/messages",
        ):
            self._chat(method, parsed)
            return

        # Telemetry without a model is empty, not an error. Everything else
        # unknown is a 404: never a 503, so the app falls back cleanly.
        manager = self.server.manager
        if manager.active_key is None:
            if path in ("/experts", "/profile", "/power", "/metrics"):
                self._send_json(200, {})
            else:
                self._send_json(
                    404,
                    {
                        "error": {
                            "message": "not found",
                            "type": "not_found",
                        }
                    },
                )
            return
        self._proxy(method, parsed)

    def _bridge_load(self) -> None:
        body = self._read_body()
        try:
            requested = json.loads(body or b"{}")
        except ValueError:
            requested = {}
        if not isinstance(requested, dict):
            requested = {}
        name = requested.get("model") or requested.get("key")
        if not name:
            self._send_json(
                400, {"ok": False, "error": "`model` is required"}
            )
            return
        context = requested.get("context_length")
        try:
            context_override = (
                int(context)
                if isinstance(context, (int, float)) and context > 0
                else None
            )
        except (TypeError, ValueError):
            context_override = None
        try:
            model = self.server.manager.ensure(
                str(name), context_override=context_override
            )
        except Exception as error:  # noqa: BLE001 - bridge reports the reason
            self._send_json(500, {"ok": False, "error": str(error)})
            return
        self._send_json(
            200, {"ok": True, "output": f"Model loaded: {model.key}"}
        )

    def _bridge_unload(self) -> None:
        body = self._read_body()
        try:
            requested = json.loads(body or b"{}")
        except ValueError:
            requested = {}
        if not isinstance(requested, dict):
            requested = {}
        name = requested.get("model")
        if requested.get("all") or not name:
            self.server.manager.stop()
        else:
            model = self.server.manager.find(str(name))
            if model is not None and self.server.manager.active_key == model.key:
                self.server.manager.stop()
        self._send_json(200, {"ok": True, "output": "Unloaded"})

    def _load_model(self) -> None:
        body = self._read_body()
        try:
            requested = json.loads(body or b"{}")
        except ValueError:
            requested = {}
        if not isinstance(requested, dict):
            requested = {}
        name = requested.get("model") or requested.get("key")
        if not name:
            self._send_json(
                400,
                {
                    "error": {
                        "message": "`model` is required",
                        "type": "invalid_request_error",
                    }
                },
            )
            return
        requested_context = requested.get("context_length")
        try:
            context_override = (
                int(requested_context)
                if isinstance(requested_context, (int, float))
                and requested_context > 0
                else None
            )
        except (TypeError, ValueError):
            context_override = None
        try:
            model = self.server.manager.ensure(
                str(name), context_override=context_override
            )
        except Exception as error:  # noqa: BLE001 - report load failure
            self._send_json(
                500,
                {
                    "error": {
                        "message": str(error),
                        "type": "model_load_error",
                    }
                },
            )
            return
        config = dict(requested)
        config.setdefault("gpu", {"ratio": 1.0})
        self._send_json(
            200,
            {
                "status": "loaded",
                "load_config": config,
                "instance_id": f"{model.key}@colibri",
            },
        )

    def _ensure_chat_model(self, manager: ModelManager, name: str | None) -> ModelEntry:
        model = manager.find(str(name)) if name else None
        if model is None and manager.active_key:
            model = manager.find(manager.active_key)
        if model is None:
            raise ValueError(f"model not found: {name!r}")
        return manager.ensure(model.key)

    def _chat(self, method: str, parsed: urllib.parse.SplitResult) -> None:
        manager = self.server.manager
        body = self._read_body()
        payload: dict = {}
        try:
            value = json.loads(body or b"{}")
            if isinstance(value, dict):
                payload = value
        except ValueError:
            payload = {}

        _shrink_images(payload)
        name = payload.get("model") or payload.get("key")
        try:
            model = self._ensure_chat_model(
                manager, str(name) if name else None
            )
        except ValueError as error:
            self._send_json(
                400,
                {
                    "error": {
                        "message": str(error),
                        "type": "invalid_request_error",
                    }
                },
            )
            return
        except Exception as error:  # noqa: BLE001 - report model switch
            self._send_json(
                500,
                {"error": {"message": str(error), "type": "model_load_error"}},
            )
            return
        payload["model"] = model.actual_id or model.key

        # qwen36 rejects these; the stock APK should still work.
        for key in ("response_format", "frequency_penalty", "presence_penalty"):
            payload.pop(key, None)
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self._proxy(method, parsed, body_override=body, recover_model=True)

    def _start_chat_job(self) -> None:
        body = self._read_body()
        try:
            payload = json.loads(body or b"{}")
        except ValueError:
            payload = {}
        if not isinstance(payload, dict):
            payload = {}
        model = str(payload.get("model") or "").strip()
        messages = payload.get("messages")
        if not model or not isinstance(messages, list) or not messages:
            self._send_json(
                400,
                {"ok": False, "error": "model и messages обязательны"},
            )
            return

        job_id = str(payload.get("job") or uuid.uuid4().hex).strip()
        if not _valid_job_id(job_id):
            self._send_json(
                400,
                {"ok": False, "error": "invalid job id"},
            )
            return
        existing = _chat_job(job_id)
        if existing is not None:
            self._send_json(
                200,
                {"ok": True, "job": job_id, "done": existing.done},
            )
            return

        _shrink_images(payload)
        payload_size = len(
            json.dumps(payload, ensure_ascii=False).encode("utf-8")
        )
        if payload_size > MAX_CHAT_JOB_BYTES:
            self._send_json(
                413,
                {"ok": False, "error": "request is too large for a job"},
            )
            return

        _cleanup_chat_jobs()
        with _chat_jobs_lock:
            if len(_chat_jobs) >= MAX_CHAT_JOBS:
                self._send_json(
                    429,
                    {"ok": False, "error": "too many jobs, try again later"},
                )
                return
            retained = sum(job.payload_size for job in _chat_jobs.values())
            if retained + payload_size > MAX_CHAT_JOB_BYTES:
                self._send_json(
                    429,
                    {"ok": False, "error": "jobs use too much memory"},
                )
                return
            job = ChatJob(job_id, payload, self.server.manager)
            _chat_jobs[job_id] = job

        threading.Thread(
            target=_run_chat_job, args=(job,), daemon=True
        ).start()
        self._send_json(200, {"ok": True, "job": job_id})

    def _poll_chat_job(self, job_id: str, parsed: urllib.parse.SplitResult) -> None:
        job = _chat_job(job_id)
        if job is None:
            self._send_json(
                404,
                {"ok": False, "error": "job not found"},
            )
            return
        query = urllib.parse.parse_qs(parsed.query)
        try:
            since = max(0, int(query.get("since", ["0"])[0] or 0))
            wait = max(0, min(30, int(query.get("wait", ["0"])[0] or 0)))
        except ValueError:
            self._send_json(
                400,
                {"ok": False, "error": "since/wait must be numbers"},
            )
            return
        job.wait_for(since, wait)
        with job.cond:
            total = len(job.events)
            since = min(since, total)
            events = list(job.events[since:])
            done = job.done or job.cancelled
            error = job.error
            usage = job.usage
            elapsed_ms = int(
                ((job.finished or time.time()) - job.created) * 1000
            )
        self._send_json(
            200,
            {
                "ok": True,
                "events": events,
                "next": total,
                "done": done,
                "error": error,
                "usage": usage,
                "elapsed_ms": elapsed_ms,
            },
        )

    def _cancel_chat_job_request(self, job_id: str) -> None:
        job = _chat_job(job_id)
        if job is None:
            self._send_json(
                404,
                {"ok": False, "error": "job not found"},
            )
            return
        _cancel_chat_job(job)
        self._send_json(200, {"ok": True})

    def _restart_backend(self, reason: str) -> None:
        sys.stderr.write(
            f"backend unavailable ({reason}); restarting the model and retrying\n"
        )
        sys.stderr.flush()
        try:
            self.server.manager.recover()
        except Exception as error:  # noqa: BLE001 - the retry may still work
            sys.stderr.write(f"model recovery failed: {error}\n")
            sys.stderr.flush()

    def _write_chunk(self, data: bytes) -> None:
        self.wfile.write(f"{len(data):X}\r\n".encode("ascii"))
        self.wfile.write(data)
        self.wfile.write(b"\r\n")
        self.wfile.flush()

    def _copy_stream(
        self,
        response: http.client.HTTPResponse,
        *,
        chunked: bool,
        heartbeat: bool,
    ) -> None:
        """Forward a response as soon as the backend flushes it.

        `read1` returns only the bytes that are already available; `read(n)`
        can wait for a full 8 KiB block and makes SSE answers arrive in
        chunks. For event streams a reader thread also lets us send
        `: keep-alive` comments during long tool calls so nginx, the relay
        and mobile NATs do not close an idle connection.
        """
        def write(data: bytes) -> None:
            if chunked:
                self._write_chunk(data)
            else:
                self.wfile.write(data)
                self.wfile.flush()

        read = getattr(response, "read1", response.read)
        if not heartbeat:
            while True:
                data = read(8192)
                if not data:
                    break
                write(data)
            if chunked:
                self.wfile.write(b"0\r\n\r\n")
                self.wfile.flush()
            return

        chunks: queue.Queue[bytes | None] = queue.Queue()
        stopped = threading.Event()

        def reader() -> None:
            try:
                while not stopped.is_set():
                    data = read(8192)
                    if not data:
                        break
                    chunks.put(data)
            except Exception:  # noqa: BLE001 - the client is gone
                pass
            finally:
                chunks.put(None)

        threading.Thread(target=reader, daemon=True).start()
        try:
            while True:
                try:
                    data = chunks.get(timeout=15)
                except queue.Empty:
                    write(b": keep-alive\n\n")
                    continue
                if data is None:
                    break
                write(data)
            if chunked:
                self.wfile.write(b"0\r\n\r\n")
                self.wfile.flush()
        finally:
            stopped.set()

    def _proxy(
        self,
        method: str,
        parsed: urllib.parse.SplitResult,
        *,
        body_override: bytes | None = None,
        recover_model: bool = False,
    ) -> None:
        manager = self.server.manager
        body = body_override
        if body is None and method in ("POST", "PUT", "PATCH"):
            body = self._read_body()
        content_type = self.headers.get("Content-Type")
        path = parsed.path
        if parsed.query:
            path += "?" + parsed.query

        attempts = 2 if recover_model else 1
        for attempt in range(attempts):
            last = attempt + 1 >= attempts
            conn = http.client.HTTPConnection(
                manager.backend_host, manager.backend_port, timeout=600
            )
            started = False
            try:
                conn.request(
                    method,
                    path,
                    body=body,
                    headers=self._backend_headers(content_type),
                )
                response = conn.getresponse()
                # colibri answers 503 while its engine is shutting down after
                # an unload or a crash. Restart it and retry once instead of
                # showing 503 in the app.
                if not last and response.status == 503:
                    response.read()
                    conn.close()
                    self._restart_backend(f"HTTP {response.status}")
                    continue
                started = True
                self.send_response(response.status)
                content_type = (response.getheader("Content-Type") or "").lower()
                is_sse = content_type.startswith("text/event-stream")
                length = response.getheader("Content-Length")
                chunked = length is None
                for key, value in response.getheaders():
                    lower = key.lower()
                    if lower in (
                        "connection",
                        "transfer-encoding",
                        "content-length",
                        "server",
                        "date",
                    ):
                        continue
                    if lower in ("cache-control", "x-accel-buffering") and is_sse:
                        continue
                    self.send_header(key, value)
                if is_sse:
                    self.send_header("Cache-Control", "no-cache")
                    self.send_header("X-Accel-Buffering", "no")
                if chunked:
                    self.send_header("Transfer-Encoding", "chunked")
                else:
                    self.send_header("Content-Length", length)
                self.send_header("Connection", "close")
                self.end_headers()
                self._copy_stream(
                    response,
                    chunked=chunked,
                    heartbeat=is_sse and chunked,
                )
                return
            except (BrokenPipeError, ConnectionResetError):
                return
            except Exception as error:  # noqa: BLE001 - client gets a readable 502
                if not started and not last:
                    conn.close()
                    self._restart_backend(str(error))
                    continue
                try:
                    self._send_json(
                        502,
                        {"error": {"message": str(error), "type": "proxy_error"}},
                    )
                except Exception:  # noqa: BLE001 - headers may already be sent
                    pass
                return
            finally:
                conn.close()


class ProxyServer(http.server.ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True

    def __init__(
        self,
        address: tuple[str, int],
        handler: type[ProxyHandler],
        *,
        manager: ModelManager,
        client_token: str,
    ) -> None:
        super().__init__(address, handler)
        self.manager = manager
        self.client_token = client_token


# --------------------------------------------------------------------------- #
# Main
# --------------------------------------------------------------------------- #


def _find_coli(value: str | None) -> str | None:
    if value:
        return value if os.access(value, os.X_OK) else None
    found = shutil.which("coli")
    if found:
        return found
    home = os.path.expanduser("~")
    candidates = [
        os.path.join(home, "colibri", "c", "coli"),
        os.path.join(home, "colibri", "coli"),
        "/opt/colibri/c/coli",
        "/usr/local/bin/coli",
        "/usr/bin/coli",
    ]
    for candidate in candidates:
        if os.access(candidate, os.X_OK):
            return candidate
    return None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--listen-host", default="0.0.0.0")
    parser.add_argument("--listen-port", type=int, default=8000)
    parser.add_argument("--backend-host", default="127.0.0.1")
    parser.add_argument("--backend-port", type=int, default=8011)
    parser.add_argument(
        "--coli",
        default=os.environ.get("COLI_BIN"),
        help="path to the coli executable",
    )
    parser.add_argument(
        "--models-dir",
        default=os.environ.get("COLIBRI_MODELS_DIR", "~/colibri-models"),
    )
    parser.add_argument(
        "--ctx",
        type=int,
        default=int(os.environ.get("COLI_CTX", "65536")),
        help="default context for models without config.json",
    )
    parser.add_argument(
        "--default-model",
        default=os.environ.get("COLI_MODEL"),
        help="optional model to load before accepting requests",
    )
    parser.add_argument(
        "--token",
        default=os.environ.get("COLI_PROXY_TOKEN", ""),
        help="require this bearer token from clients (empty: no client auth)",
    )
    parser.add_argument(
        "--log",
        default=os.path.expanduser(
            "~/.local/state/lm-chat/official-colibri.log"
        ),
    )
    args = parser.parse_args()

    coli = _find_coli(args.coli)
    if not coli:
        parser.error(
            "coli not found; pass --coli /path/to/coli or install colibri"
        )

    manager = ModelManager(
        coli_bin=coli,
        models_dir=args.models_dir,
        backend_host=args.backend_host,
        backend_port=args.backend_port,
        context=args.ctx,
        log_path=args.log,
    )
    if not manager.models:
        print(
            f"warning: no models found in {os.path.expanduser(args.models_dir)}",
            file=sys.stderr,
            flush=True,
        )

    if args.default_model:
        try:
            loaded = manager.ensure(args.default_model)
            print(
                f"loaded default model: {loaded.key} "
                f"(context {loaded.context})",
                file=sys.stderr,
                flush=True,
            )
        except Exception as error:  # noqa: BLE001 - keep serving the catalog
            print(
                f"warning: default model did not load: {error}",
                file=sys.stderr,
                flush=True,
            )

    server = ProxyServer(
        (args.listen_host, args.listen_port),
        ProxyHandler,
        manager=manager,
        client_token=args.token,
    )

    def stop(*_args: object) -> None:
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    print(
        f"colibri LM Studio proxy: http://{args.listen_host}:{args.listen_port} "
        f"({len(manager.models)} models, backend "
        f"{args.backend_host}:{args.backend_port})",
        file=sys.stderr,
        flush=True,
    )
    if args.token:
        print("client token is required", file=sys.stderr, flush=True)
    else:
        print(
            "WARNING: no client token; anyone on the network can use the proxy",
            file=sys.stderr,
            flush=True,
        )
    try:
        server.serve_forever()
    finally:
        manager.stop()
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
