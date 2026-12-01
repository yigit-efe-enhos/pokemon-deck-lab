"""Open the Deck Lab server for this UI and checkout. Called by the two open.sh scripts."""
import fcntl
import http.client
import json
import os
from pathlib import Path
import select
import subprocess
import sys


def matches(port, ui_dir):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=1)
    try:
        connection.request("GET", "/api/engine")
        response = connection.getresponse()
        if response.status != 200:
            return False
        identity = json.loads(response.read(8192))
        return (isinstance(identity, dict)
                and identity.get("checkout") == str(ui_dir.parent.parent)
                and identity.get("ui") == ui_dir.name)
    except (OSError, http.client.HTTPException, ValueError, RecursionError):
        return False
    finally:
        connection.close()


def start(ui_dir, preferred, log_path):
    # The child binds its own socket and announces the port only after listen().
    with log_path.open("w") as log:
        server = subprocess.Popen(
            [sys.executable, str(ui_dir / "server.py"), "--launch"],
            cwd=ui_dir, env=dict(os.environ, PORT=str(preferred)),
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=log,
            start_new_session=True,
        )
    try:
        with server.stdout as ready:
            if not select.select([ready], [], [], 120)[0]:
                raise RuntimeError(f"Server startup timed out. Check {log_path}.")
            announcement = ready.readline(32).strip()
        if not announcement.isdigit():
            raise RuntimeError(f"Server startup failed. Check {log_path}.")
        port = int(announcement)
        if not matches(port, ui_dir):
            raise RuntimeError(f"Could not verify the server on port {port}. Check {log_path}.")
        return port
    except BaseException:
        server.terminate()
        server.wait()
        raise


def launch(ui_dir):
    setting = os.environ.get("PORT", "4733" if ui_dir.name == "direction-b" else "4720")
    try:
        preferred = int(setting)
    except ValueError:
        raise ValueError(f"PORT must be a number between 0 and 65535 (got {setting!r})") from None
    if not 0 <= preferred <= 65535:
        raise ValueError("PORT must be between 0 and 65535")
    cache = ui_dir.parent.parent / ".cache" / "launchers"
    cache.mkdir(parents=True, exist_ok=True)
    # The lock covers discovery, startup and recording the bound port. Each UI in
    # each worktree has its own file, including when two launchers run at once.
    with (cache / (ui_dir.name + ".port")).open("a+b") as state:
        fcntl.flock(state, fcntl.LOCK_EX)
        state.seek(0)
        saved = state.read(8).strip()
        ports = [preferred]
        if saved.isdigit() and 0 < int(saved) <= 65535:
            ports.append(int(saved))
        for port in dict.fromkeys(ports):
            if port and matches(port, ui_dir):
                break
        else:
            port = start(ui_dir, preferred, cache / (ui_dir.name + ".log"))
        state.seek(0)
        state.truncate()
        state.write(f"{port}\n".encode("ascii"))

    url = f"http://127.0.0.1:{port}/"
    print(url, flush=True)
    opener = "open" if sys.platform == "darwin" else "xdg-open"
    try:
        subprocess.run([opener, url], check=True, stdout=sys.stderr)
    except (OSError, subprocess.CalledProcessError) as exc:
        raise RuntimeError(f"Open {url} in your browser ({exc}).") from exc


if __name__ == "__main__":
    try:
        launch(Path(sys.argv[1]).resolve())
    except (OSError, RuntimeError, ValueError) as exc:
        sys.exit(f"Deck Lab: {exc}")
