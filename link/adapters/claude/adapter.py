"""Watch the invoking Claude conversation and revoke it before a switch."""

import json
import os
import signal
import subprocess
import sys
from pathlib import Path

link = Path(__file__).resolve().parents[2] / "rex-link"
worker = os.getenv("REX_LINK_WAKE") == "claude"
supervisor = (
    os.getenv("REX_BLOCK")
    and os.getenv("REX_ENDPOINT")
    and not any(
        key in os.environ for key in ("REX_LINK_ID", "REX_LINK_HUB", "REX_LINK_WAKE")
    )
)


def listen():
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    while True:
        with subprocess.Popen([link, "watch", "claude"]) as watcher:
            try:
                status = watcher.wait()
            finally:
                watcher.terminate()
        # Claude starts each monitor once. After a clean close, wait for
        # an explicit reattachment to the same CLAUDE_CODE_SESSION_ID.
        if status != 0 or worker:
            return


if sys.argv[1:]:
    # A worker can delegate too. Only its original inbox may claim notices.
    if (worker and sys.argv[1] == "worker") or (
        supervisor and sys.argv[1] == "supervisor"
    ):
        listen()
    # Claude keeps monitors across /clear and announces monitor exit as a
    # new turn. Stay quiet until Claude terminates this monitor.
    signal.pause()
elif worker or supervisor:
    event = json.load(sys.stdin)
    os.environ["CLAUDE_CODE_SESSION_ID"] = event["session_id"]
    if event["hook_event_name"] == "SessionEnd":
        os.execl(link, str(link), "close", "claude")
    elif worker and event.get("source") == "startup":
        os.execl(link, str(link), "bind", "claude")
