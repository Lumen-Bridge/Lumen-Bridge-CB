#!/usr/bin/env python3
"""Colibri Control — a small local panel for models, colibri and the relay.

The panel is deliberately dependency-free: Python's standard library and a
single HTML page. It listens on 127.0.0.1 only and never leaves the machine.
"""

from __future__ import annotations

import base64
import html
import json
import mimetypes
import os
import re
import secrets
import shutil
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from http.cookiejar import CookieJar
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

APP_DIR = Path(__file__).resolve().parent
STATIC_DIR = APP_DIR / "static"
STATE_DIR = Path(
    os.environ.get("COLIBRI_CONTROL_STATE", "~/.local/state/colibri-control")
).expanduser()
CONFIG_PATH = Path(
    os.environ.get(
        "COLIBRI_CONTROL_CONFIG", "~/.config/colibri-control/config.json"
    )
).expanduser()
LOG_DIR = STATE_DIR / "jobs"
TRASH_DIR = STATE_DIR / "trash"

CONTROL_BUILD = "2026-12-11-1"

DEFAULT_CONFIG = {
    "host": "127.0.0.1",
    "port": 8799,
    # Max image side the proxy sends to colibri (0 = keep the original) and
    # an optional cap for answers to image questions (0 = no cap).
    "image_max_dimension": 512,
    "vision_max_tokens": 0,
    "thinking": "auto",
    # Optional HTTP Basic auth. When both fields are set, every request needs
    # the credentials; this makes LAN access practical without exposing the
    # panel to the whole network unauthenticated.
    "auth": {"username": "", "password": ""},
    "models_dir": "~/colibri-models",
    "coli_bin": "~/colibri/c/coli",
    "proxy_url": "http://127.0.0.1:8000",
    "proxy_service": "lm-colibri-proxy.service",
    "control_service": "colibri-control.service",
    "relay_agent_service": "lm-relay-agent.service",
    "speed_interval_seconds": 30,
    "speed_min_tok_s": 0.3,
    "relay": {
        "panel_url": "",
        "username": "admin",
        "password": "",
        "device_id": "",
        "agent_config": "~/.config/lm-computer/relay-agent.json",
        "sharing_file": "~/.config/lm-computer/config.json",
    },
}


# --------------------------------------------------------------------------- #
# configuration
# --------------------------------------------------------------------------- #


def deep_merge(base: dict, extra: dict) -> dict:
    out = dict(base)
    for key, value in (extra or {}).items():
        if isinstance(value, dict) and isinstance(out.get(key), dict):
            out[key] = deep_merge(out[key], value)
        else:
            out[key] = value
    return out


def load_config() -> dict:
    config = json.loads(json.dumps(DEFAULT_CONFIG))
    if CONFIG_PATH.is_file():
        try:
            config = deep_merge(config, json.loads(CONFIG_PATH.read_text()))
        except (OSError, ValueError):
            pass
    config["models_dir"] = str(Path(config["models_dir"]).expanduser())
    config["coli_bin"] = str(Path(config["coli_bin"]).expanduser())
    relay = config.setdefault("relay", {})
    for key in ("agent_config", "sharing_file"):
        relay[key] = str(Path(relay.get(key, "")).expanduser())
    return config


CONFIG = load_config()
SPEED_WINDOW = 100


def _speed_interval() -> int:
    try:
        return max(30, int(CONFIG.get("speed_interval_seconds") or 30))
    except (TypeError, ValueError):
        return 30


SPEED_INTERVAL = _speed_interval()


def _speed_min() -> float:
    try:
        return max(0.0, float(CONFIG.get("speed_min_tok_s") or 0.3))
    except (TypeError, ValueError):
        return 0.3


SPEED_MIN = _speed_min()


def save_config(config: dict) -> None:
    CONFIG_PATH.parent.mkdir(parents=True, exist_ok=True)
    data = json.dumps(config, ensure_ascii=False, indent=2) + "\n"
    tmp = CONFIG_PATH.with_suffix(".tmp")
    tmp.write_text(data)
    os.chmod(tmp, 0o600)
    tmp.replace(CONFIG_PATH)


def ensure_layout() -> None:
    for path in (STATE_DIR, LOG_DIR, TRASH_DIR):
        path.mkdir(parents=True, exist_ok=True)


# --------------------------------------------------------------------------- #
# tiny helpers
# --------------------------------------------------------------------------- #


def now() -> float:
    return time.time()


def human_size(value: int | float | None) -> str:
    if not value:
        return "0 Б"
    size = float(value)
    for unit in ("Б", "КБ", "МБ", "ГБ", "ТБ"):
        if size < 1024 or unit == "ТБ":
            return f"{size:.1f} {unit}" if unit != "Б" else f"{int(size)} Б"
        size /= 1024
    return f"{size:.1f} ТБ"


def read_json(path: Path, default=None):
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return default


def write_json(path: Path, value, mode: int = 0o600) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")
    os.chmod(tmp, mode)
    tmp.replace(path)


def http_json(url: str, payload=None, headers=None, timeout: float = 15.0):
    data = None
    request_headers = {"Accept": "application/json"}
    if payload is not None:
        data = json.dumps(payload).encode("utf-8")
        request_headers["Content-Type"] = "application/json"
    request_headers.update(headers or {})
    request = urllib.request.Request(
        url, data=data, headers=request_headers, method="POST" if data else "GET"
    )
    with urllib.request.urlopen(request, timeout=timeout) as response:
        body = response.read()
    return json.loads(body or b"{}")


def proxy_json(path: str, payload=None, timeout: float = 15.0):
    return http_json(
        CONFIG["proxy_url"].rstrip("/") + path,
        payload,
        timeout=timeout,
    )


def loaded_models() -> list[str]:
    """Names of the models the proxy currently serves."""
    try:
        value = proxy_json("/ps", timeout=5)
    except Exception:
        return []
    models = value.get("models") if isinstance(value, dict) else None
    if not isinstance(models, list):
        return []
    return [
        str(item.get("model"))
        for item in models
        if isinstance(item, dict) and item.get("loaded")
    ]


def run(cmd: list[str], timeout: float = 30.0) -> subprocess.CompletedProcess:
    return subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        timeout=timeout,
        stdin=subprocess.DEVNULL,
    )


def systemctl(*args: str) -> subprocess.CompletedProcess:
    return run(["systemctl", "--user", *args], timeout=60)


# --------------------------------------------------------------------------- #
# jobs
# --------------------------------------------------------------------------- #


class Job:
    def __init__(self, kind: str, title: str):
        self.id = f"{int(now())}-{secrets.token_hex(3)}"
        self.kind = kind
        self.title = title
        self.status = "running"
        self.created = now()
        self.finished: float | None = None
        self.returncode: int | None = None
        self.error: str | None = None
        self.log_path = LOG_DIR / f"{self.id}.log"
        self.offset = 0
        self.process: subprocess.Popen | None = None

    def as_dict(self, with_log: bool = False) -> dict:
        value = {
            "id": self.id,
            "kind": self.kind,
            "title": self.title,
            "status": self.status,
            "created": self.created,
            "finished": self.finished,
            "returncode": self.returncode,
            "error": self.error,
        }
        if with_log:
            value["log"], value["offset"] = self.read_log(self.offset)
        return value

    def read_log(self, offset: int = 0) -> tuple[str, int]:
        try:
            with self.log_path.open("rb") as handle:
                handle.seek(max(0, offset))
                data = handle.read(256 * 1024)
                end = handle.tell()
            return data.decode("utf-8", "replace"), end
        except OSError:
            return "", offset


JOBS: dict[str, Job] = {}
JOBS_LOCK = threading.Lock()
CURRENT_JOB: str | None = None


def running_job() -> Job | None:
    with JOBS_LOCK:
        job = JOBS.get(CURRENT_JOB or "")
        if job and job.status == "running":
            return job
    return None


