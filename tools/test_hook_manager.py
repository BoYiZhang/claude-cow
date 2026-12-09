"""Tests for the ClaudeCow settings.json hook manager and hook script.

Everything runs against temporary directories via CLAUDE_CONFIG_DIR /
CLAUDECOW_APP_SUPPORT_DIR; the real ~/.claude is never touched.
"""

import contextlib
import io
import json
import os
import stat
import subprocess
import tempfile
import unittest
from unittest import mock

try:
    from tools import hook_manager as hm
except ImportError:  # direct `python3 tools/test_hook_manager.py`
    import hook_manager as hm


FIXTURE = {
    "hooks": {
        "SessionStart": [
            {
                "matcher": "*",
                "hooks": [
                    {
                        "type": "command",
                        "command": 'bash "$HOME/.claude/hooks/session-start-project.sh"',
                        "statusMessage": "加载项目知识库...",
                    }
                ],
            }
        ],
        "Stop": [
            {
                "matcher": "*",
                "hooks": [
                    {
                        "type": "command",
                        "command": 'python3 "$HOME/.claude/hooks/delivery_contract_stop.py"',
                        "timeout": 10,
                    }
                ],
            },
            {
                "matcher": "*",
                "hooks": [{"type": "http", "url": "http://127.0.0.1:15721/hook/claude"}],
            },
        ],
        "UserPromptSubmit": [
            {
                "matcher": "*",
                "hooks": [
                    {
                        "type": "http",
                        "url": "http://127.0.0.1:15721/hook/claude/user-prompt",
                    }
                ],
            }
        ],
        "PreToolUse": [
            {
                "matcher": "*",
                "hooks": [
                    {"type": "http", "url": "http://127.0.0.1:15721/hook/claude/pre-tool"}
                ],
            }
        ],
        "PostToolUse": [
            {
                "matcher": "*",
                "hooks": [
                    {
                        "type": "command",
                        "command": 'python3 "$HOME/.claude/hooks/open_report.py" 2>/dev/null || true',
                        "timeout": 10,
                    }
                ],
            }
        ],
    },
    "env": {"EXISTING": "value"},
    "model": "sonnet",
}


def run_main(*args):
    buffer = io.StringIO()
    with contextlib.redirect_stdout(buffer), contextlib.redirect_stderr(buffer):
        code = hm.main(list(args))
    return code, buffer.getvalue()


class HookManagerTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.config_root = os.path.join(self.temp.name, "claude")
        os.makedirs(self.config_root)
        self.settings_path = os.path.join(self.config_root, "settings.json")
        self.write_fixture()
        patcher = mock.patch.dict(
            os.environ, {"CLAUDE_CONFIG_DIR": self.config_root}
        )
        patcher.start()
        self.addCleanup(patcher.stop)

    def write_fixture(self):
        with open(self.settings_path, "w", encoding="utf-8") as handle:
            json.dump(FIXTURE, handle, indent=2, ensure_ascii=False)

    def read_settings(self):
        with open(self.settings_path, "r", encoding="utf-8") as handle:
            return json.load(handle)

    def read_bytes(self):
        with open(self.settings_path, "rb") as handle:
            return handle.read()

    def backup_dir(self):
        return os.path.join(self.config_root, ".claudecow", "backups")

    def backups(self):
        if not os.path.isdir(self.backup_dir()):
            return []
        return sorted(os.listdir(self.backup_dir()))

    def our_entries(self, data, event):
        found = []
        for group in data["hooks"].get(event, []):
            for entry in group.get("hooks", []):
                if hm._is_our_hook(entry):
                    found.append(entry)
        return found

    # -- install ---------------------------------------------------------

    def test_first_install_appends_two_groups_and_keeps_existing_hooks(self):
        code, output = run_main("install")
        self.assertEqual(code, 0, output)

        data = self.read_settings()
        self.assertEqual(len(data["hooks"]["SessionStart"]), 2)
        self.assertEqual(len(data["hooks"]["SessionEnd"]), 1)
        self.assertEqual(self.our_entries(data, "SessionStart"), [hm.HOOK_ENTRY])
        self.assertEqual(self.our_entries(data, "SessionEnd"), [hm.HOOK_ENTRY])

        # Untouched events and top-level keys survive.
        self.assertEqual(data["hooks"]["Stop"], FIXTURE["hooks"]["Stop"])
        self.assertEqual(data["hooks"]["UserPromptSubmit"], FIXTURE["hooks"]["UserPromptSubmit"])
        self.assertEqual(data["hooks"]["PreToolUse"], FIXTURE["hooks"]["PreToolUse"])
        self.assertEqual(data["env"], FIXTURE["env"])
        self.assertEqual(data["model"], FIXTURE["model"])

        original_group = FIXTURE["hooks"]["SessionStart"][0]
        self.assertEqual(data["hooks"]["SessionStart"][0], original_group)

    def test_first_install_creates_backup_of_original(self):
        original = self.read_bytes()
        code, output = run_main("install")
        self.assertEqual(code, 0, output)
        backups = self.backups()
        self.assertEqual(len(backups), 1)
        self.assertTrue(backups[0].startswith("settings-"))
        with open(os.path.join(self.backup_dir(), backups[0]), "rb") as handle:
            self.assertEqual(handle.read(), original)

    def test_second_install_is_byte_for_byte_noop(self):
        run_main("install")
        first = self.read_bytes()
        backups_after_first = self.backups()

        code, output = run_main("install")
        self.assertEqual(code, 0, output)
        self.assertEqual(self.read_bytes(), first)
        self.assertEqual(self.backups(), backups_after_first)

    def test_dry_run_writes_nothing(self):
        original = self.read_bytes()
        code, output = run_main("install", "--dry-run")
        self.assertEqual(code, 0, output)
        self.assertIn("dry-run", output)
        self.assertEqual(self.read_bytes(), original)
        self.assertEqual(self.backups(), [])
        self.assertFalse(
            os.path.exists(os.path.join(self.config_root, ".claudecow")),
            "dry-run must not create state directories",
        )

    def test_dry_run_after_install_reports_no_changes(self):
        run_main("install")
        before = self.read_bytes()
        code, output = run_main("install", "--dry-run")
        self.assertEqual(code, 0, output)
        self.assertIn("no changes", output)
        self.assertEqual(self.read_bytes(), before)

    def test_install_updates_our_entry_inside_mixed_group(self):
        data = self.read_fixture_dict()
        mixed = {
            "matcher": "*",
            "hooks": [
                {
                    "type": "command",
                    "command": 'python3 "$HOME/.claude/hooks/claude-cow-hook.py"',
                },
                {"type": "command", "command": "echo keep-me"},
            ],
        }
        data["hooks"]["SessionStart"].append(mixed)
        with open(self.settings_path, "w", encoding="utf-8") as handle:
            json.dump(data, handle, indent=2)

        code, output = run_main("install")
        self.assertEqual(code, 0, output)

        result = self.read_settings()
        self.assertEqual(len(result["hooks"]["SessionStart"]), 2)
        groups = result["hooks"]["SessionStart"]
        commands = [entry["command"] for entry in groups[1]["hooks"]]
        self.assertEqual(commands, [hm.HOOK_COMMAND, "echo keep-me"])
        self.assertNotIn(hm.HOOK_MARKER, commands[1])

    def test_install_preserves_file_mode(self):
        os.chmod(self.settings_path, 0o640)
        run_main("install")
        mode = stat.S_IMODE(os.stat(self.settings_path).st_mode)
        self.assertEqual(mode, 0o640)

    def test_symlinked_config_dir_is_written_through(self):
        real = os.path.join(self.temp.name, "real-claude")
        os.makedirs(real)
        with open(os.path.join(real, "settings.json"), "w", encoding="utf-8") as handle:
            json.dump(FIXTURE, handle, indent=2)
        link = os.path.join(self.temp.name, "linked-claude")
        os.symlink(real, link)

        with mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": link}):
            code, output = run_main("install")
        self.assertEqual(code, 0, output)

        self.assertTrue(os.path.islink(link))
        with open(os.path.join(real, "settings.json"), "r", encoding="utf-8") as handle:
            data = json.load(handle)
        self.assertEqual(len(data["hooks"]["SessionEnd"]), 1)
        backup_dir = os.path.join(real, ".claudecow", "backups")
        self.assertEqual(len(os.listdir(backup_dir)), 1)
        self.assertFalse(os.path.exists(os.path.join(link, "settings.json.tmp")))

    def test_bad_json_is_not_written(self):
        with open(self.settings_path, "w", encoding="utf-8") as handle:
            handle.write("{ this is not json")
        before = self.read_bytes()

        code, output = run_main("install")
        self.assertNotEqual(code, 0)
        self.assertIn("error", output)
        self.assertEqual(self.read_bytes(), before)
        self.assertEqual(self.backups(), [])

    def test_non_object_settings_is_rejected(self):
        with open(self.settings_path, "w", encoding="utf-8") as handle:
            handle.write("[]")
        code, _ = run_main("install")
        self.assertNotEqual(code, 0)
        with open(self.settings_path, "r", encoding="utf-8") as handle:
            self.assertEqual(handle.read(), "[]")

    # -- uninstall -------------------------------------------------------

    def test_uninstall_removes_only_our_entries(self):
        run_main("install")
        code, output = run_main("uninstall")
        self.assertEqual(code, 0, output)

        data = self.read_settings()
        self.assertEqual(data["hooks"]["SessionStart"], FIXTURE["hooks"]["SessionStart"])
        self.assertNotIn("SessionEnd", data["hooks"])
        for event in ("Stop", "UserPromptSubmit", "PreToolUse", "PostToolUse"):
            self.assertEqual(data["hooks"][event], FIXTURE["hooks"][event])
        self.assertEqual(data["env"], FIXTURE["env"])
        self.assertEqual(data["model"], FIXTURE["model"])

    def test_uninstall_keeps_other_entries_in_mixed_group(self):
        data = self.read_fixture_dict()
        data["hooks"]["SessionStart"].append(
            {
                "matcher": "*",
                "hooks": [
                    {"type": "command", "command": 'python3 ".../claude-cow-hook.py"'},
                    {"type": "command", "command": "echo keep-me"},
                ],
            }
        )
        with open(self.settings_path, "w", encoding="utf-8") as handle:
            json.dump(data, handle, indent=2)

        run_main("install")
        code, output = run_main("uninstall")
        self.assertEqual(code, 0, output)

        result = self.read_settings()
        self.assertEqual(len(result["hooks"]["SessionStart"]), 2)
        self.assertEqual(
            result["hooks"]["SessionStart"][1]["hooks"],
            [{"type": "command", "command": "echo keep-me"}],
        )

    def test_uninstall_without_install_is_noop(self):
        before = self.read_bytes()
        code, output = run_main("uninstall")
        self.assertEqual(code, 0, output)
        self.assertIn("no changes", output)
        self.assertEqual(self.read_bytes(), before)
        self.assertEqual(self.backups(), [])

    def test_uninstall_does_not_restore_old_backup(self):
        run_main("install")
        run_main("uninstall")
        data = self.read_settings()
        self.assertNotIn("SessionEnd", data["hooks"])
        self.assertEqual(len(self.backups()), 2)

    # -- status ----------------------------------------------------------

    def test_status_before_install(self):
        code, output = run_main("status")
        self.assertEqual(code, 0)
        self.assertIn("SessionStart: not installed", output)
        self.assertIn("SessionEnd: not installed", output)
        self.assertIn("hook script:", output)
        self.assertIn("hook version: unknown", output)

    def test_status_after_install_and_with_script(self):
        hook_dir = os.path.join(self.config_root, "hooks")
        os.makedirs(hook_dir)
        script_path = hm.hook_script_path(self.config_root)
        with open(script_path, "w", encoding="utf-8") as handle:
            handle.write('HOOK_VERSION = "9.9.9"\n')

        run_main("install")
        status = hm.collect_status()
        self.assertTrue(status["events"]["SessionStart"])
        self.assertTrue(status["events"]["SessionEnd"])
        self.assertTrue(status["script_exists"])
        self.assertEqual(status["version"], "9.9.9")

        code, output = run_main("status")
        self.assertEqual(code, 0)
        self.assertIn("SessionStart: installed", output)
        self.assertIn("SessionEnd: installed", output)
        self.assertIn("hook version: 9.9.9", output)

    def test_status_bad_json_fails(self):
        with open(self.settings_path, "w", encoding="utf-8") as handle:
            handle.write("nope")
        code, output = run_main("status")
        self.assertNotEqual(code, 0)
        self.assertIn("error", output)

    # -- helpers ---------------------------------------------------------

    def read_fixture_dict(self):
        return json.loads(json.dumps(FIXTURE))


