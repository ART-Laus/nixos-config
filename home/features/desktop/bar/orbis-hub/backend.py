#!/usr/bin/env python3
"""Orbis Hub backend.

A small bridge between the Orbis donut and the upstream conversion engine
(``filee-cli``).  The engine owns the conversion catalogue: profiles, presets
and which targets fit a file come from the installed release.  Orbis only
builds the ring for the current selection, runs one preset and streams the
engine's JSON events back to QML.

The only actions that are not engine presets are:
  * ``__download`` — yt-dlp, best video+audio, into ~/Downloads;
  * MP4/MOV/... → MP3 is the engine's own ``to-mp3`` preset.
"""

from __future__ import annotations

import argparse
import json
import mimetypes
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
from pathlib import Path

HERE = Path(__file__).resolve().parent
PROFILES = json.loads((HERE / "profiles.json").read_text(encoding="utf-8"))

ENGINE = os.environ.get("FILEE_CLI", "filee-cli")
YTDLP = os.environ.get("YTDLP", "yt-dlp")
HYPRCTL = os.environ.get("HYPRCTL", "hyprctl")
WLPASTE = os.environ.get("WLPASTE", "wl-paste")
STATE_HOME = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state"))
CACHE_HOME = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache"))
LOG_DIR = STATE_HOME / "orbis-hub" / "logs"
CACHE_FILE = CACHE_HOME / "orbis-hub" / "catalog.json"

# Presets that work on a file without changing its container.  Filee's donut
# offers them even when the target format is the source format.
MODIFY_OK = {
    "half-size",
    "grayscale",
    "remove-background",
    "trim-transparent",
    "translate",
    "remove-metadata",
    "compress-image",
    "rotate-left",
    "rotate-right",
    "rotate-180",
    "flip-horizontal",
    "flip-vertical",
    "pdf-rotate-left",
    "pdf-rotate-right",
    "pdf-nup-2",
    "pdf-nup-4",
    "pdf-nup-6",
    "pdf-nup-8",
    "pdf-nup-9",
    "mp4-720",
    "mp4-hevc",
    "mp4-av1",
    "mp3-128",
    "jpg-70",
    "tiff-300",
}
ALWAYS = {"zip-all", "extract", "to-zip", "to-7z", "to-iso"}
CATEGORY_PROFILE = {
    "image": "images",
    "vector": "vector",
    "pdf": "pdf",
    "document": "office",
    "hwp": "hwp",
    "spreadsheet": "spreadsheets",
    "presentation": "presentations",
    "text": "text",
    "data": "data",
    "ebook": "ebooks",
    "video": "video",
    "audio": "audio",
    "archive": "archives",
    "cad": "cad",
    "font": "fonts",
    "subtitle": "subtitles",
    "model3d": "models",
    "geo": "geo",
}

CANCELLED = False


def log(event: dict) -> None:
    try:
        LOG_DIR.mkdir(parents=True, exist_ok=True)
        path = LOG_DIR / f"{time.strftime('%Y-%m-%d')}.jsonl"
        with path.open("a", encoding="utf-8") as fh:
            fh.write(json.dumps(event, ensure_ascii=False) + "\n")
    except OSError:
        pass


