#!/usr/bin/env python3
"""on-terminal.py ANSWERS COMMAND: runs COMMAND (with sh -c) on a terminal of
its own, as someone at a keyboard would, and types ANSWERS (one line each,
separated by "|") as the prompts come: each time the output ends with
"]: ". Prints what the terminal showed; its status is the command's.

For tests/front-end.sh: what the installers' front end does on a terminal
cannot be seen with the answers on standard input, which it takes as plain
text without a word about menus."""
import os
import pty
import select
import sys
import time

answers = sys.argv[1].split("|") if sys.argv[1] else []
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm"
    os.execvp("sh", ["sh", "-c", sys.argv[2]])
shown = b""
pending = b""
deadline = time.time() + 120
while time.time() < deadline:
    ready, _, _ = select.select([fd], [], [], 0.2)
    if ready:
        try:
            data = os.read(fd, 65536)
        except OSError:
            break
        if not data:
            break
        shown += data
        pending += data
    if pending.endswith(b"]: ") and answers:
        os.write(fd, (answers.pop(0) + "\n").encode())
        pending = b""
_, status = os.waitpid(pid, 0)
sys.stdout.write(shown.decode("utf-8", "replace").replace("\r\n", "\n"))
sys.exit(os.waitstatus_to_exitcode(status) if hasattr(os, "waitstatus_to_exitcode") else status >> 8)
