"""Run with Python 3.8+: python3 ui/tests/launcher.test.py"""
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from urllib.request import ProxyHandler, build_opener


UI = Path(__file__).resolve().parents[1]
LOCAL_HTTP = build_opener(ProxyHandler({}))


class LauncherTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.tmp = Path(temp.name).resolve()
        self.opened = self.tmp / "opened-url"
        for name in ("open", "xdg-open"):
            script = self.tmp / name
            script.write_text('#!/bin/sh\nprintf "%s\\n" "$1" > "$TEST_OPENED"\n')
            script.chmod(0o755)

        # Record only the detached fixture servers so failures also clean up their listeners.
        (self.tmp / "sitecustomize.py").write_text(
            'import os, sys\n'
            'if os.path.basename(sys.argv[0]) == "server.py":\n'
            '    with open(os.environ["TEST_PIDS"], "a") as pids:\n'
            '        print(os.getpid(), file=pids)\n'
        )
        self.pids = self.tmp / "server-pids"
        self.pids.touch()
        self.addCleanup(self.stop_servers, self.pids)
        self.env = dict(os.environ, PATH=str(self.tmp) + os.pathsep + os.environ["PATH"],
                        PYTHON=sys.executable, PYTHONPATH=str(self.tmp),
                        TEST_OPENED=str(self.opened), TEST_PIDS=str(self.pids))

    @staticmethod
    def stop_servers(pids):
        for pid in pids.read_text().splitlines():
            try:
                os.kill(int(pid), signal.SIGTERM)
            except ProcessLookupError:
                pass

    def checkout(self, name):
        root = self.tmp / name
        (root / "src" / "compiled").mkdir(parents=True)  # Only serving HTTP is under test.
        dest = root / "ui" / "direction-b"
        dest.mkdir(parents=True)
        shutil.copy2(UI / "launch.py", dest.parent)
        for file in ("open.sh", "server.py", "index.html"):
            shutil.copy2(UI / "direction-b" / file, dest)
        return root

    def launch(self, root, ui, port):
        self.opened.write_text("")
        result = subprocess.run([str(root / "ui" / ui / "open.sh")], env=dict(self.env, PORT=str(port)),
                                capture_output=True, text=True, timeout=20)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        url = result.stdout.strip()
        self.assertRegex(url, r"^http://127\.0\.0\.1:\d+/$")
        self.assertEqual(self.opened.read_text().strip(), url)
        return url

    def assert_serves(self, url, root, ui):
        with LOCAL_HTTP.open(url + "api/engine", timeout=2) as response:
            identity = json.load(response)
        self.assertEqual((identity["checkout"], identity["ui"]), (str(root), ui))
        with LOCAL_HTTP.open(url, timeout=2) as response:
            self.assertEqual(response.read(), (root / "ui" / ui / "index.html").read_bytes())

    def test_reuse_requires_checkout_and_ui(self):
        first = self.checkout("first checkout")
        second = self.checkout("second checkout")
        with socket.socket() as socket_for_port:
            socket_for_port.bind(("127.0.0.1", 0))
            port = socket_for_port.getsockname()[1]
        # Simulate another UI running in this checkout without keeping a second frontend.
        foreign = first / "ui" / "foreign-fixture"
        shutil.copytree(first / "ui" / "direction-b", foreign)
        (foreign / "index.html").write_text("<title>Foreign UI</title>")
        original = self.launch(first, "direction-b", port)
        self.assertEqual(original, f"http://127.0.0.1:{port}/")
        self.assertEqual(self.launch(first, "direction-b", port), original)

        other = self.launch(second, "direction-b", port)
        self.assertNotEqual(other, original)
        self.assertEqual(self.launch(second, "direction-b", port), other)
        different_ui = self.launch(first, foreign.name, port)
        self.assertEqual(len({original, other, different_ui}), 3)
        self.assert_serves(original, first, "direction-b")
        self.assert_serves(other, second, "direction-b")
        self.assert_serves(different_ui, first, foreign.name)
        self.assertEqual(len(self.pids.read_text().splitlines()), 3)

    def test_broken_default_python_falls_back_quietly(self):
        self.env.pop("PYTHON")
        broken = self.tmp / "python3"
        broken.write_text("#!/bin/sh\nkill -KILL $$\n")
        broken.chmod(0o755)
        (self.tmp / "python").symlink_to(sys.executable)
        root = self.checkout("fallback")
        url = self.launch(root, "direction-b", 0)
        self.assert_serves(url, root, "direction-b")


if __name__ == "__main__":
    unittest.main()
