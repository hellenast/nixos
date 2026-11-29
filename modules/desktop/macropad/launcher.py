"""Opens the macro pad configurator.

The app is two programs: a small local backend that talks to the pad
(server.py) and a window that shows its page (webapp_gtk.py). This starts
the backend if it isn't running yet, opens the window, and stops the backend
again when the window closes.
"""
import os
import subprocess
import sys
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
PORT = os.environ.setdefault("MACROPAD_PORT", "8799")
STATE = f"http://127.0.0.1:{PORT}/api/state"


def backend_up():
    try:
        with urllib.request.urlopen(STATE, timeout=1.5) as response:
            return response.status == 200
    except Exception:
        return False


def main():
    backend = None
    if not backend_up():
        backend = subprocess.Popen([sys.executable, os.path.join(HERE, "server.py")])
        # The backend reads the pad's three profiles before it starts
        # answering, which takes a few seconds.
        for _ in range(150):
            if backend_up() or backend.poll() is not None:
                break
            time.sleep(0.2)
    try:
        return subprocess.call([sys.executable, os.path.join(HERE, "webapp_gtk.py")])
    finally:
        if backend is not None:
            backend.terminate()


if __name__ == "__main__":
    sys.exit(main())
