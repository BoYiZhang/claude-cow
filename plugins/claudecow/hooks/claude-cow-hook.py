#!/usr/bin/python3
"""ClaudeCow session hook.

Reads a Claude Code hook payload from stdin, resolves the owning claude
process and iTerm session, then atomically drops a JSON event into the spool
directory consumed by the ClaudeCow app.

Hard rules:
  * never write to stdout (SessionStart stdout is injected into the model)
  * always exit 0, whatever happens
  * do not read transcripts, run git, or touch the network
  * diagnostics go to <app support>/logs/hook.log only
"""

import json
import os
import sys
import time

HOOK_VERSION = "1.0.0"
SCHEMA_VERSION = 1
MAX_PARENT_HOPS = 6
PS_PATH = "/bin/ps"

EVENT_NAMES = {
    "SessionStart": ("session_start", "session-start"),
    "SessionEnd": ("session_end", "session-end"),
}


def app_support_dir():
    override = os.environ.get("CLAUDECOW_APP_SUPPORT_DIR")
    if override:
        return os.path.expanduser(override)
    return os.path.join(
        os.path.expanduser("~"), "Library", "Application Support", "ClaudeCow"
    )


def log_diagnostic(message):
    """Append a single line to logs/hook.log. Never raises."""
    try:
        log_dir = os.path.join(app_support_dir(), "logs")
        os.makedirs(log_dir, mode=0o700, exist_ok=True)
        stamp = time.strftime("%Y-%m-%dT%H:%M:%S")
        with open(os.path.join(log_dir, "hook.log"), "a", encoding="utf-8") as handle:
            handle.write("%s pid=%d %s\n" % (stamp, os.getpid(), message[:2000]))
    except Exception:
        pass


def parse_ps_line(raw):
    """Parse `ps -o ppid=,tty=,comm=` output into (ppid, tty, comm)."""
    line = raw.strip()
    if not line:
        return None
    parts = line.split(None, 2)
    if len(parts) < 3:
        return None
    ppid_text, tty, comm = parts
    try:
        ppid = int(ppid_text)
    except ValueError:
        ppid = None
    return ppid, tty, comm


def normalize_tty(tty):
    """Map a ps tty field to /dev/<tty>, or None when absent/unknown."""
    value = (tty or "").strip()
    if not value or value in ("?", "??", "-"):
        return None
    if value.startswith("/dev/"):
        return value
    return "/dev/" + value


def run_ps(pid):
    """Run `ps -o ppid=,tty=,comm= -p <pid>` and return decoded stdout.

    Implemented with os.posix_spawn so the hook does not pay the extra
    subprocess module import at every SessionStart/SessionEnd.
    """
    read_fd, write_fd = os.pipe()
    argv = ["ps", "-o", "ppid=,tty=,comm=", "-p", str(pid)]
    try:
        devnull_fd = os.open(os.devnull, os.O_WRONLY)
    except OSError:
        devnull_fd = None
    file_actions = [
        (os.POSIX_SPAWN_DUP2, write_fd, 1),
        (os.POSIX_SPAWN_CLOSE, read_fd),
        (os.POSIX_SPAWN_CLOSE, write_fd),
    ]
    if devnull_fd is not None:
        file_actions.append((os.POSIX_SPAWN_DUP2, devnull_fd, 2))
        file_actions.append((os.POSIX_SPAWN_CLOSE, devnull_fd))
    try:
        child_pid = os.posix_spawn(
            PS_PATH,
            argv,
            os.environ,
            file_actions=file_actions,
        )
    except OSError:
        os.close(read_fd)
        os.close(write_fd)
        if devnull_fd is not None:
            os.close(devnull_fd)
        return None
    if devnull_fd is not None:
        os.close(devnull_fd)
    os.close(write_fd)
    chunks = []
    try:
        while True:
            chunk = os.read(read_fd, 65536)
            if not chunk:
                break
            chunks.append(chunk)
    finally:
        os.close(read_fd)
    try:
        os.waitpid(child_pid, 0)
    except OSError:
        pass
    return b"".join(chunks).decode("utf-8", "replace")


def lookup_process(pid):
    output = run_ps(pid)
    if output is None:
        return None
    return parse_ps_line(output)


