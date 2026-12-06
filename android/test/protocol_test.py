"""Independent client for DPB v1 (stands in for the iPhone) run against the real Kotlin server core."""
import hashlib, hmac, json, os, socket, struct, subprocess, sys, time, uuid
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

CODE = "ABCDEFGHJKMNPQRSTVWX"
classpath = sys.argv[1]
results = []

def check(name, ok):
    results.append(ok)
    print(("PASS " if ok else "FAIL ") + name)

def hkdf(ikm, salt, info):
    prk = hmac.new(salt, ikm, hashlib.sha256).digest()
    return hmac.new(prk, info + b"\x01", hashlib.sha256).digest()

class Client:
    def __init__(self, port, code=CODE):
        self.s = socket.create_connection(("127.0.0.1", port), timeout=5)
        hello = self.read(20)
        assert hello[:4] == b"DPB1"
        mine = os.urandom(16)
        self.s.sendall(mine)
        salt = hello[4:] + mine
        self.tx = AESGCM(hkdf(code.encode(), salt, b"DPB1 c2s"))
        self.rx = AESGCM(hkdf(code.encode(), salt, b"DPB1 s2c"))
        self.n = self.m = 0
        self.last_frame = None
        self.send(type="hello", name="test")

    def read(self, n):
        data = b""
        while len(data) < n:
            chunk = self.s.recv(n - len(data))
            if not chunk:
                raise ConnectionError("closed")
            data += chunk
        return data

    def send(self, **msg):
        sealed = self.tx.encrypt(b"\0" * 4 + self.n.to_bytes(8, "big"), json.dumps(msg).encode(), None)
        self.n += 1
        self.last_frame = struct.pack(">I", len(sealed)) + sealed
        self.s.sendall(self.last_frame)

    def recv(self):
        length = struct.unpack(">I", self.read(4))[0]
        plain = self.rx.decrypt(b"\0" * 4 + self.m.to_bytes(8, "big"), self.read(length), None)
        self.m += 1
        return json.loads(plain)

    def until(self, kind):
        seen = []
        while True:
            msg = self.recv()
            seen.append(msg)
            if msg["type"] == kind:
                return seen

    def closed(self):
        try:
            self.recv()
            return False
        except (ConnectionError, ConnectionResetError):
            return True

proc = subprocess.Popen(["java", "-cp", classpath, "ServerMainKt"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

def line():
    while True:
        value = proc.stdout.readline().strip()
        if value.startswith(("PORT", "OK")):
            return value

def publish(text):
    proc.stdin.write("publish " + text + "\n")
    proc.stdin.flush()
    line()

try:
    port = int(line().split()[1])
    publish("offline-message")                      # arrives while no client is connected
    c = Client(port)
    c.until("welcome"); c.until("status")
    check("pairing with correct code", True)
    c.send(type="sync", since=0)
    got = c.until("sync.done")
    check("offline message delivered on sync", [m["data"]["body"] for m in got if m["type"] == "event"] == ["offline-message"])
    publish("live پیام فارسی " + "x" * 600)
    live = c.recv()
    check("live push, UTF-8 and long text", live["type"] == "event" and "پیام فارسی" in live["data"]["body"] and len(live["data"]["body"]) > 600)
    publish("offline-message"); c.send(type="ping")
    check("duplicate event not re-delivered", c.recv()["type"] == "pong")

    cmd = str(uuid.uuid4())
    for _ in range(2):
        c.send(type="sms.send", id=cmd, to="+989120000000", body="hi", ts=int(time.time() * 1000))
    r1, r2 = c.recv(), c.recv()
    c.send(type="status.get")
    check("repeated command id executes once", r1["ok"] and r2.get("duplicate") is True and c.recv()["executed"] == 1)
    c.send(type="call.dial", id=str(uuid.uuid4()), number="1", ts=int((time.time() - 3600) * 1000))
    check("stale command refused", c.recv()["code"] == "expired")

    c.s.close(); publish("while-disconnected")
    c2 = Client(port); c2.until("status")
    c2.send(type="sync", since=live["seq"])
    got = [m["data"]["body"] for m in c2.until("sync.done") if m["type"] == "event"]
    check("reconnect receives only missed events", got == ["while-disconnected"])
    c2.send(type="sync", since=9999)
    check("client ahead of server gets full resync", len([m for m in c2.until("sync.done") if m["type"] == "event"]) == 3)

    c2.send(type="contacts.get", hash="")
    items, parts = [], 0
    while True:
        m = c2.recv()
        if m["type"] == "contacts":
            items += m["items"]; parts += 1; h = m["hash"]
            if m["part"] == m["parts"] - 1: break
    check("contacts arrive in chunks, Persian intact", len(items) == 250 and parts == 3 and items[0]["n"].startswith("مخاطب"))
    c2.send(type="contacts.get", hash=h)
    while True:
        m = c2.recv()
        if m["type"] != "event": break
    check("unchanged contacts are not resent", m["type"] == "contacts.same")
    c2.send(type="ussd.send", id=str(uuid.uuid4()), code="*140#", ts=int(time.time() * 1000))
    check("ussd command accepted", c2.until("result")[-1]["ok"] is True)

    check("wrong pairing code rejected", Client(port, "0" * 20).closed())

    c3 = Client(port); c3.until("status")
    c3.send(type="ping"); c3.recv()
    c3.s.sendall(c3.last_frame)
    check("replayed frame closes connection", c3.closed())

    raw = socket.create_connection(("127.0.0.1", port), timeout=5)
    raw.recv(20); raw.sendall(os.urandom(16) + struct.pack(">I", 10_000_000))
    check("oversized unauthenticated frame rejected", raw.recv(1) == b"")
finally:
    proc.kill()

print(f"{len(results)} tests, {results.count(False)} failures")
sys.exit(0 if all(results) else 1)
