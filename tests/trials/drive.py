#!/usr/bin/env python3
"""drive.py: a person at a terminal of 80 columns by 24 rows, for trials of the
installer. It runs a command there, reads the screen as a terminal draws it
(vendor/pyte), and answers each question by what the question is, in boxes of
menus and as plain text alike. Every question and its answer are written down;
one that was not foreseen is answered with Enter and reported, and so is a
foreseen one that never came."""
import fcntl, os, pty, re, select, signal, struct, sys, termios, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "vendor"))
import pyte

BUTTON = re.compile(r"(<\s*(Ok|OK|Yes|No|Cancel|Go ahead|Leave|Unlock|Stop here)\s*>|\[\s*(OK|Ok|Yes|No|Cancel|Go ahead|Leave|Unlock|Stop here)\s*\])")
PROMPT = re.compile(r"(\]: ?|yes or no: ?|\([yYnN]/[yYnN]\) ?|  : ?|\?( \[[^\]]*\])?:? ?|:|or none\): ?|(as a new install|with the upgrade of Maia)\. ?)$")

class Q:
    """One foreseen question. title: a regexp for it. do: enter, yes, no,
    leave, type:TEXT, pick:REGEXP (a menu's line). maybe: it need not come.
    times: how often it can come (0: any number)."""
    def __init__(self, title, do="enter", maybe=False, times=1):
        self.title, self.do, self.maybe, self.times, self.used = title, do, maybe, times, 0