def emit(event: dict) -> None:
    log(event)
    sys.stdout.write(json.dumps(event, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def run_json(args: list[str], timeout: int = 30) -> dict | list | None:
    try:
        proc = subprocess.run(
            args,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if proc.returncode != 0:
        return None
    try:
        return json.loads(proc.stdout)
    except json.JSONDecodeError:
        return None


def load_catalog() -> dict:
    """Engine presets + formats, cached per engine version.

    The cache carries the engine version so an upgrade invalidates it.
    """
    version = run_json([ENGINE, "version"])
    version_text = (version.get("version") if isinstance(version, dict) else None) or ""
    if CACHE_FILE.exists():
        try:
            cached = json.loads(CACHE_FILE.read_text(encoding="utf-8"))
            if cached.get("version") == version_text and cached.get("presets") and cached.get("formats"):
                return cached
        except (OSError, json.JSONDecodeError):
            pass

    presets = run_json([ENGINE, "presets", "--json"]) or {}
    formats = run_json([ENGINE, "formats", "--json"]) or {}
    data = {
        "version": version_text,
        "presets": presets.get("presets", []) if isinstance(presets, dict) else [],
        "formats": formats.get("formats", []) if isinstance(formats, dict) else [],
    }
    try:
        CACHE_FILE.parent.mkdir(parents=True, exist_ok=True)
        CACHE_FILE.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
    except OSError:
        pass
    return data


def format_index(catalog: dict) -> dict[str, dict]:
    index: dict[str, dict] = {}
    for item in catalog.get("formats", []):
        for ext in item.get("extensions", []):
            index.setdefault(str(ext).lower(), item)
    return index


def format_targets(ext: str, cache: dict[str, set[str]]) -> set[str]:
    if ext in cache:
        return cache[ext]
    data = run_json([ENGINE, "formats", ext, "--json"])
    targets: set[str] = set()
    if isinstance(data, dict):
        targets = {str(t).lower() for t in data.get("targets", [])}
    cache[ext] = targets
    return targets


URL_RE = re.compile(r"https?://[^\s<>\"']+", re.IGNORECASE)


def first_url(path: Path) -> str:
    """The first http(s) link in a small text/shortcut file, or ""."""
    try:
        if not path.is_file() or path.stat().st_size > 256 * 1024:
            return ""
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""
    match = URL_RE.search(text)
    return match.group(0).rstrip(".,);]") if match else ""


def category_of(path: Path, index: dict[str, dict], targets_cache: dict[str, set[str]]) -> tuple[str, str]:
    """Return (category, source format id) for a path."""
    if path.is_dir():
        return "folder", "folder"
    ext = path.suffix.lower().lstrip(".")
    # A selected shortcut or text file whose body is a link is a download,
    # not a document: the mixed ring is the one that carries the download tool.
    if ext in {"url", "webloc", "desktop", "txt", "md"} and first_url(path):
        return "link", ext
    item = index.get(ext)
    if item:
        return str(item.get("category", "other")), str(item.get("id", ext))
    # Filee does not know every extension (e.g. .JPG on an odd name); fall
    # back to Python's MIME table so the donut still opens with mixed tools.
    mime, _ = mimetypes.guess_type(path.name)
    if mime:
        major = mime.split("/", 1)[0]
        if major == "image":
            return "image", ext
        if major == "video":
            return "video", ext
        if major == "audio":
            return "audio", ext
        if major == "text":
            return "text", ext
    return "other", ext


def human_size(size: int) -> str:
    units = ["Б", "КБ", "МБ", "ГБ"]
    value = float(size)
    for unit in units:
        if value < 1024 or unit == units[-1]:
            return f"{value:.0f} {unit}" if unit == "Б" else f"{value:.1f} {unit}"
        value /= 1024
    return f"{size} Б"


def hypr_json(*args: str) -> dict | None:
    data = run_json([HYPRCTL, *args, "-j"], timeout=5)
    return data if isinstance(data, dict) else None


def cursor_position() -> dict:
    """Cursor relative to the focused monitor."""
    try:
        out = subprocess.run(
            [HYPRCTL, "cursorpos"], capture_output=True, text=True, timeout=5, check=False
        ).stdout.strip()
        x_str, y_str = out.split(",", 1)
        cx, cy = int(x_str), int(y_str)
    except (OSError, ValueError):
        return {"x": 0, "y": 0}
    monitors = run_json([HYPRCTL, "monitors", "-j"], timeout=5)
    if isinstance(monitors, list):
        for monitor in monitors:
            if monitor.get("focused"):
                return {
                    "x": cx - int(monitor.get("x", 0)),
                    "y": cy - int(monitor.get("y", 0)),
                }
    return {"x": cx, "y": cy}


def focus_window() -> dict | None:
    data = hypr_json("activewindow")
    if not data:
        return None
    return {
        "class": data.get("class", ""),
        "title": data.get("title", ""),
        "address": data.get("address", ""),
    }


def write_context(path: Path, mode: str, files: list[str], url: str = "") -> dict:
    entries = []
    for raw in files:
        path_obj = Path(raw).expanduser().resolve()
        try:
            stat = path_obj.stat()
            size = int(stat.st_size)
            is_dir = path_obj.is_dir()
        except OSError:
            size = 0
            is_dir = False
        entries.append(
            {
                "path": str(path_obj),
                "name": path_obj.name or str(path_obj),
                "ext": "" if is_dir else path_obj.suffix.lower().lstrip("."),
                "dir": is_dir,
                "size": size,
            }
        )
    context = {
        "version": 1,
        "mode": mode,
        "files": entries,
        "focus": focus_window(),
        "cursor": cursor_position(),
        "created": int(time.time()),
    }
    if url:
        context["url"] = url
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(context, ensure_ascii=False, indent=2), encoding="utf-8")
    return context


def clipboard_text(mime: str = "") -> str:
    """Read the Wayland clipboard, optionally a specific MIME type."""
    args = [WLPASTE, "--no-newline"]
    if mime:
        args.extend(["--type", mime])
    try:
        proc = subprocess.run(
            args,
            capture_output=True,
            text=True,
            timeout=3,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return ""
    if proc.returncode != 0:
        return ""
    return proc.stdout or ""


def paths_from_uri_list(text: str) -> list[str]:
    """Local paths from a text/uri-list clipboard (Thunar's Ctrl+C)."""
    result: list[str] = []
    for raw in (text or "").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parsed = urllib.parse.urlparse(line)
        if parsed.scheme != "file":
            continue
        if parsed.netloc not in ("", "localhost"):
            continue
        path = Path(urllib.parse.unquote(parsed.path)).expanduser()
        if path.exists():
            result.append(str(path.resolve()))
    return result


def paths_from_plain(text: str) -> list[str]:
    """Existing local paths from plain-text clipboard lines."""
    result: list[str] = []
    for raw in (text or "").splitlines():
        line = raw.strip().strip('"').strip("'")
        if not line or line.startswith("#"):
            continue
        if line.startswith("file://"):
            parsed = urllib.parse.urlparse(line)
            if parsed.netloc not in ("", "localhost"):
                continue
            line = urllib.parse.unquote(parsed.path)
        path = Path(line).expanduser()
        if path.exists():
            result.append(str(path.resolve()))
    return result


def clipboard_paths() -> list[str]:
    return (
        paths_from_uri_list(clipboard_text("text/uri-list"))
        or paths_from_plain(clipboard_text())
    )


def url_in_text(text: str) -> str:
    match = URL_RE.search(text or "")
    return match.group(0).rstrip(".,);]") if match else ""


def quick_context(out: Path) -> int:
    """Build the context for the global hotkey.

    Wayland does not expose another application's file selection, so the
    hotkey works with what it can read: files copied in Thunar (Ctrl+C), a
    URL in the clipboard, or the most recent Thunar selection if it is still
    fresh.  The mouse path through Thunar keeps using %F and needs none of
    this.
    """
    paths = clipboard_paths()
    if paths:
        write_context(out, "quick", paths)
        return 0
    url = url_in_text(clipboard_text())
    if url:
        write_context(out, "quick", [], url=url)
        return 0

    try:
        context = json.loads(out.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        context = {}
    try:
        age = time.time() - float(context.get("created") or 0)
    except (TypeError, ValueError):
        age = float("inf")
    files = context.get("files") or []
    existing = [
        Path(str(entry["path"]))
        for entry in files
        if entry.get("path")
    ]
    valid = bool(context.get("url")) or (
        bool(existing) and all(path.exists() for path in existing)
    )
    if 0 <= age <= 1800 and valid:
        return 0

    print(
        "Нет файлов в буфере обмена и нет свежего выбора. "
        "Выделите файлы в Thunar и нажмите Ctrl+C, скопируйте ссылку "
        "или откройте меню правой кнопкой мыши.",
        file=sys.stderr,
    )
    return 1


def resolve_group(group_id: str, presets: dict[str, dict], allowed) -> list[dict]:
    items = []
    for preset_id in PROFILES.get("groups", {}).get(group_id, []):
        preset = presets.get(preset_id)
        if not preset:
            continue
        if not allowed(preset):
            continue
        items.append(item_for(preset))
    return items


def item_for(preset: dict) -> dict:
    preset_id = str(preset.get("id", ""))
    target = str(preset.get("target", ""))
    label = PROFILES.get("labels", {}).get(preset_id) or str(preset.get("name", preset_id))
    caption = target if target and target not in ("*", "group", "folder") else ""
    return {
        "id": preset_id,
        "label": label,
        "caption": caption,
        "kind": "preset",
        "target": target,
    }


def build_items(face: list[str], presets: dict[str, dict], allowed) -> list[dict]:
    result: list[dict] = []
    seen: set[str] = set()
    for item_id in face:
        if item_id in seen:
            continue
        seen.add(item_id)
        if item_id == "__download":
            result.append(
                {
                    "id": "__download",
                    "label": PROFILES["labels"].get("__download", "Скачать видео"),
                    "caption": "yt-dlp",
                    "kind": "download",
                }
            )
            continue
        if item_id in PROFILES.get("groups", {}):
            children = resolve_group(item_id, presets, allowed)
            if not children:
                continue
            result.append(
                {
                    "id": item_id,
                    "label": PROFILES.get("group_labels", {}).get(item_id, item_id),
                    "caption": "",
                    "kind": "group",
                    "children": children,
                }
            )
            continue
        preset = presets.get(item_id)
        if not preset:
            # Interactive Filee tools (crop, annotate, clip, ...) have no
            # command-line equivalent; they are simply not shown.
            continue
        if not allowed(preset):
            continue
        result.append(item_for(preset))
    return result


def query(context_path: Path) -> int:
    try:
        context = json.loads(context_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        print(json.dumps({"error": f"Не удалось прочитать контекст: {exc}"}, ensure_ascii=False))
        return 1

    catalog = load_catalog()
    presets = {str(p.get("id")): p for p in catalog.get("presets", []) if p.get("id")}
    index = format_index(catalog)
    files = context.get("files", [])
    context_url = str(context.get("url") or "").strip()
    targets_cache: dict[str, set[str]] = {}

    categories: set[str] = set()
    source_ids: set[str] = set()
    targets: set[str] | None = None
    dirs = 0
    total_size = 0
    for entry in files:
        path = Path(entry.get("path", ""))
        category, source_id = category_of(path, index, targets_cache)
        if category == "folder":
            dirs += 1
            continue
        categories.add(category)
        source_ids.add(source_id)
        total_size += int(entry.get("size", 0))
        ext = path.suffix.lower().lstrip(".")
        file_targets = format_targets(ext, targets_cache) if ext else set()
        targets = file_targets if targets is None else (targets & file_targets)

    if context_url and not files:
        profile_id = "link"
    elif not files or (dirs and dirs == len(files)):
        profile_id = "folders"
    elif not categories:
        profile_id = "mixed"
    elif len(categories) == 1 and not dirs:
        profile_id = CATEGORY_PROFILE.get(next(iter(categories)), "mixed")
    else:
        profile_id = "mixed"

    profile = PROFILES["profiles"].get(profile_id, PROFILES["profiles"]["mixed"])
    target_set = targets or set()

    def allowed(preset: dict) -> bool:
        preset_id = str(preset.get("id", ""))
        target = str(preset.get("target", ""))
        if preset_id in ALWAYS or preset_id in MODIFY_OK:
            return True
        if target in ("", "*", "group"):
            return True
        if target == "folder":
            return dirs > 0
        if target in target_set:
            return True
        if target in source_ids:
            return True
        return False

    front = build_items(profile.get("front", []), presets, allowed)
    back = build_items(profile.get("back", []), presets, allowed)
    if not front and back:
        front, back = back, []

    count = len(files)
    nouns = ("файл", "файла", "файлов")
    if count % 10 == 1 and count % 100 != 11:
        noun = nouns[0]
    elif 2 <= count % 10 <= 4 and not 12 <= count % 100 <= 14:
        noun = nouns[1]
    else:
        noun = nouns[2]
    if profile_id == "link":
        host = urllib.parse.urlparse(context_url).netloc
        summary = "Ссылка" + (f" · {host}" if host else "")
    else:
        summary = f"{count} {noun}"
        if total_size:
            summary += f" · {human_size(total_size)}"
        if dirs:
            summary += f" · папок: {dirs}"

    result = {
        "profile": profile_id,
        "title": profile.get("label", "Orbis"),
        "summary": summary,
        "front": front,
        "back": back,
        "context": context,
        "error": "",
    }
    print(json.dumps(result, ensure_ascii=False))
    return 0


def kill_group(proc: subprocess.Popen) -> None:
    try:
        os.killpg(os.getpgid(proc.pid), signal.SIGTERM)
    except OSError:
        try:
            proc.terminate()
        except OSError:
            pass


def snapshot_dirs(paths: list[str]) -> dict[Path, set[str]]:
    """Directory entries before a job, used to clean up interrupted outputs."""
    snap: dict[Path, set[str]] = {}
    for raw in paths:
        path = Path(raw)
        candidates = [path if path.is_dir() else path.parent]
        if path.is_dir():
            candidates.append(path.parent)
        for folder in candidates:
            if folder in snap:
                continue
            try:
                snap[folder] = {entry.name for entry in folder.iterdir()}
            except OSError:
                continue
    return snap


def cleanup_partial_outputs(
    paths: list[str],
    before: dict[Path, set[str]],
    started: float,
    finished: set[str],
) -> list[str]:
    """Remove regular files the interrupted job had begun writing.

    Filee writes straight to the output name, so a cancelled conversion keeps
    a truncated file that looks finished.  Only files that (a) appeared after
    the job started, (b) sit next to a selected source file and (c) start with
    that source's stem are touched.  Originals and previously existing files
    are never candidates.
    """
    sources = [Path(raw) for raw in paths if Path(raw).is_file()]
    folders = [Path(raw) for raw in paths if Path(raw).is_dir()]
    kept = {os.path.abspath(item) for item in finished}
    removed: list[str] = []
    for folder, names in before.items():
        stems = [
            source.stem.casefold()
            for source in sources
            if source.parent == folder and source.stem
        ]
        for source in folders:
            # A selected folder is converted file by file inside itself.
            if source == folder:
                for name in names:
                    original = folder / name
                    try:
                        if original.is_file() and original.stem:
                            stems.append(original.stem.casefold())
                    except OSError:
                        continue
            # A folder converted as a whole (zip, ISO, …) writes next to it.
            elif source.parent == folder and source.name:
                stems.append(source.name.casefold())
        if not stems:
            continue
        try:
            entries = list(folder.iterdir())
        except OSError:
            continue
        for entry in entries:
            if entry.name in names:
                continue
            absolute = os.path.abspath(entry)
            if absolute in kept:
                continue
            try:
                if entry.is_symlink() or not entry.is_file():
                    continue
                stat = entry.stat()
            except OSError:
                continue
            if stat.st_mtime < started - 2:
                continue
            name = entry.name.casefold()
            if not any(name.startswith(stem) for stem in stems):
                continue
            try:
                entry.unlink()
            except OSError:
                continue
            removed.append(str(entry))
    return removed


def run_preset(context_path: Path, preset_id: str) -> int:
    global CANCELLED
    try:
        context = json.loads(context_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        emit({"event": "error", "message": f"Не удалось прочитать контекст: {exc}"})
        return 1

    paths = [entry.get("path") for entry in context.get("files", []) if entry.get("path")]
    if not paths:
        emit({"event": "error", "message": "Нет выбранных файлов"})
        return 1

    # Filee writes the finished report to stdout and progress/file events to
    # stderr (both only with --json).  Read the two pipes separately.
    command = [ENGINE, "convert", *paths, "--preset", preset_id, "--json"]
    emit({"event": "start", "preset": preset_id, "files": paths, "command": command})

    started = time.time()
    before = snapshot_dirs(paths)

    try:
        proc = subprocess.Popen(
            command,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            bufsize=1,
            start_new_session=True,
        )
    except OSError as exc:
        emit({"event": "error", "message": f"Движок конвертации не запустился: {exc}"})
        return 1

    def cancel(_signum, _frame):
        global CANCELLED
        CANCELLED = True
        kill_group(proc)

    old_int = signal.signal(signal.SIGINT, cancel)
    old_term = signal.signal(signal.SIGTERM, cancel)

    failures: list[str] = []
    outputs: list[str] = []
    stdout_chunks: list[str] = []

    def note_outputs(data: dict) -> None:
        for item in data.get("files", []):
            state = str(item.get("state", ""))
            if state == "done":
                outputs.extend(str(x) for x in item.get("outputs", []) if x)
            elif state == "failed":
                failures.append(str(item.get("source", "")) + ": " + str(item.get("error", "ошибка")))

    def handle_event(data: dict) -> None:
        event = data.get("event")
        if event == "progress":
            fraction = data.get("fraction")
            try:
                fraction = float(fraction) if fraction is not None else 0.0
            except (TypeError, ValueError):
                fraction = 0.0
            emit(
                {
                    "event": "progress",
                    "source": data.get("source", ""),
                    "fraction": max(0.0, min(1.0, fraction)),
                }
            )
        elif event == "file":
            state = str(data.get("state", ""))
            if state == "done":
                outputs.extend(str(x) for x in data.get("outputs", []) if x)
            elif state == "failed":
                failures.append(str(data.get("source", "")) + ": " + str(data.get("error", "ошибка")))
            emit(
                {
                    "event": "file",
                    "source": data.get("source", ""),
                    "state": state,
                    "outputs": data.get("outputs", []),
                    "error": data.get("error", ""),
                }
            )
        else:
            emit(data)

    def pump_stderr() -> None:
        assert proc.stderr is not None
        for raw in proc.stderr:
            line = raw.strip()
            if not line:
                continue
            if line.startswith("{"):
                try:
                    data = json.loads(line)
                except json.JSONDecodeError:
                    emit({"event": "output", "line": line})
                    continue
                if isinstance(data, dict):
                    handle_event(data)
                continue
            emit({"event": "output", "line": line})

    def pump_stdout() -> None:
        assert proc.stdout is not None
        stdout_chunks.extend(proc.stdout)

    readers = [threading.Thread(target=pump_stdout, daemon=True),
               threading.Thread(target=pump_stderr, daemon=True)]
    for reader in readers:
        reader.start()

    try:
        proc.wait()
        for reader in readers:
            reader.join(timeout=5)
    finally:
        if proc.poll() is None:
            kill_group(proc)
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                pass
        signal.signal(signal.SIGINT, old_int)
        signal.signal(signal.SIGTERM, old_term)

    if CANCELLED:
        removed = cleanup_partial_outputs(paths, before, started, set(outputs))
        if removed:
            log({"event": "cleanup", "removed": removed})
        emit({"event": "cancelled", "outputs": outputs, "removed": removed})
        return 130

    final: dict | None = None
    raw = "".join(stdout_chunks).strip()
    if raw:
        try:
            parsed = json.loads(raw)
            if isinstance(parsed, dict):
                final = parsed
                note_outputs(parsed)
        except json.JSONDecodeError:
            start, end = raw.find("{"), raw.rfind("}")
            if start >= 0 and end > start:
                try:
                    parsed = json.loads(raw[start:end + 1])
                    if isinstance(parsed, dict):
                        final = parsed
                        note_outputs(parsed)
                except json.JSONDecodeError:
                    pass

    if final is None:
        emit(
            {
                "event": "error",
                "message": "Движок завершился без итогового отчёта",
                "code": proc.returncode,
                "outputs": outputs,
                "failures": failures,
            }
        )
        return 1
    emit(
        {
            "event": "done",
            "preset": preset_id,
            "converted": int(final.get("converted", 0) or 0),
            "failed": int(final.get("failed", 0) or 0),
            "skipped": int(final.get("skipped", 0) or 0),
            "outputs": sorted(set(outputs)),
            "failures": failures,
            "code": proc.returncode,
        }
    )
    return 0 if int(final.get("failed", 0) or 0) == 0 else 1


def resolve_download_url(context_path: Path | None) -> str:
    """Context URL, else a link inside the selection, else the clipboard."""
    if context_path is not None:
        try:
            context = json.loads(context_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            context = {}
        direct = str(context.get("url") or "").strip()
        if direct:
            return direct
        for entry in context.get("files", []):
            raw = entry.get("path")
            if raw:
                found = first_url(Path(raw))
                if found:
                    return found
    try:
        proc = subprocess.run(
            [WLPASTE, "--no-newline"],
            capture_output=True,
            text=True,
            timeout=3,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return ""
    match = URL_RE.search(proc.stdout or "")
    return match.group(0).rstrip(".,);]") if match else ""


def download(url: str, target_dir: Path, context_path: Path | None = None) -> int:
    global CANCELLED
    url = (url or resolve_download_url(context_path)).strip()
    if not url:
        emit(
            {
                "event": "error",
                "message": "Нет ссылки: скопируйте URL в буфер обмена или выберите .url/.txt файл",
            }
        )
        return 1
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        emit({"event": "error", "message": "Нужна ссылка http(s) на видео"})
        return 1
    emit({"event": "url", "url": url})

    target_dir = target_dir.expanduser()
    try:
        target_dir.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        emit({"event": "error", "message": f"Не удалось создать папку: {exc}"})
        return 1
    temp_dir = Path(tempfile.mkdtemp(prefix="orbis-hub-", dir=str(target_dir)))
    command = [
        YTDLP,
        "--newline",
        "--no-playlist",
        "--no-overwrites",
        "-f",
        "bestvideo*+bestaudio/best",
        "--merge-output-format",
        "mp4",
        "-P",
        f"home:{target_dir}",
        "-P",
        f"temp:{temp_dir}",
        "--print",
        "after_move:filepath",
        url,
    ]
    emit({"event": "start", "url": url, "dir": str(target_dir)})
    try:
        proc = subprocess.Popen(
            command,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
            start_new_session=True,
        )
    except OSError as exc:
        shutil.rmtree(temp_dir, ignore_errors=True)
        emit({"event": "error", "message": f"yt-dlp не запустился: {exc}"})
        return 1

    def cancel(_signum, _frame):
        global CANCELLED
        CANCELLED = True
        kill_group(proc)

    old_int = signal.signal(signal.SIGINT, cancel)
    old_term = signal.signal(signal.SIGTERM, cancel)
    outputs: list[str] = []
    try:
        assert proc.stdout is not None
        for line in proc.stdout:
            line = line.rstrip("\n")
            if not line:
                continue
            if line.startswith("/") and os.path.exists(line):
                outputs.append(line)
                continue
            if line.startswith("[download]") and "%" in line:
                try:
                    part = line.split("%", 1)[0].rsplit(None, 1)[-1]
                    fraction = float(part) / 100.0
                    emit({"event": "progress", "fraction": max(0.0, min(1.0, fraction))})
                except (ValueError, IndexError):
                    pass
                continue
            if line.startswith("[") or "Destination" in line or "Merging" in line:
                emit({"event": "output", "line": line})
                continue
            emit({"event": "output", "line": line})
    finally:
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            kill_group(proc)
            proc.wait(timeout=5)
        signal.signal(signal.SIGINT, old_int)
        signal.signal(signal.SIGTERM, old_term)
        shutil.rmtree(temp_dir, ignore_errors=True)

    if CANCELLED:
        emit({"event": "cancelled", "outputs": outputs})
        return 130
    if proc.returncode != 0:
        emit(
            {
                "event": "error",
                "message": "yt-dlp завершился с ошибкой",
                "code": proc.returncode,
                "outputs": outputs,
            }
        )
        return 1
    emit({"event": "done", "outputs": sorted(set(outputs)), "failures": []})
    return 0


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(prog="orbis-hub")
    sub = parser.add_subparsers(dest="command", required=True)

    p_context = sub.add_parser("context")
    p_context.add_argument("--out", required=True)
    p_context.add_argument("--mode", choices=("files", "system"), default="files")
    p_context.add_argument("paths", nargs="*")

    p_quick = sub.add_parser("quick")
    p_quick.add_argument("--out", required=True)

    p_query = sub.add_parser("query")
    p_query.add_argument("--context", required=True)

    p_run = sub.add_parser("run")
    p_run.add_argument("--context", required=True)
    p_run.add_argument("--preset", required=True)

    p_download = sub.add_parser("download")
    p_download.add_argument("--url", default="")
    p_download.add_argument("--context", default="")
    p_download.add_argument(
        "--dir",
        default=os.environ.get("ORBIS_DOWNLOAD_DIR", str(Path.home() / "Downloads")),
    )

    p_catalog = sub.add_parser("catalog")
    p_catalog.add_argument("--out", default="")

    args = parser.parse_args(argv)
    if args.command == "context":
        write_context(Path(args.out), args.mode, args.paths)
        return 0
    if args.command == "quick":
        return quick_context(Path(args.out))
    if args.command == "query":
        return query(Path(args.context))
    if args.command == "run":
        return run_preset(Path(args.context), args.preset)
    if args.command == "download":
        return download(
            args.url,
            Path(args.dir),
            Path(args.context) if args.context else None,
        )
    if args.command == "catalog":
        data = load_catalog()
        if args.out:
            Path(args.out).write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
        else:
            print(json.dumps(data, ensure_ascii=False))
        return 0
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