def start_job(
    kind: str,
    title: str,
    cmd: list[str],
    on_done=None,
) -> Job:
    global CURRENT_JOB
    with JOBS_LOCK:
        current = JOBS.get(CURRENT_JOB or "")
        if current and current.status == "running":
            raise RuntimeError(
                f"Уже выполняется: {current.title}. Дождитесь завершения."
            )
        ensure_layout()
        job = Job(kind, title)
        JOBS[job.id] = job
        CURRENT_JOB = job.id
        handle = job.log_path.open("wb")
        try:
            job.process = subprocess.Popen(
                cmd,
                stdout=handle,
                stderr=subprocess.STDOUT,
                stdin=subprocess.DEVNULL,
                cwd=str(APP_DIR),
                start_new_session=True,
                text=False,
            )
        except Exception:
            handle.close()
            job.status = "failed"
            job.error = "Не удалось запустить процесс"
            job.finished = now()
            raise
        handle.close()

    def wait() -> None:
        assert job.process is not None
        code = job.process.wait()
        job.returncode = code
        job.finished = now()
        if code == 0:
            job.status = "done"
        else:
            job.status = "failed"
            job.error = f"Процесс завершился с кодом {code}"
        try:
            if on_done is not None:
                on_done(job)
        except Exception as exc:  # noqa: BLE001 - shown in the panel
            job.status = "failed"
            job.error = str(exc)

    threading.Thread(target=wait, name=f"job-{job.id}", daemon=True).start()
    return job


# --------------------------------------------------------------------------- #
# models
# --------------------------------------------------------------------------- #

METRICS_PATH = STATE_DIR / "metrics.json"
METRICS_LOCK = threading.RLock()
# One FIFO window per model. A new check replaces the oldest one of that
# model only, so switching models never eats the other model's history.
METRICS: dict[str, list[dict]] = {}
METRICS_WRITE_AT = 0.0


def _clean_metric(item: object, model: str | None = None) -> dict | None:
    if not isinstance(item, dict):
        return None
    try:
        tok_s = float(item.get("tok_s") or 0)
        tokens = int(item.get("tokens") or 0)
        stamp = float(item.get("t") or 0)
        elapsed = float(item.get("elapsed") or 0)
    except (TypeError, ValueError):
        return None
    name = str(item.get("model") or model or "").strip()
    if not name or tok_s <= 0 or tokens <= 0 or stamp <= 0:
        return None
    return {
        "t": round(stamp, 3),
        "model": name,
        "tok_s": round(tok_s, 3),
        "tokens": tokens,
        "elapsed": round(elapsed, 2),
    }


def save_metrics() -> None:
    with METRICS_LOCK:
        models = {
            name: list(items[-SPEED_WINDOW:])
            for name, items in METRICS.items()
            if items
        }
    write_json(
        METRICS_PATH,
        {"version": 2, "window": SPEED_WINDOW, "models": models},
        0o600,
    )


def load_metrics() -> None:
    global METRICS
    data = read_json(METRICS_PATH, {})
    grouped: dict[str, list[dict]] = {}

    def add(name: str | None, item: object) -> None:
        clean = _clean_metric(item, name)
        if clean is not None:
            grouped.setdefault(clean["model"], []).append(clean)

    if isinstance(data, dict) and isinstance(data.get("models"), dict):
        for name, items in data["models"].items():
            if isinstance(items, list):
                for item in items:
                    add(str(name), item)
    elif isinstance(data, list):
        # v1 format: one flat list capped at 100.
        for item in data:
            add(None, item)

    with METRICS_LOCK:
        METRICS = {
            name: sorted(items, key=lambda item: item["t"])[-SPEED_WINDOW:]
            for name, items in grouped.items()
            if items
        }
    try:
        # Migrate the old flat file to the per-model format on first start.
        save_metrics()
    except OSError:
        pass


def metrics_worker() -> None:
    """Sample the proxy's live generation speed for every active request.

    The proxy already exposes tokens and elapsed seconds for all requests,
    regardless of which client (fork, official APK or relay user) started
    them. Sampling here keeps one short FIFO window per model.
    """
    global METRICS_WRITE_AT
    while True:
        try:
            health = proxy_health()
            live = health.get("live") or []
            stamp = now()
            model = next(iter(loaded_models()), "") if live else ""
            with METRICS_LOCK:
                for entry in live:
                    if not isinstance(entry, dict) or not model:
                        continue
                    try:
                        tok_s = float(entry.get("tok_s") or 0)
                        tokens = int(entry.get("tokens") or 0)
                        elapsed = float(entry.get("elapsed_s") or 0)
                    except (TypeError, ValueError):
                        continue
                    # One check = one 30-second sample. A check is empty when
                    # the model is idle, still reading the prompt, or slower
                    # than the configured floor.
                    if tok_s > SPEED_MIN and tokens > 0:
                        item = {
                            "t": round(stamp, 3),
                            "model": model,
                            "tok_s": round(tok_s, 3),
                            "tokens": tokens,
                            "elapsed": round(elapsed, 2),
                        }
                        bucket = METRICS.setdefault(model, [])
                        bucket.append(item)
                        if len(bucket) > SPEED_WINDOW:
                            del bucket[: len(bucket) - SPEED_WINDOW]
                if stamp - METRICS_WRITE_AT >= 15:
                    save_metrics()
                    METRICS_WRITE_AT = stamp
        except Exception:  # noqa: BLE001 - metrics must never stop the panel
            pass
        time.sleep(SPEED_INTERVAL)


def metrics_payload(window_minutes: int = 30) -> dict:
    cutoff = now() - window_minutes * 60
    with METRICS_LOCK:
        samples = [
            item
            for items in METRICS.values()
            for item in items
            if item.get("t", 0) >= cutoff
        ]
    health = proxy_health()
    live = health.get("live") or []
    current = 0.0
    for entry in live:
        if not isinstance(entry, dict):
            continue
        try:
            current += float(entry.get("tok_s_now") or entry.get("tok_s") or 0)
        except (TypeError, ValueError):
            pass
    average = (
        sum(float(item.get("tok_s") or 0) for item in samples) / len(samples)
        if samples
        else None
    )
    return {
        "avg_tok_s": round(average, 2) if average is not None else None,
        "current_tok_s": round(current, 2),
        "samples": len(samples),
        "window_minutes": window_minutes,
        "updated": samples[-1]["t"] if samples else None,
        "active": len(live),
    }


def speed_payload(window: int = 100) -> dict:
    """Average generation speed across every installed model.

    Each model keeps its own FIFO window of up to 100 checks. Unloaded and
    disabled models still have their own history; only models removed from
    disk are dropped from this statistic.
    """
    with METRICS_LOCK:
        per_model: dict[str, list[dict]] = {}
        for name, stored in METRICS.items():
            items = [
                item
                for item in stored
                if float(item.get("tok_s") or 0) > SPEED_MIN
            ]
            if items:
                per_model[name] = sorted(
                    items, key=lambda item: item.get("t", 0)
                )[-window:]

    all_items = [item for items in per_model.values() for item in items]
    models: dict[str, dict] = {}
    for name, items in per_model.items():
        total = sum(float(item["tok_s"]) for item in items)
        models[name] = {
            "count": len(items),
            "average": round(total / len(items), 2),
            "last": round(float(items[-1]["tok_s"]), 2),
        }

    average = (
        round(sum(float(item["tok_s"]) for item in all_items) / len(all_items), 2)
        if all_items
        else None
    )
    last = max(all_items, key=lambda item: item.get("t", 0)) if all_items else None
    return {
        "ok": True,
        "window": window,
        "history_count": len(all_items),
        "count": len(all_items),
        "average": average,
        "models": models,
        "last": last,
        "updated": last["t"] if last else None,
    }


SIZE_CACHE: dict[str, tuple[float, int]] = {}
SIZE_LOCK = threading.Lock()
CATALOG_CACHE: tuple[float, list] | None = None
CATALOG_LOCK = threading.Lock()


def dir_size(path: Path) -> int:
    key = str(path)
    with SIZE_LOCK:
        cached = SIZE_CACHE.get(key)
        if cached and now() - cached[0] < 120:
            return cached[1]
    total = 0
    try:
        for root, _dirs, files in os.walk(path):
            for name in files:
                try:
                    total += os.path.getsize(os.path.join(root, name))
                except OSError:
                    pass
    except OSError:
        pass
    with SIZE_LOCK:
        SIZE_CACHE[key] = (now(), total)
    return total


