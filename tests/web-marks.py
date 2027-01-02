#!/usr/bin/env python3
"""web-marks.py NAME: reads one of Maia's pages from standard input and says
where text that was planted in the database became part of the page's HTML
instead of being shown as text. For tests/web-pages.sh, which plants marks like

    sender<i7tag>"i7dq'i7sq

A page that escapes what it prints has no element <i7tag>, and no attribute
that begins with i7dq or i7sq. In a script, or in an attribute that holds one,
a mark must not end the string that it is in. Exit code: 1 when it found any.
"""
import re
import sys
from html.parser import HTMLParser


class Marks(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.found = []
        self.script = False

    def said(self, what):
        line = self.getpos()[0]
        text = self.lines[line - 1].strip()
        self.found.append("%s (line %d: %s)" % (what, line, text[:150]))

    def handle_starttag(self, tag, attrs):
        if tag.startswith("i7tag"):
            self.said("an element")
        for name, value in attrs:
            if name.lstrip("\"'").startswith(("i7dq", "i7sq")):
                self.said("an attribute of <%s>" % tag)
            if name.startswith("on") or (value or "").strip().lower().startswith("javascript:"):
                self.code(value or "", "the script in <%s %s>" % (tag, name))
        self.script = tag == "script"

    handle_startendtag = handle_starttag

    def handle_endtag(self, tag):
        if tag == "script":
            self.script = False

    def handle_data(self, data):
        if self.script:
            self.code(data, "a script")

    def code(self, text, where):
        # (what a string has in it is of no interest, only what is outside)
        outside = re.sub(r"""'(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*\"""", "''", text, flags=re.S)
        if "i7" in outside:
            self.said(where)


page = sys.stdin.buffer.read().decode("utf-8", "replace")
marks = Marks()
marks.lines = page.split("\n") + [""]
marks.feed(page)
marks.close()
for what in marks.found:
    print("%s: %s" % (sys.argv[1], what))
sys.exit(1 if marks.found else 0)
