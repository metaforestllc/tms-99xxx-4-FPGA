#!/usr/bin/env python3
"""simdrv - drive sim990 on a pseudo-terminal, expect-style.

Lets a test script wait for output instead of sleeping, type at a
controlled rate, and break into sim990's command mode with SIGINT.

    from simdrv import Sim
    s = Sim(["sim990", "-m", "12", "-c", "v6.cfg"], log="run.log")
    s.expect("Year:"); s.send("2026\r")
    ...
    s.interrupt()            # SIGINT -> sim990 command prompt
    s.send("i\r")            # last 60 instructions
"""
import os, pty, re, select, signal, time

class Timeout(Exception):
    pass

class Sim:
    def __init__(self, argv, log=None, cwd=None):
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            if cwd:
                os.chdir(cwd)
            os.execvp(argv[0], argv)
        self.buf = ""          # unread output
        self.all = ""          # everything seen
        self.log = open(log, "w") if log else None

    def _read(self, timeout):
        r, _, _ = select.select([self.fd], [], [], timeout)
        if not r:
            return False
        try:
            data = os.read(self.fd, 65536).decode("latin-1")
        except OSError:
            raise EOFError("sim990 exited")
        if not data:
            raise EOFError("sim990 exited")
        data = data.replace("\r", "")
        self.buf += data
        self.all += data
        if self.log:
            self.log.write(data); self.log.flush()
        return True

    def expect(self, pattern, timeout=30):
        """Wait until regex `pattern` appears; consume output through it."""
        rx = re.compile(pattern)
        end = time.time() + timeout
        while True:
            m = rx.search(self.buf)
            if m:
                self.buf = self.buf[m.end():]
                return m
            left = end - time.time()
            if left <= 0:
                raise Timeout("waiting for %r; last output: %r"
                              % (pattern, self.buf[-300:]))
            self._read(min(left, 0.5))

    def drain(self, quiet=0.5, limit=5):
        """Read until output has been quiet for `quiet` seconds."""
        end = time.time() + limit
        while time.time() < end and self._read(quiet):
            pass
        out, self.buf = self.buf, ""
        return out

    def send(self, text, char_delay=0.0):
        if char_delay:
            for ch in text:
                os.write(self.fd, ch.encode("latin-1")); time.sleep(char_delay)
        else:
            os.write(self.fd, text.encode("latin-1"))

    def interrupt(self):
        os.kill(self.pid, signal.SIGINT)

    def close(self):
        try:
            os.kill(self.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        try:
            os.waitpid(self.pid, 0)
        except ChildProcessError:
            pass