class HookScriptTest(unittest.TestCase):
    """Smoke tests for hooks/claude-cow-hook.py against temp spool dirs."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.app_support = os.path.join(self.temp.name, "ClaudeCow")
        self.spool = os.path.join(self.app_support, "spool")
        self.repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        self.script = os.path.join(self.repo_root, "hooks", "claude-cow-hook.py")

    def run_hook(
        self,
        payload,
        iterm_session="w0t0p0:11111111-1111-1111-1111-111111111111",
        model=None,
        model_env="ANTHROPIC_MODEL",
    ):
        env = dict(os.environ)
        env["CLAUDECOW_APP_SUPPORT_DIR"] = self.app_support
        env["TERM_PROGRAM"] = "iTerm.app"
        env.pop("TERM_SESSION_ID", None)
        env.pop("ANTHROPIC_MODEL", None)
        env.pop("CLAUDE_CODE_MODEL", None)
        if model is not None:
            env[model_env] = model
        if iterm_session is None:
            env.pop("ITERM_SESSION_ID", None)
        else:
            env["ITERM_SESSION_ID"] = iterm_session
        result = subprocess.run(
            ["/usr/bin/python3", self.script],
            input=payload,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=env,
            timeout=15,
        )
        return result

    def spool_files(self):
        if not os.path.isdir(self.spool):
            return []
        return sorted(
            name for name in os.listdir(self.spool) if not name.endswith(".tmp")
        )

    def test_session_start_writes_event_with_full_schema(self):
        payload = json.dumps(
            {
                "session_id": "11111111-1111-1111-1111-111111111111",
                "transcript_path": "/tmp/transcript.jsonl",
                "cwd": "/tmp",
                "hook_event_name": "SessionStart",
                "source": "startup",
            }
        ).encode("utf-8")
        result = self.run_hook(payload, model="test-model")

        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")
        files = self.spool_files()
        self.assertEqual(len(files), 1)
        self.assertRegex(
            files[0],
            r"^\d+-session-start-11111111-1111-1111-1111-111111111111-\d+-[0-9a-f]+\.json$",
        )

        with open(os.path.join(self.spool, files[0]), "r", encoding="utf-8") as handle:
            event = json.load(handle)
        self.assertEqual(event["schema"], 1)
        self.assertEqual(event["event"], "session_start")
        self.assertIsInstance(event["eventAtMs"], int)
        self.assertGreater(event["eventAtMs"], 0)
        self.assertEqual(event["sessionId"], "11111111-1111-1111-1111-111111111111")
        self.assertEqual(event["transcriptPath"], "/tmp/transcript.jsonl")
        self.assertEqual(event["cwd"], "/tmp")
        self.assertEqual(event["model"], "test-model")
        self.assertEqual(event["source"], "startup")
        self.assertIsNone(event["reason"])
        self.assertEqual(event["termProgram"], "iTerm.app")
        self.assertEqual(
            event["itermSessionId"],
            "w0t0p0:11111111-1111-1111-1111-111111111111",
        )
        self.assertEqual(event["itermUUID"], "11111111-1111-1111-1111-111111111111")
        self.assertTrue(event["tty"] is None or event["tty"].startswith("/dev/"))
        self.assertTrue(event["claudePID"] is None or isinstance(event["claudePID"], int))
        self.assertIsInstance(event["ppid"], int)
        self.assertEqual(
            set(event),
            {
                "schema",
                "event",
                "eventAtMs",
                "sessionId",
                "transcriptPath",
                "cwd",
                "model",
                "source",
                "reason",
                "termProgram",
                "itermSessionId",
                "itermUUID",
                "tty",
                "claudePID",
                "ppid",
            },
        )

    def test_session_end_records_reason(self):
        payload = json.dumps(
            {
                "session_id": "22222222-2222-2222-2222-222222222222",
                "transcript_path": "/tmp/transcript.jsonl",
                "cwd": "/tmp",
                "hook_event_name": "SessionEnd",
                "reason": "other",
            }
        ).encode("utf-8")
        result = self.run_hook(payload)

        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")
        files = self.spool_files()
        self.assertEqual(len(files), 1)
        self.assertIn("-session-end-", files[0])
        with open(os.path.join(self.spool, files[0]), "r", encoding="utf-8") as handle:
            event = json.load(handle)
        self.assertEqual(event["event"], "session_end")
        self.assertEqual(event["reason"], "other")
        self.assertIsNone(event["source"])
        self.assertIsNone(event["model"])

    def test_model_falls_back_to_claude_code_model(self):
        payload = json.dumps(
            {
                "session_id": "55555555-5555-5555-5555-555555555555",
                "cwd": "/tmp",
                "hook_event_name": "SessionStart",
                "source": "startup",
            }
        ).encode("utf-8")
        result = self.run_hook(payload, model="fallback-model", model_env="CLAUDE_CODE_MODEL")

        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")
        with open(os.path.join(self.spool, self.spool_files()[0]), "r", encoding="utf-8") as handle:
            event = json.load(handle)
        self.assertEqual(event["model"], "fallback-model")

    def test_permissions_and_tmp_cleanup(self):
        payload = json.dumps(
            {
                "session_id": "33333333-3333-3333-3333-333333333333",
                "cwd": "/tmp",
                "hook_event_name": "SessionStart",
                "source": "startup",
            }
        ).encode("utf-8")
        self.run_hook(payload)

        self.assertEqual(
            stat.S_IMODE(os.stat(self.spool).st_mode), 0o700
        )
        files = self.spool_files()
        self.assertEqual(len(files), 1)
        file_path = os.path.join(self.spool, files[0])
        self.assertEqual(stat.S_IMODE(os.stat(file_path).st_mode), 0o600)
        self.assertEqual(
            [name for name in os.listdir(self.spool) if name.endswith(".tmp")], []
        )

    def test_invalid_json_exits_zero_without_stdout(self):
        result = self.run_hook(b"{ not json")
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")
        self.assertEqual(self.spool_files(), [])
        log_path = os.path.join(self.app_support, "logs", "hook.log")
        self.assertTrue(os.path.isfile(log_path))

    def test_unknown_event_is_ignored(self):
        payload = json.dumps(
            {"session_id": "44444444-4444-4444-4444-444444444444", "hook_event_name": "Stop"}
        ).encode("utf-8")
        result = self.run_hook(payload)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")
        self.assertEqual(self.spool_files(), [])

    def test_empty_stdin_is_ignored(self):
        result = self.run_hook(b"")
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, b"")
        self.assertEqual(self.spool_files(), [])


if __name__ == "__main__":
    unittest.main()