def clear_size_cache(path: Path | None = None) -> None:
    with SIZE_LOCK:
        if path is None:
            SIZE_CACHE.clear()
        else:
            SIZE_CACHE.pop(str(path), None)


def models_root() -> Path:
    return Path(CONFIG["models_dir"]).expanduser()


def disabled_root() -> Path:
    return models_root() / ".disabled"


def is_model_dir(path: Path) -> bool:
    return path.is_dir() and (path / "config.json").is_file()


def scan_installed() -> list[dict]:
    root = models_root()
    disabled = disabled_root()
    found: list[dict] = []
    seen: set[str] = set()

    def add(path: Path, enabled: bool) -> None:
        name = path.name
        if name in seen:
            return
        seen.add(name)
        found.append(
            {
                "name": name,
                "path": str(path),
                "enabled": enabled,
                "size": model_size(path),
                "context": read_model_context(path),
            }
        )

    for base, enabled in ((root, True), (disabled, False)):
        if not base.is_dir():
            continue
        for entry in sorted(base.iterdir(), key=lambda p: p.name.lower()):
            if entry.name.startswith("."):
                continue
            if is_model_dir(entry):
                add(entry, enabled)
            elif entry.is_dir():
                # Some downloads keep the model one level deeper.
                for child in sorted(entry.iterdir()):
                    if is_model_dir(child):
                        add(child, enabled)
    return found


def model_size(path: Path) -> int:
    """Weights may live in a sibling ``gguf/<name>`` folder (mode=link)."""
    total = dir_size(path)
    info = read_json(path / "gguf.json", {})
    if isinstance(info, dict):
        size = info.get("size")
        source = str(info.get("gguf") or "")
        if (
            isinstance(size, (int, float))
            and size > 0
            and source
            and not source.startswith(str(path))
        ):
            total += int(size)
    return total


def read_model_context(path: Path) -> int | None:
    config = read_json(path / "config.json", {})
    for key in ("max_position_embeddings", "n_positions", "context_length"):
        value = config.get(key) if isinstance(config, dict) else None
        if isinstance(value, (int, float)) and value > 0:
            return int(value)
    return None


def proxy_models() -> dict:
    try:
        value = proxy_json("/api/v1/models", timeout=8)
    except Exception:
        try:
            value = proxy_json("/v1/models", timeout=8)
        except Exception:
            return {"ok": False, "error": "Прокси не отвечает", "models": []}
    models = value.get("models") if isinstance(value, dict) else None
    if not isinstance(models, list):
        data = value.get("data") if isinstance(value, dict) else None
        models = data if isinstance(data, list) else []
    return {"ok": True, "models": models}


def catalog(force: bool = False) -> list[dict]:
    global CATALOG_CACHE
    with CATALOG_LOCK:
        if not force and CATALOG_CACHE and now() - CATALOG_CACHE[0] < 300:
            return CATALOG_CACHE[1]
    command = [CONFIG["coli_bin"], "setup", "--list", "--all", "--json"]
    try:
        result = run(command, timeout=90)
        data = json.loads(result.stdout or "[]")
        if not isinstance(data, list):
            data = []
    except Exception:
        data = []
    with CATALOG_LOCK:
        CATALOG_CACHE = (now(), data)
    return data


def models_payload(force_catalog: bool = False, with_catalog: bool = True) -> dict:
    installed = scan_installed()
    by_name = {item["name"]: item for item in installed}
    proxy = proxy_models()
    live = {}
    for item in proxy.get("models", []):
        if not isinstance(item, dict):
            continue
        key = str(item.get("key") or item.get("id") or "")
        if key:
            live[key] = item
            live[key.split(" #")[0]] = item
    for item in installed:
        info = live.get(item["name"], {})
        item["loaded"] = bool(info.get("loaded_instances")) or (
            info.get("state") == "loaded"
        )
        context = info.get("max_context_length") or info.get("context_length")
        if isinstance(context, (int, float)) and context > 0:
            item["context"] = int(context)
        item["display"] = info.get("display_name") or item["name"]

    entries = []
    for entry in (catalog(force=force_catalog) if with_catalog else []):
        if not isinstance(entry, dict):
            continue
        entry = dict(entry)
        # The proxy speaks the chat protocol only; image/video catalogs would
        # download tens of gigabytes and never appear in the model list.
        if str(entry.get("modality") or "text") != "text":
            continue
        if str(entry.get("kind") or "text") not in ("text", "llm", "chat"):
            continue
        model_id = str(entry.get("id") or "")
        entry["installed"] = model_id in by_name
        entry["installed_name"] = model_id if model_id in by_name else None
        entries.append(entry)

    total_size = sum(item["size"] for item in installed)
    return {
        "ok": True,
        "models_dir": str(models_root()),
        "installed": installed,
        "catalog": entries,
        "proxy": proxy,
        "total_size": total_size,
        "total_size_text": human_size(total_size),
        "metrics": metrics_payload(),
        "job": running_job().as_dict() if running_job() else None,
        "speed": speed_payload(),
    }


PENDING_APPLY = threading.Event()
APPLY_THREAD: threading.Thread | None = None
APPLY_LOCK = threading.Lock()


def proxy_needs_restart() -> bool:
    health = proxy_health()
    try:
        return int(health.get("control") or 0) < 2
    except (TypeError, ValueError):
        return True


def request_apply() -> None:
    """Restart the proxy once it is idle so a new catalog is visible.

    Current proxy builds rescan on their own (``control`` >= 2). Older ones
    need one restart; doing it during an answer would drop it, so a worker
    waits for the scheduler to be idle for a short grace period.
    """
    global APPLY_THREAD
    PENDING_APPLY.set()
    with APPLY_LOCK:
        if APPLY_THREAD is not None and APPLY_THREAD.is_alive():
            return
        APPLY_THREAD = threading.Thread(
            target=_apply_worker, name="apply-models", daemon=True
        )
        APPLY_THREAD.start()


def _apply_worker() -> None:
    idle_since: float | None = None
    while True:
        if not PENDING_APPLY.is_set():
            idle_since = None
            time.sleep(2)
            continue
        health = proxy_health()
        scheduler = health.get("scheduler") or {}
        busy = bool(scheduler.get("active") or scheduler.get("queued"))
        if busy:
            idle_since = None
            time.sleep(2)
            continue
        if idle_since is None:
            idle_since = now()
            time.sleep(2)
            continue
        if now() - idle_since < 12:
            time.sleep(2)
            continue
        systemctl("restart", CONFIG["proxy_service"])
        PENDING_APPLY.clear()
        idle_since = None
        clear_size_cache()


def proxy_refresh() -> None:
    try:
        proxy_json("/v1/models", timeout=8)
    except Exception:
        pass


def apply_model_change() -> bool:
    """Refresh the catalog; restart only when the running proxy is older."""
    proxy_refresh()
    if proxy_needs_restart():
        request_apply()
        return False
    return True


def find_installed(name: str) -> dict | None:
    for item in scan_installed():
        if item["name"] == name:
            return item
    return None


def unload_if_loaded(name: str) -> None:
    try:
        proxy_json("/api/v1/models/unload", {"model": name}, timeout=30)
    except Exception:
        pass


def install_from_catalog(model_id: str) -> str:
    entry = next(
        (item for item in catalog() if str(item.get("id")) == model_id), None
    )
    if entry is None:
        raise RuntimeError("Модель не найдена в каталоге colibri")
    if find_installed(model_id):
        raise RuntimeError("Модель уже установлена")
    title = f"Установка {entry.get('name') or model_id}"
    cmd = [
        CONFIG["coli_bin"],
        "setup",
        "--model",
        model_id,
        "--yes",
        "--no-start",
        "--no-browser",
        "--dir",
        str(models_root()),
    ]

    def done(job: Job) -> None:
        if job.status != "done":
            return
        proxy_refresh()
        if not proxy_health().get("ok"):
            systemctl("restart", CONFIG["proxy_service"])
        clear_size_cache()
        # The setup may have changed the served model directory.
        proxy_refresh()

    job = start_job("install", title, cmd, on_done=done)
    return job.id


