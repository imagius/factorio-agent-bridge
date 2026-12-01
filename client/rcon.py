"""Source RCON client for the Factorio sandbox + helpers for the magius bridge.

Usage from scripts:
    import rcon
    rc = rcon.Rcon()
    print(rc.json('state'))
"""
import json
import os
import socket
import struct
import time

# Connection is configured by environment so the client works anywhere:
#   FACTORIO_RCON_HOST           default 127.0.0.1
#   FACTORIO_RCON_PORT           default 25575
#   FACTORIO_RCON_PASSWORD       password, or
#   FACTORIO_RCON_PASSWORD_FILE  a file holding it (default ~/.factorio/rcon.pass)
HOST = os.environ.get("FACTORIO_RCON_HOST", "127.0.0.1")
PORT = int(os.environ.get("FACTORIO_RCON_PORT", "25575"))
PASSWORD = os.environ.get("FACTORIO_RCON_PASSWORD")
PASSWORD_FILE = os.path.expanduser(
    os.environ.get("FACTORIO_RCON_PASSWORD_FILE", "~/.factorio/rcon.pass"))


class RconError(Exception):
    pass


class Rcon:
    def __init__(self, host=HOST, port=PORT, password=None, timeout=30):
        self.host, self.port = host, port
        self.timeout = timeout
        self.password = password or PASSWORD or open(PASSWORD_FILE).read().strip()
        self.sock = None
        self._id = 0
        self.connect()

    # --- transport -------------------------------------------------------
    def connect(self):
        self.sock = socket.create_connection((self.host, self.port), timeout=self.timeout)
        self.sock.settimeout(self.timeout)
        self._send(3, self.password)
        typ, body = self._recv()
        if typ == -1:
            raise RconError("auth failed")
        # Factorio needs a couple of commands before it is chatty
        self._first = True

    def _send(self, typ, body):
        self._id += 1
        payload = struct.pack("<ii", self._id, typ) + body.encode("utf-8") + b"\x00\x00"
        self.sock.sendall(struct.pack("<i", len(payload)) + payload)
        return self._id

    def _recv_exact(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.sock.recv(n - len(buf))
            if not chunk:
                raise RconError("connection closed")
            buf += chunk
        return buf

    def _recv(self):
        size = struct.unpack("<i", self._recv_exact(4))[0]
        data = self._recv_exact(size)
        rid, typ = struct.unpack("<ii", data[:8])
        body = data[8:-2].decode("utf-8", "replace")
        return typ, body

    # --- commands --------------------------------------------------------
    def _drain(self, first_timeout=15.0, gap=1.5):
        """Read one response, then any continuation packets until a quiet gap."""
        out = ""
        self.sock.settimeout(first_timeout)
        try:
            _, body = self._recv()
        except socket.timeout:
            return out
        out += body
        self.sock.settimeout(gap)
        while True:
            try:
                _, body = self._recv()
            except socket.timeout:
                break
            out += body
        self.sock.settimeout(self.timeout)
        return out

    def cmd(self, command, retries=3, delay=1.0):
        last = None
        for attempt in range(retries):
            try:
                self._send(2, command)
                text = self._drain()
                if "Using Lua console commands will disable achievements" in text:
                    self._send(2, command)
                    text = self._drain()
                return text
            except (socket.timeout, OSError, RconError) as e:
                last = e
                time.sleep(delay * (attempt + 1))
                try:
                    self.connect()
                except Exception:
                    pass
        raise RconError(f"command failed after retries: {last}")

    def lua(self, code):
        """Run a Lua chunk, printing the value of the expression via rcon.print."""
        out = self.cmd("/c " + code)
        return out.strip()

    def call(self, fn, *args):
        """Call a magius bridge function and return parsed JSON (or raw text)."""
        def lit(a):
            if a is None:
                return "nil"
            if isinstance(a, bool):
                return "true" if a else "false"
            if isinstance(a, (int, float)):
                return repr(a)
            if isinstance(a, str):
                return json.dumps(a)
            if isinstance(a, (list, tuple)):
                return "{" + ", ".join(lit(x) for x in a) + "}"
            if isinstance(a, dict):
                inner = ", ".join(f"[{lit(k)}] = {lit(v)}" for k, v in a.items())
                return "{" + inner + "}"
            raise TypeError(type(a))

        argstr = (", " if args else "") + ", ".join(lit(a) for a in args)
        code = (
            'local ok, r = pcall(remote.call, "magius", %s%s) '
            "if not ok then rcon.print('ERR: '..tostring(r)) "
            "elseif type(r) == 'table' then rcon.print(helpers.table_to_json(r)) "
            "else rcon.print('STR:'..tostring(r)) end"
            % (json.dumps(fn), argstr)
        )
        text = self.lua(code)
        if text.startswith("ERR: "):
            raise RconError(text)
        if text.startswith("STR:"):
            return text[4:]
        try:
            return json.loads(text)
        except json.JSONDecodeError:
            return text

    def json(self, fn, *args):
        return self.call(fn, *args)

    def save(self, name="coop"):
        return self.cmd("/server-save")

    def close(self):
        try:
            self.sock.close()
        except Exception:
            pass


if __name__ == "__main__":
    rc = Rcon()
    print(json.dumps(rc.call("state"), indent=1))
