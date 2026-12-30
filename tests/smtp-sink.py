#!/usr/bin/env python3
"""A small SMTP server that takes every message and writes it to a folder: in
the install tests (MAIA_TEST_DELIVERY=server), the mail server that filtered
mail goes on to.

    smtp-sink.py PORT FOLDER

It listens on 127.0.0.1:PORT. Each message is FOLDER/N.eml, with the
envelope's recipients in an X-Sink-Rcpt header at its top."""
import os, socketserver, sys

port, folder = int(sys.argv[1]), sys.argv[2]
os.makedirs(folder, exist_ok=True)

class Handler(socketserver.StreamRequestHandler):
    def say(self, line):
        self.wfile.write((line + "\r\n").encode())
        self.wfile.flush()

    def handle(self):
        self.say("220 sink.test ESMTP sink")
        rcpts = []
        while True:
            line = self.rfile.readline()
            if not line:
                return
            cmd = line.decode("utf-8", "replace").strip()
            verb = cmd.split(" ", 1)[0].upper()
            if verb in ("EHLO", "HELO"):
                self.say("250-sink.test")
                self.say("250 8BITMIME")
            elif verb == "MAIL":
                rcpts = []
                self.say("250 2.1.0 Ok")
            elif verb == "RCPT":
                rcpts.append(cmd.split(":", 1)[1].strip().strip("<>").split(">")[0])
                self.say("250 2.1.5 Ok")
            elif verb == "DATA":
                self.say("354 End data with <CR><LF>.<CR><LF>")
                body = []
                while True:
                    l = self.rfile.readline()
                    if not l or l in (b".\r\n", b".\n"):
                        break
                    body.append(l[1:] if l.startswith(b"..") else l)
                n = len(os.listdir(folder)) + 1
                with open(os.path.join(folder, "%d.eml" % n), "wb") as f:
                    f.write(("X-Sink-Rcpt: %s\r\n" % ", ".join(rcpts)).encode())
                    f.writelines(body)
                self.say("250 2.0.0 Ok: queued as %d" % n)
            elif verb == "QUIT":
                self.say("221 2.0.0 Bye")
                return
            else:
                self.say("250 2.0.0 Ok")

class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True

Server(("127.0.0.1", port), Handler).serve_forever()