def install_from_url(name: str, url: str) -> str:
    name = re.sub(r"[^A-Za-z0-9._ -]+", "_", name).strip(" ._-")
    if not name:
        raise RuntimeError("Укажите имя модели")
    if find_installed(name):
        raise RuntimeError("Модель с таким именем уже есть")
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https"):
        raise RuntimeError("Ссылка должна начинаться с http:// или https://")
    filename = Path(urllib.parse.unquote(parsed.path)).name or f"{name}.gguf"
    if not filename.lower().endswith(".gguf"):
        filename += ".gguf"
    download_dir = models_root() / "gguf" / name
    target = download_dir / filename
    target_dir = models_root() / name
    script = (
        "set -e\n"
        f"mkdir -p {shlex_quote(str(download_dir))}\n"
        f"curl -fL --retry 5 --retry-all-errors --progress-bar "
        f"-o {shlex_quote(str(target))} {shlex_quote(url)}\n"
        f"{shlex_quote(CONFIG['coli_bin'])} import {shlex_quote(str(target))} "
        f"--out {shlex_quote(str(target_dir))} --mode link\n"
    )
    title = f"Загрузка {name}"

    def done(job: Job) -> None:
        if job.status != "done":
            return
        clear_size_cache()
        apply_model_change()

    return start_job("install", title, ["bash", "-lc", script], on_done=done).id


def install_from_path(name: str, source: str) -> str:
    name = re.sub(r"[^A-Za-z0-9._ -]+", "_", name).strip(" ._-")
    if not name:
        raise RuntimeError("Укажите имя модели")
    source_path = Path(source).expanduser()
    if not source_path.is_file() or source_path.suffix.lower() != ".gguf":
        raise RuntimeError("Нужен существующий файл .gguf")
    target_dir = models_root() / name
    cmd = [
        CONFIG["coli_bin"],
        "import",
        str(source_path),
        "--out",
        str(target_dir),
        "--mode",
        "link",
    ]

    def done(job: Job) -> None:
        if job.status != "done":
            return
        clear_size_cache()
        apply_model_change()

    return start_job("install", f"Импорт {name}", cmd, on_done=done).id


def remove_model(name: str) -> bool:
    item = find_installed(name)
    if item is None:
        raise RuntimeError("Модель не найдена")
    if item.get("loaded"):
        unload_if_loaded(name)
    path = Path(item["path"])
    info = read_json(path / "gguf.json", {})
    referenced = []
    if isinstance(info, dict) and info.get("gguf"):
        referenced.append(Path(str(info["gguf"])))
        for part in info.get("parts_list") or []:
            referenced.append(Path(str(part)))
    shutil.rmtree(path)
    cleared = [path]
    for source in referenced:
        try:
            if not source.is_file():
                continue
            # Do not delete a GGUF that another installed model still uses.
            used_elsewhere = False
            for other in scan_installed():
                other_info = read_json(Path(other["path"]) / "gguf.json", {})
                if str(other_info.get("gguf") or "") == str(source):
                    used_elsewhere = True
                    break
            if used_elsewhere:
                continue
            source.unlink()
            cleared.append(source.parent)
            try:
                source.parent.rmdir()
            except OSError:
                pass
        except OSError:
            pass
    for cleared_path in cleared:
        clear_size_cache(cleared_path)
    # A removed model should not keep contributing to the all-models average.
    with METRICS_LOCK:
        METRICS.pop(name, None)
    try:
        save_metrics()
    except OSError:
        pass
    return apply_model_change()


def toggle_model(name: str, enabled: bool) -> bool | None:
    item = find_installed(name)
    if item is None:
        raise RuntimeError("Модель не найдена")
    if item["enabled"] == enabled:
        return
    if not enabled and item.get("loaded"):
        unload_if_loaded(name)
    source = Path(item["path"])
    destination_root = models_root() if enabled else disabled_root()
    destination_root.mkdir(parents=True, exist_ok=True)
    destination = destination_root / name
    if destination.exists():
        raise RuntimeError(f"Каталог {destination} уже существует")
    shutil.move(str(source), str(destination))
    clear_size_cache(source)
    return apply_model_change()


def load_model_now(name: str) -> dict:
    return proxy_json(
        "/api/v1/models/load",
        {"model": name, "context_length": None},
        timeout=600,
    )


def unload_model_now() -> dict:
    return proxy_json("/api/v1/models/unload", {}, timeout=60)


def proxy_health() -> dict:
    try:
        return proxy_json("/health", timeout=6)
    except Exception as exc:  # noqa: BLE001
        return {"ok": False, "error": str(exc)}


def shlex_quote(value: str) -> str:
    import shlex

    return shlex.quote(value)


# --------------------------------------------------------------------------- #
# relay panel
# --------------------------------------------------------------------------- #

PANEL_LOCK = threading.Lock()
PANEL_CLIENT: "PanelClient | None" = None
RELAY_CACHE: tuple[float, dict] | None = None
RELAY_CACHE_LOCK = threading.Lock()


def relay_config() -> dict:
    return CONFIG.get("relay", {})


