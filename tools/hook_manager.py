#!/usr/bin/env python3
"""Idempotent installer for the ClaudeCow SessionStart/SessionEnd hooks.

Merges a fixed hook entry into the Claude Code settings.json without touching
any other hooks. Safe to run repeatedly, from the app or from a shell.

    python3 tools/hook_manager.py install [--dry-run]
    python3 tools/hook_manager.py uninstall [--dry-run]
    python3 tools/hook_manager.py status

Config location: $CLAUDE_CONFIG_DIR, falling back to ~/.claude. Symlinked
directories (and a symlinked settings.json) are written through, not replaced.
"""

import argparse
import contextlib
import fcntl
import json
import os
import re
import shutil
import stat
import sys
import tempfile
import time

HOOK_MARKER = "claude-cow-hook.py"
HOOK_COMMAND = '/usr/bin/python3 "$HOME/.claude/hooks/claude-cow-hook.py"'
HOOK_ENTRY = {"type": "command", "command": HOOK_COMMAND, "timeout": 5}
EVENTS = ("SessionStart", "SessionEnd")

STATE_DIR_NAME = ".claudecow"
BACKUP_DIR_NAME = "backups"
LOCK_FILE_NAME = "install.lock"
BACKUP_FILE_PREFIX = "settings-"

VERSION_PATTERN = re.compile(
    r"""^HOOK_VERSION\s*=\s*["']([^"']+)["']""", re.MULTILINE
)


class HookManagerError(Exception):
    """Raised for unreadable or structurally invalid settings files."""


# ---------------------------------------------------------------------------
# Paths


def config_dir():
    override = os.environ.get("CLAUDE_CONFIG_DIR")
    if override:
        return os.path.abspath(os.path.expanduser(override))
    return os.path.join(os.path.expanduser("~"), ".claude")


def resolve_paths():
    """Return (config_dir, settings_path) with symlinks resolved for writing.

    When ~/.claude is a symlink the real target directory is used for both the
    settings file and the .claudecow state/backup directory, so writes go
    through the link instead of replacing it.
    """
    logical = config_dir()
    settings = os.path.join(logical, "settings.json")
    if os.path.exists(settings):
        settings = os.path.realpath(settings)
    elif os.path.islink(logical):
        settings = os.path.join(os.path.realpath(logical), "settings.json")
    return os.path.dirname(settings), settings


def hook_script_path(cfg):
    return os.path.join(cfg, "hooks", HOOK_MARKER)


# ---------------------------------------------------------------------------
# File IO


def load_settings(path):
    """Return (data, existed). JSON failures raise HookManagerError."""
    if not os.path.exists(path):
        return {}, False
    with open(path, "r", encoding="utf-8") as handle:
        text = handle.read()
    try:
        data = json.loads(text)
    except json.JSONDecodeError as exc:
        raise HookManagerError("cannot parse %s: %s" % (path, exc))
    if not isinstance(data, dict):
        raise HookManagerError("%s does not contain a JSON object" % path)
    return data, True


def canonical_json(data):
    return json.dumps(data, sort_keys=True, separators=(",", ":"))


def backup_settings(settings_path):
    """Copy the current settings file next to it. Returns the backup path."""
    cfg = os.path.dirname(settings_path)
    backup_dir = os.path.join(cfg, STATE_DIR_NAME, BACKUP_DIR_NAME)
    os.makedirs(backup_dir, mode=0o700, exist_ok=True)
    try:
        os.chmod(backup_dir, 0o700)
    except OSError:
        pass

    stamp = time.strftime("%Y%m%d-%H%M%S")
    candidate = os.path.join(
        backup_dir, "%s%s.json" % (BACKUP_FILE_PREFIX, stamp)
    )
    counter = 1
    while os.path.exists(candidate):
        candidate = os.path.join(
            backup_dir, "%s%s-%d.json" % (BACKUP_FILE_PREFIX, stamp, counter)
        )
        counter += 1

    shutil.copyfile(settings_path, candidate)
    try:
        os.chmod(candidate, 0o600)
    except OSError:
        pass
    return candidate


def write_settings(settings_path, data):
    """Atomically replace settings.json, preserving the original file mode."""
    directory = os.path.dirname(settings_path)
    os.makedirs(directory, exist_ok=True)
    try:
        mode = stat.S_IMODE(os.stat(settings_path).st_mode)
    except FileNotFoundError:
        mode = 0o600

    text = json.dumps(data, indent=2, ensure_ascii=False) + "\n"
    descriptor, temp_path = tempfile.mkstemp(
        prefix=".settings-", suffix=".tmp", dir=directory
    )
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(temp_path, mode)
        os.replace(temp_path, settings_path)
    except BaseException:
        try:
            os.unlink(temp_path)
        except OSError:
            pass
        raise