def resolve_process_chain():
    """Walk up to MAX_PARENT_HOPS parents looking for the claude process.

    Returns (tty, claude_pid). tty falls back to the last valid tty seen on
    the way up when the claude process itself reports `??`.
    """
    initial_ppid = os.getppid()
    pid = initial_ppid
    fallback_tty = None
    visited = set()
    for _ in range(MAX_PARENT_HOPS):
        if pid is None or pid <= 1 or pid in visited:
            break
        visited.add(pid)
        info = lookup_process(pid)
        if info is None:
            break
        parent_pid, tty, comm = info
        tty_value = normalize_tty(tty)
        if tty_value:
            fallback_tty = tty_value
        lowered = comm.lower()
        if "claude" in lowered or "/versions/" in comm:
            return (tty_value or fallback_tty), pid
        pid = parent_pid
    return fallback_tty, None


def split_session_id(raw):
    """iTerm session ids look like `w2t0p0:<UUID>`; return (raw, uuid)."""
    if not raw:
        return None, None
    _, sep, suffix = raw.partition(":")
    if sep and suffix:
        return raw, suffix
    return raw, raw


def safe_component(value, fallback):
    cleaned = "".join(
        ch for ch in (value or "") if ch.isalnum() or ch in ("-", "_", ".")
    )
    return cleaned or fallback


def collect_environment():
    iterm_raw = os.environ.get("ITERM_SESSION_ID") or None
    term_session_raw = os.environ.get("TERM_SESSION_ID") or None
    # TERM_SESSION_ID is the legacy iTerm2 alias; use it as a fallback only.
    iterm_session_id, iterm_uuid = split_session_id(iterm_raw)
    if iterm_session_id is None:
        iterm_session_id, iterm_uuid = split_session_id(term_session_raw)
    return {
        "itermSessionId": iterm_session_id,
        "itermUUID": iterm_uuid,
        "termProgram": os.environ.get("TERM_PROGRAM") or None,
    }


def resolve_model():
    """Return the model name inherited from the Claude Code process, or None."""
    for key in ("ANTHROPIC_MODEL", "CLAUDE_CODE_MODEL"):
        value = os.environ.get(key)
        if value and value.strip():
            return value
    return None


def build_event(payload):
    event_name = payload.get("hook_event_name")
    mapping = EVENT_NAMES.get(event_name)
    if mapping is None:
        return None
    event, tag = mapping

    tty, claude_pid = resolve_process_chain()
    environment = collect_environment()
    event_at_ms = time.time_ns() // 1_000_000

    return {
        "tag": tag,
        "payload": {
            "schema": SCHEMA_VERSION,
            "event": event,
            "eventAtMs": event_at_ms,
            "sessionId": payload.get("session_id"),
            "transcriptPath": payload.get("transcript_path"),
            "cwd": payload.get("cwd"),
            "model": resolve_model(),
            "source": payload.get("source"),
            "reason": payload.get("reason"),
            "termProgram": environment["termProgram"],
            "itermSessionId": environment["itermSessionId"],
            "itermUUID": environment["itermUUID"],
            "tty": tty,
            "claudePID": claude_pid,
            "ppid": os.getppid(),
        },
    }


def write_spool_event(event):
    """Write the event atomically to the spool directory. Returns the path."""
    spool_dir = os.path.join(app_support_dir(), "spool")
    os.makedirs(spool_dir, mode=0o700, exist_ok=True)
    try:
        os.chmod(spool_dir, 0o700)
    except OSError:
        pass

    payload = event["payload"]
    event_at_ms = payload["eventAtMs"]
    session_id = safe_component(payload.get("sessionId"), "unknown")
    pid = payload.get("claudePID") or os.getpid()
    suffix = os.urandom(4).hex()
    final_name = "%d-%s-%s-%d-%s.json" % (
        event_at_ms,
        event["tag"],
        session_id,
        pid,
        suffix,
    )
    final_path = os.path.join(spool_dir, final_name)
    temp_path = final_path + ".tmp"

    data = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode(
        "utf-8"
    )
    descriptor = os.open(temp_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        os.write(descriptor, data)
    finally:
        os.close(descriptor)
    try:
        os.chmod(temp_path, 0o600)
    except OSError:
        pass
    os.replace(temp_path, final_path)
    return final_path


def run():
    raw = sys.stdin.read()
    if not raw.strip():
        return
    payload = json.loads(raw)
    if not isinstance(payload, dict):
        raise ValueError("hook payload is not a JSON object")
    event = build_event(payload)
    if event is None:
        return
    write_spool_event(event)


def main():
    try:
        run()
    except Exception as exc:  # noqa: BLE001 - hooks must never fail loudly
        log_diagnostic("hook error: %s: %s" % (type(exc).__name__, exc))
    return 0


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass
    sys.exit(0)