class PanelClient:
    def __init__(self, base_url: str, username: str, password: str):
        parsed = urllib.parse.urlparse(base_url.rstrip("/"))
        if parsed.scheme not in ("http", "https"):
            raise RuntimeError("Адрес панели relay должен быть http(s)")
        path = parsed.path.rstrip("/")
        self.base = f"{parsed.scheme}://{parsed.netloc}{path}"
        self.username = username
        self.password = password
        self.jar = CookieJar()
        self.opener = urllib.request.build_opener(
            urllib.request.HTTPCookieProcessor(self.jar)
        )

    def request(
        self,
        path: str,
        data: dict | None = None,
        timeout: float = 6.0,
        allow_redirect: bool = True,
    ) -> tuple[int, str, str]:
        url = self.base + path
        body = None
        headers = {"User-Agent": "Colibri-Control/1.0"}
        if data is not None:
            body = urllib.parse.urlencode(data).encode("utf-8")
            headers["Content-Type"] = "application/x-www-form-urlencoded"
        request = urllib.request.Request(
            url, data=body, headers=headers, method="POST" if data is not None else "GET"
        )

        class NoRedirect(urllib.request.HTTPRedirectHandler):
            def redirect_request(self, req, fp, code, msg, headers, newurl):
                return None

        opener = self.opener
        if not allow_redirect:
            opener = urllib.request.build_opener(
                urllib.request.HTTPCookieProcessor(self.jar), NoRedirect
            )
        try:
            with opener.open(request, timeout=timeout) as response:
                return response.status, response.geturl(), response.read().decode(
                    "utf-8", "replace"
                )
        except urllib.error.HTTPError as exc:
            return exc.code, url, exc.read().decode("utf-8", "replace")

    def login(self) -> None:
        status, final, body = self.request(
            "/login",
            {"username": self.username, "password": self.password},
            allow_redirect=False,
        )
        if status not in (301, 302, 303, 307, 308):
            raise RuntimeError("Не удалось войти в панель relay")
        # A redirect to the login page again means the credentials were wrong.
        location = ""
        try:
            status, final, body = self.request("/", allow_redirect=True)
        except Exception:
            pass
        if "/login" in final:
            raise RuntimeError("Неверный логин или пароль панели relay")

    def csrf(self) -> str:
        _status, _url, body = self.request("/users")
        match = re.search(r'name="csrf" value="([^"]+)"', body)
        if not match:
            raise RuntimeError("Не удалось получить CSRF-токен панели relay")
        return match.group(1)

    def users(self) -> list[dict]:
        _status, _url, body = self.request("/users")
        users = []
        for row in re.split(r"<tr\b", body)[1:]:
            if 'data-label="Логин"' not in row:
                continue
            link = re.search(r'href="[^"]*?/panel/users/(u-[^"]+)"', row)
            name = re.search(r"<strong>(.*?)</strong>", row, re.S)
            if not link or not name:
                continue
            role = re.search(
                r'data-label="Роль">\s*<span class="pill[^"]*">([^<]+)</span>',
                row,
            )
            pill = re.search(
                r'data-label="Статус">\s*<span class="pill ([^"]+)">([^<]+)</span>',
                row,
            )
            devices = re.search(r'data-label="Устройства">\s*(\d+)', row)
            tokens = re.search(r'data-label="Токены">\s*(\d+)', row)
            last = re.search(
                r'data-label="Последний вход"[^>]*>(.*?)</td>', row, re.S
            )
            users.append(
                {
                    "id": link.group(1),
                    "username": html.unescape(re.sub(r"<[^>]+>", "", name.group(1))).strip(),
                    "role": role.group(1).strip() if role else "user",
                    "disabled": bool(pill and "off" in pill.group(1)),
                    "status": pill.group(2).strip() if pill else "",
                    "devices": int(devices.group(1)) if devices else 0,
                    "tokens": int(tokens.group(1)) if tokens else 0,
                    "last_login": html.unescape(
                        re.sub(r"<[^>]+>", "", last.group(1))
                    ).strip()
                    if last
                    else "",
                }
            )
        return users

    def device(self, device_id: str) -> dict:
        _status, _url, body = self.request(f"/devices/{urllib.parse.quote(device_id)}")
        if 'class="login"' in body:
            raise RuntimeError("Сессия панели relay истекла")
        info: dict = {"id": device_id}
        status = re.search(
            r'js-device-status[^>]*>([^<]+)<', body
        )
        if status:
            info["status"] = html.unescape(status.group(1)).strip()
            info["online"] = "онлайн" in info["status"]
        last = re.search(
            r'<div class="label">Последняя связь</div><div class="value">(.*?)</div>',
            body,
        )
        if last:
            info["last_seen"] = html.unescape(re.sub(r"<[^>]+>", "", last.group(1))).strip()
        owner = re.search(
            r'<div class="label">Владелец</div><div class="value">.*?<a [^>]*>(.*?)</a>',
            body,
            re.S,
        )
        if owner:
            info["owner"] = html.unescape(re.sub(r"<[^>]+>", "", owner.group(1))).strip()
        shares = re.findall(
            r'<td><a href="[^"]*?/panel/users/u-[^"]+">([^<]+)</a></td>',
            body,
        )
        info["shared_with"] = [html.unescape(name).strip() for name in shares]
        e2e = re.search(
            r"<h3>E2E-ключ</h3>\s*<div class=\"mono\"[^>]*>(.*?)</div>", body, re.S
        )
        if e2e:
            info["e2e_key"] = html.unescape(e2e.group(1)).strip()
        local = re.findall(
            r'<div class="label">(LM Studio|Мост|Плагин)</div>'
            r'<div class="value mono"[^>]*>(.*?)</div>',
            body,
        )
        info["local"] = {key: html.unescape(value).strip() for key, value in local}
        return info

    def create_user(
        self, username: str, password: str, role: str
    ) -> dict:
        existing = {
            item["username"].lower(): item for item in self.users()
        }
        if username.lower() in existing:
            raise RuntimeError(f"Пользователь {username} уже существует")
        token = self.csrf()
        status, _url, body = self.request(
            "/users/create",
            {
                "csrf": token,
                "username": username,
                "password": password,
                "role": role,
            },
            allow_redirect=False,
        )
        generated = ""
        if status in (301, 302, 303, 307, 308):
            _status, _url, body = self.request("/users")
        else:
            generated = self.parse_secret(body)
        users = self.users()
        created = next(
            (item for item in users if item["username"].lower() == username.lower()),
            None,
        )
        if created is None:
            raise RuntimeError(self.parse_error(body) or "Пользователь не создан")
        return {"user": created, "password": generated}

    def delete_user(self, user_id: str) -> None:
        token = self.csrf()
        self.request(
            "/users/delete",
            {"csrf": token, "id": user_id},
        )
        users = self.users()
        if any(item["id"] == user_id for item in users):
            raise RuntimeError("Панель relay не удалила пользователя")

    def toggle_user(self, user_id: str, disabled: bool) -> None:
        token = self.csrf()
        self.request(
            "/users/toggle",
            {
                "csrf": token,
                "id": user_id,
                "disabled": "1" if disabled else "0",
            },
        )

    def reset_password(self, user_id: str) -> str:
        token = self.csrf()
        _status, _url, body = self.request(
            "/users/password", {"csrf": token, "id": user_id}
        )
        password = self.parse_secret(body)
        if not password:
            raise RuntimeError("Панель не вернула новый пароль")
        return password

    @staticmethod
    def parse_secret(body: str) -> str:
        match = re.search(r"<pre>(.*?)</pre>", body, re.S)
        return html.unescape(match.group(1)).strip() if match else ""

    @staticmethod
    def parse_error(body: str) -> str:
        for pattern in (
            r'class="[^"]*error[^"]*"[^>]*>(.*?)</',
            r'class="[^"]*alert[^"]*"[^>]*>(.*?)</',
            r"<p class=\"muted\">(.*?)</p>",
        ):
            match = re.search(pattern, body, re.S)
            if match:
                text = html.unescape(re.sub(r"<[^>]+>", "", match.group(1))).strip()
                if text and "Пароль" not in text:
                    return text
        return ""


def panel() -> PanelClient:
    global PANEL_CLIENT
    relay = relay_config()
    with PANEL_LOCK:
        if PANEL_CLIENT is None:
            if not relay.get("panel_url") or not relay.get("password"):
                raise RuntimeError(
                    "Relay не настроен: заполните panel_url и password "
                    f"в {CONFIG_PATH}"
                )
            PANEL_CLIENT = PanelClient(
                relay["panel_url"], relay["username"], relay["password"]
            )
            PANEL_CLIENT.login()
        return PANEL_CLIENT


def agent_shares_push(clients: list[str]) -> None:
    relay = relay_config()
    agent_path = Path(relay.get("agent_config", "")).expanduser()
    agent = read_json(agent_path, {}) or {}
    relay_url = str(agent.get("relay_url", ""))
    if relay_url.startswith("wss://"):
        relay_url = "https://" + relay_url[len("wss://") :]
    elif relay_url.startswith("ws://"):
        relay_url = "http://" + relay_url[len("ws://") :]
    if not relay_url or not agent.get("device_id") or not agent.get("agent_secret"):
        return
    endpoint = urllib.parse.urlparse(relay_url)
    url = f"{endpoint.scheme}://{endpoint.netloc}/api/agent/shares"
    http_json(
        url,
        {"clients": clients},
        headers={
            "X-Device": str(agent["device_id"]),
            "Authorization": f"Bearer {agent['agent_secret']}",
            "User-Agent": "colibri-control/1.0",
        },
        timeout=15,
    )


def relay_shares() -> list[str]:
    relay = relay_config()
    path = Path(relay.get("sharing_file", "")).expanduser()
    data = read_json(path, {}) or {}
    values = data.get("relaySharing")
    if values is None:
        values = data.get("clients")
    if not isinstance(values, list):
        return []
    return [str(item) for item in values]


def set_relay_shares(users: list[str]) -> list[str]:
    clean = []
    seen = set()
    for name in users:
        name = str(name).strip()
        if not name or name.lower() in seen:
            continue
        seen.add(name.lower())
        clean.append(name)
    relay = relay_config()
    path = Path(relay.get("sharing_file", "")).expanduser()
    data = read_json(path, {}) or {}
    data["relaySharing"] = clean
    write_json(path, data)
    agent_shares_push(clean)
    return clean