@contextlib.contextmanager
def install_lock(cfg):
    state_dir = os.path.join(cfg, STATE_DIR_NAME)
    os.makedirs(state_dir, mode=0o700, exist_ok=True)
    try:
        os.chmod(state_dir, 0o700)
    except OSError:
        pass
    lock_path = os.path.join(state_dir, LOCK_FILE_NAME)
    handle = open(lock_path, "a+", encoding="utf-8")
    try:
        fcntl.flock(handle.fileno(), fcntl.LOCK_EX)
        yield
    finally:
        try:
            fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
        finally:
            handle.close()


# ---------------------------------------------------------------------------
# Merge logic


def _is_our_hook(entry):
    return (
        isinstance(entry, dict)
        and isinstance(entry.get("command"), str)
        and HOOK_MARKER in entry["command"]
    )


def _hooks_mapping(data, create=False):
    hooks = data.get("hooks")
    if hooks is None:
        if not create:
            return None
        hooks = {}
        data["hooks"] = hooks
    if not isinstance(hooks, dict):
        raise HookManagerError('"hooks" is not a JSON object')
    return hooks


def _group_entries(group, event):
    entries = group.get("hooks")
    if entries is None:
        return []
    if not isinstance(entries, list):
        raise HookManagerError(
            '"hooks.%s" contains a group whose "hooks" is not an array' % event
        )
    return entries


def merge_install(data):
    """Add or refresh our hook entry for both events.

    Returns (changed, actions) where actions is a list of (event, action) with
    action in {appended, updated, unchanged}.
    """
    changed = False
    actions = []
    hooks = _hooks_mapping(data, create=True)

    for event in EVENTS:
        groups = hooks.get(event)
        if groups is None:
            groups = []
            hooks[event] = groups
        if not isinstance(groups, list):
            raise HookManagerError('"hooks.%s" is not an array' % event)

        found = False
        event_changed = False
        for group in groups:
            if not isinstance(group, dict):
                continue
            entries = _group_entries(group, event)
            marker_indices = [
                index for index, entry in enumerate(entries) if _is_our_hook(entry)
            ]
            if not marker_indices:
                continue
            found = True
            if (
                len(marker_indices) == 1
                and entries[marker_indices[0]] == HOOK_ENTRY
            ):
                continue
            first = marker_indices[0]
            rebuilt = []
            for index, entry in enumerate(entries):
                if index == first:
                    rebuilt.append(dict(HOOK_ENTRY))
                elif _is_our_hook(entry):
                    continue
                else:
                    rebuilt.append(entry)
            group["hooks"] = rebuilt
            event_changed = True

        if not found:
            groups.append({"matcher": "*", "hooks": [dict(HOOK_ENTRY)]})
            actions.append((event, "appended"))
            event_changed = True
        elif event_changed:
            actions.append((event, "updated"))
        else:
            actions.append((event, "unchanged"))
        changed = changed or event_changed

    return changed, actions


def merge_uninstall(data):
    """Remove only entries carrying our marker.

    Returns (changed, actions) where action is in {removed, unchanged, absent}.
    """
    changed = False
    actions = []
    hooks = data.get("hooks")
    if hooks is None:
        return False, [(event, "absent") for event in EVENTS]
    if not isinstance(hooks, dict):
        raise HookManagerError('"hooks" is not a JSON object')

    for event in EVENTS:
        groups = hooks.get(event)
        if groups is None:
            actions.append((event, "absent"))
            continue
        if not isinstance(groups, list):
            raise HookManagerError('"hooks.%s" is not an array' % event)

        event_changed = False
        retained_groups = []
        for group in groups:
            if not isinstance(group, dict):
                retained_groups.append(group)
                continue
            entries = _group_entries(group, event)
            filtered = [entry for entry in entries if not _is_our_hook(entry)]
            if len(filtered) == len(entries):
                retained_groups.append(group)
                continue
            event_changed = True
            if filtered:
                group["hooks"] = filtered
                retained_groups.append(group)
            # else: the whole group was ours, drop it
        if event_changed:
            changed = True
            if retained_groups:
                hooks[event] = retained_groups
            else:
                hooks.pop(event, None)
            actions.append((event, "removed"))
        else:
            actions.append((event, "unchanged"))

    if changed and not hooks:
        data.pop("hooks", None)
    return changed, actions


# ---------------------------------------------------------------------------
# Commands


def _print_actions(actions):
    for event, action in actions:
        print("%s: %s" % (event, action))


