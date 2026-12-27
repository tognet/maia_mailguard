#!/usr/bin/env python3
r"""on-terminal.py ANSWERS COMMAND: runs COMMAND (with sh -c) on a terminal of
its own, 80 columns by 24 rows, as someone at a keyboard would, and types
ANSWERS (one line each, separated by "|") as the prompts come: each time the
output ends with "]: ". Prints what the terminal showed; its status is the
command's. A command still there after two minutes (or the seconds in
ON_TERMINAL_SECONDS) is stopped. ON_TERMINAL_SIZE=40x100: that many rows and
columns instead.

on-terminal.py keys:KEYS COMMAND types KEYS instead, for what is not asked
with such a prompt: a box of menus, a password. Each of its parts,
separated by "|", is typed as it is ("\r" for Enter, as a keyboard sends it,
"\t", "\e" for Esc and "\xNN" for other keys), once the terminal has shown
something since the part before and has then been still for a moment.

For tests/front-end.sh: what the installers' front end does on a terminal
cannot be seen with the answers on standard input, which it takes as plain
text without a word about menus."""
import codecs
import fcntl
import os
import pty
import select
import struct
import sys
import termios
import time

keys = None
if sys.argv[1].startswith("keys:"):
    keys = [codecs.decode(k.replace("\\e", "\\x1b").encode(), "unicode_escape").encode("latin-1")
            for k in sys.argv[1][5:].split("|")]
    answers = []
else:
    answers = sys.argv[1].split("|") if sys.argv[1] else []
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm"
    rows, columns = os.environ.get("ON_TERMINAL_SIZE", "24x80").split("x")
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", int(rows), int(columns), 0, 0))
    os.execvp("sh", ["sh", "-c", sys.argv[2]])
shown = b""
pending = b""
last = time.time()
deadline = time.time() + int(os.environ.get("ON_TERMINAL_SECONDS", "120"))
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
        last = time.time()
    if pending.endswith(b"]: ") and answers:
        os.write(fd, (answers.pop(0) + "\n").encode())
        pending = b""
    # (a key that shows nothing is followed by the next after a while)
    if keys and (pending or time.time() - last > 15) and time.time() - last > 0.7:
        os.write(fd, keys.pop(0))
        pending = b""
        last = time.time()
else:
    # still there after that long: stopped, and that is its status
    for signal in 15, 9:
        try:
            os.killpg(pid, signal)
        except OSError:
            pass
        time.sleep(1)
_, status = os.waitpid(pid, 0)
sys.stdout.write(shown.decode("utf-8", "replace").replace("\r\n", "\n"))
sys.exit(os.waitstatus_to_exitcode(status) if hasattr(os, "waitstatus_to_exitcode") else status >> 8)