class Person:
    def __init__(self, command, questions, transcript, env=None, limit=5400, size=(24, 80), when=None, cwd=None):
        self.command, self.questions, self.t = command, questions, transcript
        self.env, self.limit, self.size, self.when, self.cwd = env or {}, limit, size, when, cwd
        self.unforeseen, self.asked, self.text = [], [], ""
        for q in questions:
            q.used = 0

    def write(self, *lines):
        for l in lines:
            self.t.write(l + "\n")
            print("    " + l[:200], flush=True)
        self.t.flush()

    # ---- the screen
    def rows(self):
        return [r.rstrip() for r in self.screen.display]
    def style(self, y, x):
        c = self.screen.buffer[y][x]
        return (c.bg, c.reverse) if not c.reverse else (c.fg, True)
    def body_style(self):
        """what most of the box is drawn in"""
        n = {}
        for y, row in enumerate(self.screen.display):
            for x, ch in enumerate(row):
                if ch.isalpha():
                    s = self.style(y, x)
                    n[s] = n.get(s, 0) + 1
        return max(n, key=n.get) if n else None
    def find(self, regexp):
        """where a label is: the last row that has it (the text comes above)"""
        for y in range(len(self.screen.display) - 1, -1, -1):
            m = re.search(regexp, self.screen.display[y])
            if m:
                return y, m.start()
        return None
    def lit(self, where):
        y, x = where
        row = self.screen.display[y]
        while x < len(row) - 1 and not row[x].isalpha():
            x += 1
        return self.style(y, x + 1) != self.body_style()

    @property
    def no_esc(self):
        try:
            rel = open("/etc/os-release").read()
        except OSError:
            return False
        return sys.platform == "linux" and not re.search(r"^(ID|ID_LIKE)=.*(debian|ubuntu)", rel, re.M)

    # ---- the program
    def send(self, keys):
        os.write(self.fd, keys if isinstance(keys, bytes) else keys.encode())
    def read(self, still, most):
        """reads until nothing came for STILL seconds, or MOST passed;
        False at the program's end"""
        end, last = time.time() + most, time.time()
        while time.time() < end:
            r, _, _ = select.select([self.fd], [], [], 0.1)
            if r:
                try:
                    data = os.read(self.fd, 65536)
                except OSError:
                    return False
                if not data:
                    return False
                self.raw.write(data); self.raw.flush()
                self.last = time.time()
                s = data.decode("utf-8", "replace")
                # (the terminal's second screen: this one has one alone, which
                # is cleared at either way)
                for part in re.split(r"(\x1b\[\?1049[hl])", s):
                    if part.startswith("\x1b[?1049"):
                        self.alt = part.endswith("h")
                        self.screen.reset()
                    elif part:
                        self.stream.feed(part)
                self.text += s
                last = time.time()
            elif time.time() - last > still:
                return True
        return True
    def plain(self):
        t = re.sub(r"\x1b\][^\x07]*\x07|\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b[()][0-9A-B]|\x1b[=>78]", "", self.text)
        out = []
        for l in t.replace("\r\n", "\n").split("\n"):
            out.append(l.split("\r")[-1])
        return "\n".join(out)

    def question(self):
        """what is asked now: ("box", text), ("line", text) or None"""
        rows = self.rows()
        if any(BUTTON.search(r) for r in rows[4:]) and self.boxed():
            return "box", "\n".join(r for r in rows if r)
        t = self.plain()
        last = t.rsplit("\n", 1)[-1]
        if last.strip() and not last.startswith("==>") and (PROMPT.search(last)
                or (re.search(r"[a-z\"]: ?$", last) and len(last) > 20 and time.time() - self.last > 3)):
            return "line", "\n".join(t.split("\n")[-60:])
        return None
    def boxed(self):
        # (a box is on the screen for as long as its program draws it: the
        # installers clear it, or leave the second screen, after it)
        return self.alt or any(re.search(r"[\u2500-\u257f]|\+-{10}|[lqmxjk]{12}", r) for r in self.rows()[:6])

    def rule(self, text, kind):
        """the first rule that fits a box; as plain text, where more than one
        text can be above the prompt, the one that fits nearest to it"""
        best = None
        for q in self.questions:
            if q.times and q.used >= q.times:
                continue
            if kind == "box":
                if re.search(q.title, text, re.M):
                    return q
                continue
            for m in re.finditer(q.title, text, re.M):
                if best is None or m.end() > best[0]:
                    best = (m.end(), q)
        return best[1] if best else None

    def answer(self, kind, text):
        q = self.rule(text, kind)
        do = q.do if q else "enter"
        if not q and len(self.unforeseen) >= 12:
            do = "leave"
        if q:
            q.used += 1
        else:
            self.unforeseen.append(text)
        self.write("", "-" * 78, *([l for l in text.split("\n")] if kind == "box" else self.short(text)),
                   "%s %s%s" % (">>>>", do, "" if q else "      <<<< NOT FORESEEN"))
        self.asked.append((q.title if q else "?", do))
        self.text = ""
        before = self.rows()
        if do == "leave":
            if kind == "box" and self.no_esc:
                # (whiptail takes Esc on Debian and Ubuntu alone)
                for _ in range(6):
                    w = self.find(r"[<\[]\s*(Cancel|No|Leave)\s*[>\]]")
                    if not w or self.lit(w):
                        break
                    self.send("\t"); self.read(0.4, 3)
                self.send("\r")
            else:
                self.send("\x1b" if kind == "box" else "\x03")
        elif kind == "line":
            if do in ("yes", "no"):
                self.send(do + "\r")
            elif do.startswith("type:"):
                self.send(do[5:] + "\r")
            elif do.startswith("pick:"):
                n = "?"
                for m in re.finditer(r"^\s*(\d+)\) (.*)$", text, re.M):
                    if re.search(do[5:], m.group(2)):
                        n = m.group(1)
                self.send(n + "\r")
            else:
                self.send("\r")
        else:
            if do in ("yes", "no"):
                want = r"[<\[]\s*(Yes|Go ahead|Yes, .*?|Unlock)\s*[>\]]" if do == "yes" else r"[<\[]\s*(No|Leave|Stop here)\s*[>\]]"
                for _ in range(6):
                    w = self.find(want)
                    if w and self.lit(w):
                        break
                    self.send("\t"); self.read(0.4, 3)
                else:
                    self.write(">>>> the button for %s could not be lit" % do)
                    self.unforeseen.append("a button that cannot be reached: " + do)
            elif do.startswith("type:"):
                self.send("\x05"); self.read(0.2, 1)
                self.send("\x7f" * 40); self.read(0.4, 3)
                self.send(do[5:]); self.read(0.4, 3)
            elif do.startswith("pick:"):
                for key in ["\x1b[A"] * 8 + ["\x1b[B"] * 12:
                    w = self.find(do[5:])
                    if w and self.lit(w):
                        break
                    self.send(key.replace("[", "O") if self.appkeys() else key); self.read(0.3, 2)
                else:
                    self.write(">>>> the line %s could not be lit" % do[5:])
                    self.unforeseen.append("a line that cannot be reached: " + do)
            if do != "enter":
                self.write(*["    | " + r for r in self.rows() if r])
            before = self.rows()
            self.send("\r")
        # (the box goes away, or the next one comes)
        if kind == "box":
            for i in range(40):
                if not self.read(0.3, 1) or self.rows() != before:
                    break
                if i == 4 and do == "enter":
                    # (whiptail, with a text that scrolls: Enter is the text's
                    # until Tab goes on to the buttons)
                    self.write(">>>> Enter does nothing here: Tab, and Enter")
                    self.send("\t"); self.read(0.4, 2)
                    before = self.rows()
                    self.send("\r")
        else:
            self.text = ""
    def appkeys(self):
        return True
    def short(self, text):
        lines = text.split("\n")
        return lines[-34:]

    def kill(self, pid):
        for what in (lambda: os.killpg(os.getpgid(pid), signal.SIGKILL), lambda: os.kill(pid, signal.SIGKILL)):
            try:
                what()
                return
            except OSError as e:
                self.write(">>>> it could not be stopped: %s" % e)
    def run(self):
        self.screen = pyte.Screen(self.size[1], self.size[0])
        self.stream = pyte.Stream(self.screen)
        self.raw = open(self.t.name + ".raw", "ab")
        self.alt = False
        pid, self.fd = pty.fork()
        if pid == 0:
            os.environ["TERM"] = "xterm"
            os.environ.update(self.env)
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", self.size[0], self.size[1], 0, 0))
            if self.cwd:
                os.chdir(self.cwd)
            os.execvp("sh", ["sh", "-c", self.command])
        self.write("", "=" * 78, "$ " + self.command, "=" * 78)
        start = self.last = time.time()
        while True:
            alive = self.read(0.8, 30)
            if not alive:
                break
            if self.when and any(re.search("Install Maia Mailguard|answers that were given", t) for t, _ in self.asked):
                pattern, what = self.when
                if re.search(pattern, self.plain()):
                    self.write("", ">>>> at '%s': %s" % (pattern, what))
                    self.when = None
                    if what == "ctrl-c":
                        self.send("\x03")
                    elif what == "kill":
                        self.kill(pid)
                    self.text = ""
                    continue
            if time.time() - start > self.limit:
                self.write(">>>> stopped: it took more than %d seconds; the screen:" % self.limit, *self.rows())
                self.unforeseen.append("it did not end")
                self.kill(pid)
                break
            got = self.question()
            if got is None:
                if time.time() - self.last > 900:
                    self.write(">>>> stopped: nothing came for 15 minutes; the screen:", *self.rows())
                    self.write("it runs:", os.popen("ps ax -o pid,ppid,stat,command | tail -n 40").read())
                    self.unforeseen.append("it stands still:\n" + "\n".join([r for r in self.rows() if r][-6:]))
                    self.kill(pid)
                    break
                continue
            # (twice the same, half a second apart: it waits for an answer)
            self.read(0.5, 1)
            if self.question() != got:
                continue
            self.answer(*got)
        try:
            _, st = os.waitpid(pid, 0)
            self.status = os.waitstatus_to_exitcode(st) if hasattr(os, "waitstatus_to_exitcode") else st >> 8
        except ChildProcessError:
            self.status = -1
        os.close(self.fd)
        last = [l.rstrip() for l in self.plain().split("\n")]
        self.write("", "-" * 78, *last[-90:])
        self.write("", "the end: status %s, after %d seconds" % (self.status, time.time() - start))
        self.never = [q for q in self.questions if not q.used and not q.maybe]
        return self.status