def _install_guard(cfg, dry_run):
    """Dry runs are strictly read-only, so they skip the lock file."""
    if dry_run:
        return contextlib.nullcontext()
    return install_lock(cfg)


def apply_install(dry_run):
    cfg, settings_path = resolve_paths()
    with _install_guard(cfg, dry_run):
        data, existed = load_settings(settings_path)
        before = canonical_json(data)
        _, actions = merge_install(data)
        changed = canonical_json(data) != before

        if not changed:
            print("no changes: hooks already installed in %s" % settings_path)
            return 0

        if dry_run:
            print("dry-run: no files written")
            print("would update: %s" % settings_path)
            if existed:
                print("would back up: %s" % settings_path)
            _print_actions(actions)
            return 0

        backup_path = backup_settings(settings_path) if existed else None
        write_settings(settings_path, data)
        if backup_path:
            print("backup: %s" % backup_path)
        print("updated: %s" % settings_path)
        _print_actions(actions)
        return 0


def apply_uninstall(dry_run):
    cfg, settings_path = resolve_paths()
    with _install_guard(cfg, dry_run):
        data, existed = load_settings(settings_path)
        if not existed:
            print("no changes: %s does not exist" % settings_path)
            return 0
        before = canonical_json(data)
        _, actions = merge_uninstall(data)
        changed = canonical_json(data) != before

        if not changed:
            print("no changes: hooks not installed in %s" % settings_path)
            return 0

        if dry_run:
            print("dry-run: no files written")
            print("would update: %s" % settings_path)
            print("would back up: %s" % settings_path)
            _print_actions(actions)
            return 0

        backup_path = backup_settings(settings_path)
        write_settings(settings_path, data)
        print("backup: %s" % backup_path)
        print("updated: %s" % settings_path)
        _print_actions(actions)
        return 0


def read_hook_version(script_path):
    try:
        with open(script_path, "r", encoding="utf-8") as handle:
            head = handle.read(8192)
    except OSError:
        return None
    match = VERSION_PATTERN.search(head)
    return match.group(1) if match else None


def collect_status():
    cfg, settings_path = resolve_paths()
    data, existed = load_settings(settings_path)
    hooks = data.get("hooks") if isinstance(data.get("hooks"), dict) else {}

    events = {}
    for event in EVENTS:
        installed = False
        groups = hooks.get(event)
        if isinstance(groups, list):
            for group in groups:
                if not isinstance(group, dict):
                    continue
                entries = group.get("hooks")
                if isinstance(entries, list) and any(
                    _is_our_hook(entry) for entry in entries
                ):
                    installed = True
                    break
        events[event] = installed

    script_path = hook_script_path(cfg)
    script_exists = os.path.isfile(script_path)
    return {
        "config_dir": cfg,
        "settings_path": settings_path,
        "settings_exists": existed,
        "events": events,
        "script_path": script_path,
        "script_exists": script_exists,
        "version": read_hook_version(script_path) if script_exists else None,
    }


def run_status():
    status = collect_status()
    print("config: %s" % status["config_dir"])
    print("settings: %s (%s)" % (
        status["settings_path"],
        "exists" if status["settings_exists"] else "missing",
    ))
    for event in EVENTS:
        print("%s: %s" % (
            event,
            "installed" if status["events"][event] else "not installed",
        ))
    print("hook script: %s (%s)" % (
        status["script_path"],
        "exists" if status["script_exists"] else "missing",
    ))
    print("hook version: %s" % (status["version"] or "unknown"))
    return 0


# ---------------------------------------------------------------------------
# CLI


def build_parser():
    parser = argparse.ArgumentParser(
        prog="hook_manager.py",
        description="Install, remove or inspect the ClaudeCow session hooks.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="show what would change without writing any file",
    )
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument(
        "--dry-run",
        action="store_true",
        default=argparse.SUPPRESS,
        help="show what would change without writing any file",
    )
    subparsers = parser.add_subparsers(
        dest="command", metavar="{install,uninstall,status}", required=True
    )
    subparsers.add_parser(
        "install", parents=[common], help="add or refresh the ClaudeCow hooks"
    )
    subparsers.add_parser(
        "uninstall", parents=[common], help="remove only the ClaudeCow hooks"
    )
    subparsers.add_parser(
        "status", parents=[common], help="show installation status"
    )
    return parser


def main(argv=None):
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        if args.command == "install":
            return apply_install(args.dry_run)
        if args.command == "uninstall":
            return apply_uninstall(args.dry_run)
        return run_status()
    except HookManagerError as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 1
    except OSError as exc:
        print("error: %s" % exc, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