def relay_snapshot(force: bool = False, probe: bool = True) -> dict:
    """Returns the relay summary.

    `probe=False` never opens a socket: the overview must stay usable when the
    relay panel is unreachable, which is exactly when its address looks
    "missing" in the UI. `/api/relay` still probes, with a short timeout.
    """
    global RELAY_CACHE
    relay = relay_config()
    baseline = {
        "ok": False,
        "configured": bool(relay.get("panel_url") and relay.get("password")),
        "panel_url": relay.get("panel_url", ""),
        "device_id": relay.get("device_id", ""),
        "users": [],
        "device": {},
        "shares": relay_shares(),
        "error": None,
    }
    with RELAY_CACHE_LOCK:
        cached = RELAY_CACHE[1] if RELAY_CACHE else None
        cached_at = RELAY_CACHE[0] if RELAY_CACHE else 0
    if not probe:
        if cached is None:
            baseline["error"] = "Панель relay ещё не проверена"
            return baseline
        result = dict(cached)
        # The local share list and the configured address are authoritative.
        result["panel_url"] = baseline["panel_url"]
        result["device_id"] = baseline["device_id"]
        result["configured"] = baseline["configured"]
        result["shares"] = baseline["shares"]
        return result
    if not force and cached is not None and now() - cached_at < 15:
        return cached
    result = baseline
    try:
        client = panel()
        users = client.users()
        result["users"] = users
        if relay.get("device_id"):
            result["device"] = client.device(relay["device_id"])
        result["shares"] = relay_shares()
        result["ok"] = True
    except Exception as exc:  # noqa: BLE001
        result["error"] = str(exc)
        # Drop the cached panel session: it may have expired, and the next
        # attempt should log in again instead of repeating the same failure.
        global PANEL_CLIENT
        with PANEL_LOCK:
            PANEL_CLIENT = None
    with RELAY_CACHE_LOCK:
        RELAY_CACHE = (now(), result)
    return result


# --------------------------------------------------------------------------- #
# overview
# --------------------------------------------------------------------------- #


CPU_LOCK = threading.Lock()
CPU_SAMPLE: tuple[float, int, int] | None = None
GPU_LOCK = threading.Lock()
GPU_CACHE: tuple[float, list[dict]] = (0.0, [])


