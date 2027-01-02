#!/usr/bin/env python3
"""imap-stand-in.py PORT PASSWORD LOG NAME...: an IMAP server that knows how to
log in and nothing else, for the test of Maia's login page. The names given may
log in with PASSWORD, in upper or lower case, as Dovecot has it. What each login
was for goes to LOG, a line each."""
import re
import socketserver
import sys

port, password, log = int(sys.argv[1]), sys.argv[2], sys.argv[3]
names = {n.lower() for n in sys.argv[4:]}


class Session(socketserver.StreamRequestHandler):
    def say(self, text):
        self.wfile.write(text.encode() + b"\r\n")

    def word(self, rest):
        """the next argument: an atom, a "quoted string" or a {literal}"""
        rest = rest.lstrip(" ")
        m = re.match(r'"((?:[^"\\]|\\.)*)"(.*)$', rest, re.S)
        if m:
            return re.sub(r"\\(.)", r"\1", m.group(1)), m.group(2)
        m = re.match(r"\{(\d+)(\+?)\}$", rest)
        if m:
            if not m.group(2):
                self.say("+ go on")
            text = self.rfile.read(int(m.group(1))).decode()
            return text, self.rfile.readline().decode().rstrip("\r\n")
        text, _, rest = rest.partition(" ")
        return text, rest

    def handle(self):
        self.say("* OK a stand-in for an IMAP server")
        for line in self.rfile:
            tag, _, rest = line.decode().rstrip("\r\n").partition(" ")
            command, _, rest = rest.partition(" ")
            command = command.upper()
            if command == "CAPABILITY":
                self.say("* CAPABILITY IMAP4rev1")
                self.say(tag + " OK")
            elif command == "LOGIN":
                name, rest = self.word(rest)
                given, rest = self.word(rest)
                with open(log, "a") as f:
                    f.write(name + "\n")
                good = name.lower() in names and given == password
                self.say(tag + (" OK" if good else " NO [AUTHENTICATIONFAILED] Authentication failed."))
            elif command == "LOGOUT":
                self.say("* BYE")
                self.say(tag + " OK")
                return
            else:
                self.say(tag + " BAD")


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


Server(("127.0.0.1", port), Session).serve_forever()
