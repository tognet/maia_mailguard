#!/usr/bin/env python3
"""boxes.py: the installer's menus and lists (frontend/ui.sh), drawn by whiptail
and by dialog on a terminal of 80 columns and on a wider one: the box has all
its sides, whatever is in it, and the answer is the one that was picked.

    python3 tests/boxes.py        from the top of the source tree

It needs whiptail, dialog and the Python module pyte, a terminal that keeps
what is drawn on it."""
import fcntl
import os
import pty
import select
import shutil
import signal
import struct
import sys
import termios
import time

import pyte

failed = 0


def check(good, text, screen=None):
    global failed
    print(("ok   - " if good else "FAIL - ") + text)
    if not good:
        failed = 1
        for line in screen or []:
            print("     |" + line.rstrip())


def draw(program, script, cols, rows=24):
    """what the terminal shows once SCRIPT (sh, with ui.sh read) has drawn its
    box, and what it printed after Enter"""
    screen = pyte.Screen(cols, rows)
    stream = pyte.ByteStream(screen)
    r, w = os.pipe()
    pid, fd = pty.fork()
    if pid == 0:
        os.close(r)
        os.dup2(w, 9)
        # (ncurses' lines as Unicode has them, not from the VT100's
        # second set of letters, which pyte takes for letters)
        os.environ.update(TERM="xterm", LC_ALL="C.UTF-8", NCURSES_NO_UTF8_ACS="1", MAIA_INSTALL_MENUS=program)
        os.environ.pop("MAIA_INSTALL_PLAIN", None)
        # (once the terminal has its size)
        time.sleep(0.2)
        os.execvp("sh", ["sh", "-c", ". ./frontend/ui.sh; answer=$(" + script + "); echo \"$?:\"$answer >&9"])
    os.close(w)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))

    def read(until):
        while time.time() < until:
            if select.select([fd], [], [], 0.1)[0]:
                try:
                    data = os.read(fd, 65536)
                except OSError:
                    return
                if not data:
                    return
                stream.feed(data)
                until = min(until, time.time() + 0.7) if data else until
    read(time.time() + 8)
    shown = list(screen.display)
    os.write(fd, b"\r")
    answer = b""
    if select.select([r], [], [], 8)[0]:
        answer = os.read(r, 4096)
    try:
        os.kill(pid, signal.SIGKILL)
    except OSError:
        pass
    os.waitpid(pid, 0)
    os.close(fd)
    os.close(r)
    return shown, answer.decode().strip()


def sides(shown):
    """the rows of the outer box that lack a side, or None where there is no box"""
    top = next((i for i, l in enumerate(shown) if "┌" in l and "┐" in l and l.count("─") > 20), None)
    if top is None:
        return None
    left = shown[top].index("┌")
    right = max(i for i, c in enumerate(shown[top]) if c == "┐")
    wrong = []
    for i in range(top + 1, len(shown)):
        line = shown[i]
        if line[left] in "└":
            if line[right] != "┘":
                wrong.append(i)
            return wrong
        if line[left] not in "│├" or line[right] not in "│┤":
            wrong.append(i)
    return None


words = "what this part of the system is and does and where its settings are kept on this host "
long_line = (words * 3)[:150].strip()


def quoted(s):
    return "'" + s.replace("'", "'\\''") + "'"


def items(count, extra):
    out = []
    for i in range(count):
        label = long_line[: 40 + (i * 7) % 105].strip() if i else "a short one"
        out.append(["t%d" % i, "%d %s" % (i, label)] + extra)
    return " ".join(quoted(x) for item in out for x in item)


rescue = [
    ("maia", "Maia's folders: 4 found, maiad runs"),
    ("dbserver", "Database server: works, holds Maia's database alone"),
    ("maiadb", "  Wipe Maia's database: reinstall Maia's schema (maia, 1.0 MB)"),
    ("postfix", "Postfix: installed\t, /etc/postfix"),
    ("clamav", "ClamAV: installed\t, /etc/clamd.d /etc/freshclam.conf"),
    ("spamassassin", "SpamAssassin: installed, 4.0.1 (system package)\t, /etc/mail/spamassassin"),
]

for program in ("whiptail", "dialog"):
    if not shutil.which(program):
        check(False, program + " is not here")
        continue
    for cols in (80, 100):
        for count in (3, 16):
            shown, answer = draw(program, "ui_menu 'A menu' 'Pick one of these.' t0 " + items(count, []), cols)
            check(sides(shown) == [] and answer == "0:t0", "%s, %d columns: a menu of %d long lines has its sides, and Enter picks the first" % (program, cols, count), shown + [answer])
            shown, answer = draw(program, "ui_checklist 'A list' 'Tick what is to be done.' " + items(count, ["on"]), cols)
            check(sides(shown) == [] and answer.startswith("0:t0 t1 t2"), "%s, %d columns: a list of %d long lines, too" % (program, cols, count), shown + [answer])
    line = " ".join(quoted(x) for tag, label in rescue for x in (tag, label, "on"))
    for cols, whole in ((80, False), (110, True)):
        shown, answer = draw(program, "ui_checklist 'Rescue mode: what to clear' 'Tick what to clear.' " + line, cols)
        text = "\n".join(shown)
        good = sides(shown) == [] and "Postfix: installed, /etc/postfix " in text and "..." not in text
        good = good and ("(system package), /etc/mail/spamassassin " if whole else "(system package)  ") in text
        check(good, "%s, %d columns: a path is there %s" % (program, cols, "where the line has the room" if whole else "only where all of it fits"), shown)

if not failed:
    print("all checks passed")
sys.exit(failed)