def _run_text(command: list[str], timeout: float = 4.0) -> str | None:
    """Run a short diagnostic command and return stdout, or None."""
    try:
        result = subprocess.run(
            command,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if result.returncode != 0:
        return None
    return result.stdout


def cpu_usage() -> float | None:
    """CPU load between two panel polls, with load average fallback."""
    global CPU_SAMPLE
    cores = os.cpu_count() or 1
    try:
        line = Path("/proc/stat").read_text().splitlines()[0]
        fields = [int(value) for value in line.split()[1:]]
        total = sum(fields)
        idle = fields[3] + (fields[4] if len(fields) > 4 else 0)
    except (OSError, ValueError, IndexError):
        total = idle = 0
    stamp = now()
    percent = None
    with CPU_LOCK:
        previous = CPU_SAMPLE
        if total and previous:
            delta_total = total - previous[1]
            delta_idle = idle - previous[2]
            if delta_total > 0:
                percent = 100 * (1 - delta_idle / delta_total)
        CPU_SAMPLE = (stamp, total, idle)
    if percent is None:
        try:
            percent = min(100.0, os.getloadavg()[0] / cores * 100)
        except OSError:
            return None
    return round(max(0.0, min(100.0, percent)), 1)


def gpu_stats() -> list[dict]:
    """NVIDIA metrics through nvidia-smi; empty when there is no GPU."""
    global GPU_CACHE
    stamp = now()
    with GPU_LOCK:
        if stamp - GPU_CACHE[0] < 5:
            return GPU_CACHE[1]
    output = _run_text(
        [
            "nvidia-smi",
            "--query-gpu=index,name,utilization.gpu,memory.used,memory.total,"
            "temperature.gpu",
            "--format=csv,noheader,nounits",
        ],
        timeout=3,
    )
    cards: list[dict] = []
    for line in (output or "").splitlines():
        parts = [part.strip() for part in line.split(",")]
        if len(parts) < 6:
            continue
        try:
            cards.append(
                {
                    "index": int(parts[0]),
                    "name": parts[1],
                    "utilization": int(float(parts[2])),
                    "memory_used": int(float(parts[3])) * 1024 * 1024,
                    "memory_total": int(float(parts[4])) * 1024 * 1024,
                    "temperature": int(float(parts[5])),
                }
            )
        except ValueError:
            continue
    with GPU_LOCK:
        GPU_CACHE = (stamp, cards)
    return cards


def system_stats() -> dict:
    stats = {"cores": os.cpu_count() or 1}
    try:
        load = os.getloadavg()
        stats["load"] = [round(value, 2) for value in load]
    except OSError:
        stats["load"] = [0, 0, 0]
    usage = cpu_usage()
    if usage is not None:
        stats["cpu_percent"] = usage
    try:
        stats["uptime"] = int(float(Path("/proc/uptime").read_text().split()[0]))
    except (OSError, ValueError, IndexError):
        pass
    try:
        info = {}
        for line in Path("/proc/meminfo").read_text().splitlines():
            key, _, value = line.partition(":")
            info[key] = value.strip()
        total = int(info.get("MemTotal", "0 kB").split()[0]) * 1024
        available = int(info.get("MemAvailable", "0 kB").split()[0]) * 1024
        stats["ram_total"] = total
        stats["ram_used"] = total - available
        stats["ram_percent"] = (
            round((total - available) / total * 100, 1) if total else 0
        )
        swap_total = int(info.get("SwapTotal", "0 kB").split()[0]) * 1024
        swap_free = int(info.get("SwapFree", "0 kB").split()[0]) * 1024
        stats["swap_total"] = swap_total
        stats["swap_used"] = max(0, swap_total - swap_free)
    except (OSError, ValueError, IndexError):
        pass
    try:
        usage = shutil.disk_usage(str(models_root()))
        stats["disk_total"] = usage.total
        stats["disk_free"] = usage.free
        stats["disk_percent"] = (
            round((usage.total - usage.free) / usage.total * 100, 1)
            if usage.total
            else 0
        )
    except OSError:
        pass
    stats["gpu"] = gpu_stats()
    return stats


def overview_payload() -> dict:
    health = proxy_health()
    models = models_payload(with_catalog=False)
    installed = models["installed"]
    relay = relay_snapshot(probe=False)
    job = running_job()
    return {
        "ok": True,
        "time": now(),
        "build": CONTROL_BUILD,
        "proxy": health,
        "proxy_url": CONFIG["proxy_url"],
        "models": {
            "installed": len(installed),
            "enabled": sum(1 for item in installed if item["enabled"]),
            "disabled": sum(1 for item in installed if not item["enabled"]),
            "loaded": [item["name"] for item in installed if item.get("loaded")],
            "size": models["total_size_text"],
        },
        "system": system_stats(),
        "relay": relay,
        "job": job.as_dict() if job else None,
        "config_path": str(CONFIG_PATH),
        "models_dir": str(models_root()),
    }


def log_path(name: str) -> Path:
    paths = {
        "proxy": Path("~/.local/state/lm-chat/official-proxy.log").expanduser(),
        "engine": Path("~/.local/state/lm-chat/official-colibri.log").expanduser(),
        "control": STATE_DIR / "control.log",
        "relay": Path("~/.local/state/lm-chat/relay-agent.log").expanduser(),
        "panel": STATE_DIR / "control.log",
    }
    path = paths.get(name)
    if path is None:
        raise RuntimeError("Неизвестный лог")
    return path


def log_tail(name: str, lines: int = 200) -> dict:
    path = log_path(name)
    lines = max(10, min(int(lines or 200), 2000))
    try:
        with path.open("rb") as handle:
            handle.seek(0, os.SEEK_END)
            size = handle.tell()
            chunk = min(size, 256 * 1024)
            handle.seek(size - chunk)
            data = handle.read().decode("utf-8", "replace")
        return {
            "ok": True,
            "name": name,
            "path": str(path),
            "lines": "\n".join(data.splitlines()[-lines:]),
        }
    except OSError as exc:
        return {
            "ok": False,
            "name": name,
            "path": str(path),
            "error": str(exc),
            "lines": "",
        }


SERVICE_LABELS = {
    "proxy": "Прокси colibri",
    "control": "Colibri Control",
    "relay": "Агент relay",
}


def service_units() -> dict[str, str]:
    return {
        "proxy": str(CONFIG.get("proxy_service") or "lm-colibri-proxy.service"),
        "control": str(
            CONFIG.get("control_service") or "colibri-control.service"
        ),
        "relay": str(
            CONFIG.get("relay_agent_service") or "lm-relay-agent.service"
        ),
    }


def service_status(name: str) -> dict:
    units = service_units()
    unit = units.get(name)
    if not unit:
        raise RuntimeError("Неизвестная служба")
    output = _run_text(
        [
            "systemctl",
            "--user",
            "show",
            unit,
            "--no-page",
            "--property=LoadState,ActiveState,SubState,MainPID,"
            "ExecMainStartTimestamp",
        ],
        timeout=5,
    )
    values: dict[str, str] = {}
    for line in (output or "").splitlines():
        key, _, value = line.partition("=")
        if key:
            values[key] = value
    state = values.get("ActiveState") or "unknown"
    return {
        "name": name,
        "label": SERVICE_LABELS.get(name, name),
        "unit": unit,
        "load": values.get("LoadState") or "unknown",
        "state": state,
        "sub": values.get("SubState") or "",
        "pid": int(values["MainPID"]) if values.get("MainPID", "").isdigit() else 0,
        "since": values.get("ExecMainStartTimestamp") or "",
        "active": state == "active",
    }


def services_payload() -> dict:
    services = []
    for name in ("proxy", "control", "relay"):
        try:
            services.append(service_status(name))
        except Exception as exc:  # noqa: BLE001 - one unit must not hide others
            services.append(
                {
                    "name": name,
                    "label": SERVICE_LABELS.get(name, name),
                    "unit": service_units().get(name, ""),
                    "state": "error",
                    "sub": str(exc),
                    "active": False,
                    "pid": 0,
                }
            )
    return {"ok": True, "services": services}


def restart_service(name: str) -> dict:
    unit = service_units().get(name)
    if not unit:
        raise RuntimeError("Неизвестная служба")
    result = subprocess.run(
        ["systemctl", "--user", "restart", unit],
        capture_output=True,
        text=True,
        timeout=45,
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(
            (result.stderr or result.stdout or "systemctl restart failed").strip()
        )
    return {"ok": True, "service": name, "unit": unit}


def engine_payload() -> dict:
    health = proxy_health()
    models = proxy_models()
    job = running_job()
    loaded = []
    for item in models.get("models", []):
        if not isinstance(item, dict):
            continue
        if item.get("loaded_instances") or item.get("state") == "loaded":
            loaded.append(
                {
                    "name": item.get("display_name")
                    or item.get("key")
                    or item.get("id")
                    or "",
                    "context": item.get("max_context_length")
                    or item.get("context_length")
                    or 0,
                    "arch": item.get("architecture") or item.get("arch") or "",
                }
            )
    return {
        "ok": True,
        "proxy": health,
        "proxy_url": CONFIG["proxy_url"],
        "models": models,
        "loaded": loaded,
        "job": job.as_dict() if job else None,
        "thinking": str(CONFIG.get("thinking", "auto")),
        "image_max_dimension": int(CONFIG.get("image_max_dimension", 512)),
        "vision_max_tokens": int(CONFIG.get("vision_max_tokens", 0)),
    }


def safe_config() -> dict:
    return {
        "config_path": str(CONFIG_PATH),
        "models_dir": str(models_root()),
        "coli_bin": CONFIG["coli_bin"],
        "proxy_url": CONFIG["proxy_url"],
        "proxy_service": CONFIG["proxy_service"],
        "control_service": CONFIG.get("control_service", ""),
        "relay_agent_service": CONFIG.get("relay_agent_service", ""),
        "image_max_dimension": int(CONFIG.get("image_max_dimension", 512)),
        "vision_max_tokens": int(CONFIG.get("vision_max_tokens", 0)),
        "thinking": str(CONFIG.get("thinking", "auto")),
        "relay_panel": relay_config().get("panel_url", ""),
        "relay_device": relay_config().get("device_id", ""),
        "has_relay_password": bool(relay_config().get("password")),
    }


def config_export() -> dict:
    return {
        "ok": True,
        "build": CONTROL_BUILD,
        "exported_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "config": json.loads(json.dumps(CONFIG)),
    }


def config_restore(value: object) -> dict:
    global CONFIG
    if not isinstance(value, dict):
        raise RuntimeError("Ожидается объект config")
    unknown = sorted(set(value) - set(DEFAULT_CONFIG))
    if unknown:
        raise RuntimeError("Неизвестные ключи: " + ", ".join(unknown))
    for key in ("auth", "relay"):
        if key in value and not isinstance(value[key], dict):
            raise RuntimeError(f"{key} должен быть объектом")
    if "port" in value:
        try:
            port = int(value["port"])
        except (TypeError, ValueError):
            raise RuntimeError("port должен быть числом") from None
        if not 1 <= port <= 65535:
            raise RuntimeError("port вне диапазона 1..65535")
    merged = deep_merge(CONFIG, value)
    save_config(merged)
    CONFIG = load_config()
    return {"ok": True, "config": safe_config()}


# --------------------------------------------------------------------------- #
# HTTP
# --------------------------------------------------------------------------- #

CONTENT_TYPES = {
    ".html": "text/html; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".js": "application/javascript; charset=utf-8",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".ico": "image/x-icon",
}


class Handler(BaseHTTPRequestHandler):
    server_version = "ColibriControl/1.0"
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt: str, *args) -> None:
        sys.stderr.write("%s - %s\n" % (self.address_string(), fmt % args))

    # ----------------------------------------------------------------- auth

    def _authorized(self) -> bool:
        auth = CONFIG.get("auth") or {}
        expected_user = str(auth.get("username") or "")
        expected_password = str(auth.get("password") or "")
        if not expected_user or not expected_password:
            return True
        header = self.headers.get("Authorization", "")
        if not header.startswith("Basic "):
            self._request_auth()
            return False
        try:
            decoded = base64.b64decode(header[6:]).decode("utf-8")
            user, _, password = decoded.partition(":")
        except (ValueError, UnicodeDecodeError):
            self._request_auth()
            return False
        ok = secrets.compare_digest(user, expected_user) and (
            secrets.compare_digest(password, expected_password)
        )
        if not ok:
            self._request_auth()
        return ok

    def _request_auth(self) -> None:
        self.send_response(401)
        self.send_header(
            "WWW-Authenticate", 'Basic realm="Colibri Control", charset="UTF-8"'
        )
        self.send_header("Content-Length", "0")
        self.end_headers()

    # ------------------------------------------------------------------ io

    def send_json(self, status: int, value) -> None:
        data = json.dumps(value, ensure_ascii=True).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            self.wfile.write(data)
        except BrokenPipeError:
            pass

    def send_download(self, path: Path) -> None:
        if not path.is_file():
            return self.send_json(404, {"ok": False, "error": "Файл не найден"})
        data = path.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header(
            "Content-Disposition",
            f'attachment; filename="{path.name or "log.txt"}"',
        )
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            self.wfile.write(data)
        except BrokenPipeError:
            pass

    def read_body(self) -> dict:
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0:
            return {}
        data = self.rfile.read(min(length, 1 << 20))
        try:
            value = json.loads(data)
            return value if isinstance(value, dict) else {}
        except ValueError:
            return {}

    def serve_static(self, path: str) -> None:
        relative = "index.html" if path in ("", "/") else path.lstrip("/")
        candidate = (STATIC_DIR / relative).resolve()
        if not str(candidate).startswith(str(STATIC_DIR.resolve()) + os.sep):
            self.send_error(404)
            return
        if not candidate.is_file():
            if "." not in relative:
                candidate = STATIC_DIR / "index.html"
            else:
                self.send_error(404)
                return
        data = candidate.read_bytes()
        self.send_response(200)
        self.send_header(
            "Content-Type",
            CONTENT_TYPES.get(candidate.suffix, "application/octet-stream"),
        )
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            self.wfile.write(data)
        except BrokenPipeError:
            pass

    # --------------------------------------------------------------- routes

    def do_GET(self) -> None:  # noqa: N802
        if not self._authorized():
            return
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        query = urllib.parse.parse_qs(parsed.query)
        try:
            if path == "/api/overview":
                return self.send_json(200, overview_payload())
            if path == "/api/models":
                return self.send_json(200, models_payload())
            if path == "/api/models/catalog":
                return self.send_json(200, {"ok": True, "catalog": catalog()})
            if path == "/api/relay":
                return self.send_json(200, relay_snapshot(force=True))
            if path == "/api/services":
                return self.send_json(200, services_payload())
            if path == "/api/engine":
                return self.send_json(200, engine_payload())
            if path == "/api/jobs":
                with JOBS_LOCK:
                    values = [job.as_dict() for job in JOBS.values()]
                values.sort(key=lambda item: item["created"], reverse=True)
                return self.send_json(200, {"ok": True, "jobs": values[:20]})
            if path.startswith("/api/jobs/"):
                job_id = path.rsplit("/", 1)[-1]
                with JOBS_LOCK:
                    job = JOBS.get(job_id)
                if job is None:
                    return self.send_json(404, {"ok": False, "error": "Задание не найдено"})
                offset = int(query.get("offset", ["0"])[0] or 0)
                text, end = job.read_log(offset)
                value = job.as_dict()
                value["log"] = text
                value["offset"] = end
                return self.send_json(200, {"ok": True, "job": value})
            if path == "/api/logs":
                name = query.get("name", ["proxy"])[0]
                lines = int(query.get("lines", ["200"])[0] or 200)
                return self.send_json(200, log_tail(name, lines))
            if path == "/api/logs/download":
                name = query.get("name", ["proxy"])[0]
                return self.send_download(log_path(name))
            if path == "/api/config":
                return self.send_json(200, {"ok": True, "config": safe_config()})
            if path == "/api/config/backup":
                return self.send_json(200, config_export())
            if path == "/api/health":
                return self.send_json(
                    200, {"ok": True, "time": now(), "build": CONTROL_BUILD}
                )
            if not path.startswith("/api/"):
                return self.serve_static(path)
            return self.send_json(404, {"ok": False, "error": "not found"})
        except Exception as exc:  # noqa: BLE001
            return self.send_json(500, {"ok": False, "error": str(exc)})

    def do_POST(self) -> None:  # noqa: N802
        if not self._authorized():
            return
        path = urllib.parse.urlparse(self.path).path
        body = self.read_body()
        try:
            if path == "/api/models/install":
                model_id = str(body.get("id") or "").strip()
                url = str(body.get("url") or "").strip()
                source = str(body.get("path") or "").strip()
                name = str(body.get("name") or "").strip()
                if model_id:
                    job_id = install_from_catalog(model_id)
                elif url and name:
                    job_id = install_from_url(name, url)
                elif source and name:
                    job_id = install_from_path(name, source)
                else:
                    return self.send_json(
                        400,
                        {"ok": False, "error": "Нужен id каталога, ссылка или путь"},
                    )
                return self.send_json(200, {"ok": True, "job": job_id})
            if path == "/api/models/remove":
                name = str(body.get("name") or "").strip()
                applied = remove_model(name)
                return self.send_json(200, {"ok": True, "applied": applied})
            if path == "/api/models/toggle":
                name = str(body.get("name") or "").strip()
                enabled = bool(body.get("enabled"))
                applied = toggle_model(name, enabled)
                return self.send_json(200, {"ok": True, "applied": applied})
            if path == "/api/models/load":
                name = str(body.get("name") or "").strip()
                item = find_installed(name)
                if item is None:
                    return self.send_json(404, {"ok": False, "error": "Модель не найдена"})
                if not item["enabled"]:
                    return self.send_json(400, {"ok": False, "error": "Модель выключена"})
                if item.get("loaded"):
                    return self.send_json(200, {"ok": True, "already": True})
                result = load_model_now(name)
                return self.send_json(200, {"ok": True, "result": result})
            if path == "/api/models/unload":
                result = unload_model_now()
                return self.send_json(200, {"ok": True, "result": result})
            if path == "/api/models/refresh":
                proxy_refresh()
                return self.send_json(200, {"ok": True})
            if path == "/api/relay/users/create":
                username = str(body.get("username") or "").strip()
                password = str(body.get("password") or "")
                role = str(body.get("role") or "user")
                share = bool(body.get("share"))
                if len(username) < 3:
                    return self.send_json(400, {"ok": False, "error": "Логин минимум 3 символа"})
                result = panel().create_user(username, password, role)
                shares = relay_shares()
                if share:
                    shares.append(result["user"]["username"])
                    set_relay_shares(shares)
                with RELAY_CACHE_LOCK:
                    global RELAY_CACHE
                    RELAY_CACHE = None
                return self.send_json(200, {"ok": True, **result})
            if path == "/api/relay/users/delete":
                user_id = str(body.get("id") or "")
                client = panel()
                client.delete_user(user_id)
                # A deleted user must not stay in the agent share list: the
                # relay rejects the whole list with "unknown client".
                valid = {
                    str(user.get("username") or "").lower()
                    for user in client.users()
                }
                current = relay_shares()
                pruned = [
                    name for name in current if name.lower() in valid
                ]
                if pruned != current:
                    set_relay_shares(pruned)
                with RELAY_CACHE_LOCK:
                    RELAY_CACHE = None
                return self.send_json(200, {"ok": True})
            if path == "/api/relay/users/toggle":
                user_id = str(body.get("id") or "")
                disabled = bool(body.get("disabled"))
                panel().toggle_user(user_id, disabled)
                with RELAY_CACHE_LOCK:
                    RELAY_CACHE = None
                return self.send_json(200, {"ok": True})
            if path == "/api/relay/users/password":
                user_id = str(body.get("id") or "")
                password = panel().reset_password(user_id)
                return self.send_json(200, {"ok": True, "password": password})
            if path == "/api/relay/shares":
                users = body.get("users")
                if not isinstance(users, list):
                    return self.send_json(400, {"ok": False, "error": "users должен быть списком"})
                clean = set_relay_shares([str(item) for item in users])
                with RELAY_CACHE_LOCK:
                    RELAY_CACHE = None
                return self.send_json(200, {"ok": True, "shares": clean})
            if path == "/api/services/restart":
                name = str(body.get("name") or "").strip()
                return self.send_json(200, restart_service(name))
            if path == "/api/config/restore":
                return self.send_json(200, config_restore(body.get("config")))
            if path == "/api/open":
                target = str(body.get("target") or "")
                folders = {
                    "config": CONFIG_PATH.parent,
                    "models": models_root(),
                    "state": STATE_DIR,
                }
                folder = folders.get(target)
                if folder is None:
                    return self.send_json(400, {"ok": False, "error": "Неизвестная папка"})
                subprocess.Popen(
                    ["xdg-open", str(folder)],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                return self.send_json(200, {"ok": True})
            if path == "/api/config/images":
                try:
                    image_max = int(body.get("image_max_dimension", CONFIG.get("image_max_dimension", 512)))
                    vision_tokens = int(body.get("vision_max_tokens", CONFIG.get("vision_max_tokens", 0)))
                except (TypeError, ValueError):
                    return self.send_json(400, {"ok": False, "error": "Нужны целые числа"})
                thinking = str(body.get("thinking", CONFIG.get("thinking", "auto"))).strip().lower()
                if thinking not in ("auto", "on", "off"):
                    return self.send_json(400, {"ok": False, "error": "thinking: auto, on или off"})
                image_max = max(0, min(image_max, 8192))
                vision_tokens = max(0, min(vision_tokens, 131072))
                CONFIG["image_max_dimension"] = image_max
                CONFIG["vision_max_tokens"] = vision_tokens
                CONFIG["thinking"] = thinking
                save_config(CONFIG)
                return self.send_json(
                    200,
                    {
                        "ok": True,
                        "image_max_dimension": image_max,
                        "vision_max_tokens": vision_tokens,
                        "thinking": thinking,
                    },
                )
            if path == "/api/proxy/restart":
                return self.send_json(200, restart_service("proxy"))
            return self.send_json(404, {"ok": False, "error": "not found"})
        except Exception as exc:  # noqa: BLE001
            return self.send_json(500, {"ok": False, "error": str(exc)})


def main() -> None:
    ensure_layout()
    load_metrics()
    threading.Thread(target=metrics_worker, name="metrics", daemon=True).start()
    if not CONFIG_PATH.is_file():
        save_config(CONFIG)
    host = CONFIG.get("host", "127.0.0.1")
    port = int(CONFIG.get("port", 8799))
    server = ThreadingHTTPServer((host, port), Handler)
    server.daemon_threads = True
    print(f"Colibri Control: http://{host}:{port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
