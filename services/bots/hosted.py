"""Uplink hosted jobs. Single SQLite writer, a bounded scheduler and a private HTTP listener."""
import base64
import hashlib
import http.server
import json
import os
import re
import secrets
import sqlite3
import http.client
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import deque
from contextlib import closing
from pathlib import Path
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, utils
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

NAME = "Old School RuneScape"
PROVIDER = "oldschoolrunescape"
MAX_LEASE = 30 * 86400
MAX_JOBS = 100
MAX_PLAYERS = 250
MAX_EVENTS = 256
PATH = "/bots/v1/"
DOMAIN = b"uplink hosted job v1\n"
BOX = b"uplink hosted card v1\n"
DAY = 86400
CURVE = ec.SECP256R1()


class Refused(Exception):
    def __init__(self, status=400):
        self.status = status


def check(value, status=400):
    if not value:
        raise Refused(status)


def compact(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode()


def digest(b):
    return hashlib.sha256(b).digest()


def pub(key):
    return key.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.CompressedPoint)


def point(text):
    check(isinstance(text, str) and re.fullmatch(r"0[23][0-9a-f]{64}", text))
    return ec.EllipticCurvePublicKey.from_encoded_point(CURVE, bytes.fromhex(text))


def ident(text):
    return digest(bytes.fromhex(text)).hex()[:32]


def sign(key, data):
    r, s = utils.decode_dss_signature(key.sign(data, ec.ECDSA(hashes.SHA256())))
    return r.to_bytes(32, "big") + s.to_bytes(32, "big")


def verify(key, data, sig):
    check(isinstance(sig, str) and re.fullmatch("[a-f0-9]{128}", sig), 403)
    der = utils.encode_dss_signature(int(sig[:64], 16), int(sig[64:], 16))
    point(key).verify(der, data, ec.ECDSA(hashes.SHA256()))


def handle(value):
    check(isinstance(value, str) and re.fullmatch("[a-f0-9]{32}", value))
    return value


def verify_grant(d, owner, agent, now):
    check(set(d) == {"aid", "ak", "an", "pid", "pk", "pn", "sp", "h", "at", "ex", "s"})
    check(d["pk"] == owner and d["pid"] == ident(owner) and d["ak"] == agent and d["aid"] == ident(agent))
    check(d["an"] == NAME and d["h"] == "green" and d["pn"] == "Space member")
    check(isinstance(d["sp"], list) and len(d["sp"]) == 1)
    handle(d["sp"][0])
    start, end = d["at"], d["ex"]
    check(type(start) is int and type(end) is int and now - 300 <= start / 1000 <= now + 120)
    check(now < end / 1000 <= start / 1000 + MAX_LEASE)
    verify(owner, compact(["uplink-agent-delegation v2", d["aid"], agent, NAME, "custom", "green",
                           d["pid"], owner, d["pn"], 0, [], d["sp"], start, end]), d["s"])


def player_key(name):
    check(isinstance(name, str) and re.fullmatch(r"[a-zA-Z0-9 _-]{1,12}", name) and name.strip() == name)
    key = re.sub("[-_ ]+", " ", name.lower()).strip()
    check(key)
    return key


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


class Throttle(Exception):
    pass


def lookup(name):
    url = "https://secure.runescape.com/m=hiscore_oldschool/index_lite.json?" + urllib.parse.urlencode({"player": name})
    req = urllib.request.Request(url, headers={"User-Agent": "UplinkProgress/1.2 (https://github.com/UplinkMessenger/team-plugins/issues)",
                                              "Accept": "application/json"})
    try:
        with urllib.request.build_opener(NoRedirect()).open(req, timeout=9) as response:
            raw = response.read(262145)
    except urllib.error.HTTPError as e:
        if e.code in (429, 503):
            seconds = e.headers.get("Retry-After", "")
            raise Throttle(min(86400, max(300, int(seconds) if seconds.isdigit() and len(seconds) <= 7 else 900))) from None
        if e.code == 404:
            return None
        raise
    check(len(raw) <= 262144)
    data = json.loads(raw)
    check(player_key(data.get("name", name)) == player_key(name))
    levels, xp, total = {}, {}, None
    for it in data["skills"]:
        skill, level, score = it["name"], it["level"], it["xp"]
        if type(level) is not int or type(score) is not int:
            continue
        if skill == "Overall":
            if 0 < level < 10000:
                total = level
        elif re.fullmatch("[A-Za-z][A-Za-z ]{0,31}", skill) and 1 <= level <= 99 and 0 <= score <= 200000000:
            check(skill not in levels)
            levels[skill], xp[skill] = level, score
    check(0 < len(levels) <= 48)
    return levels, xp, total


def card(name, gains, xp, total, now):
    gains.sort(key=lambda g: -g[2])
    skill, before, level = gains[0]
    single = len(gains) == 1
    url = "https://secure.runescape.com/m=hiscore_oldschool/hiscorepersonal?" + urllib.parse.urlencode({"user1": name})
    amount = sum(c - b for _, b, c in gains)
    lines = [f"{a}  ·  {b} to {c}" for a, b, c in gains[:7]]
    if len(gains) > 7:
        lines.append(f"And {len(gains) - 7} more")
    if single and level == 92:
        lines = [f"Up from level {before} · Halfway to 99 by XP"]
    fields = []
    if single:
        fields.append({"n": "Skill XP", "v": f"{xp[skill]:,}"})
        if level < 99 and xp[skill] < 13034431:
            fields.append({"n": "XP to 99", "v": f"{13034431 - xp[skill]:,}"})
    else:
        fields.append({"n": "Skills up", "v": str(len(gains))})
    if total:
        fields.append({"n": "Total level", "v": f"{total:,}"})
    return {"k": "osrs.level", "c": "#f3c451" if level == 99 else "#64ce9d", "u": url,
            "ti": f"{name} reached {level} {skill}" if single or level == 99 else f"{name} gained {amount} levels",
            "ds": "\n".join(lines), "fl": fields, "ac": [{"l": "View Hiscores", "u": url}],
            "ft": NAME + " · Checked " + time.strftime("%H:%M UTC", time.gmtime(now))}


def frame_bytes(value):
    # Native spaces/seals.rs uses sorted JSON and \u00xx for all control characters.
    def ordered(x):
        if isinstance(x, dict):
            return {k: ordered(x[k]) for k in sorted(x)}
        if isinstance(x, list):
            return [ordered(i) for i in x]
        return x
    return compact(ordered(value)).replace(b"\\n", b"\\u000a")


def publish(job, agent, post, now):
    d = json.loads(job["paper"])
    aid, room, at = d["aid"], job["room"], int(now * 1000)
    mid = secrets.token_hex(16)
    binding = compact(["uplink-agent-msg-bind v1", room, mid, at, aid, d["pid"], d["s"]])
    frame = {"id": mid, "n": NAME + " (via Space member)", "at": at, "em": [post]}
    words = b"uplink-space msg v1\n" + b"".join(len(v).to_bytes(2, "big") + v.encode() for v in [room, aid])
    seal = sign(agent, words + digest(frame_bytes(frame)) + digest(b'{"mn":[],"w":""}'))
    packet = dict(frame, t="msg", x=post["ti"], w="", ag={"d": d, "ms": sign(agent, binding).hex()},
                  sl=base64.b64encode(pub(agent) + seal).decode())
    # Each record gets its own ephemeral sender key. The recipient private key
    # exists only in the encrypted Space. Bind the job, room and sequence.
    seq = job["seq"] + 1
    aad = BOX + compact([aid, room, seq])
    sender = ec.generate_private_key(CURVE)
    secret = sender.exchange(ec.ECDH(), point(job["recipient"]))
    key = HKDF(algorithm=hashes.SHA256(), length=32, salt=digest(aad), info=BOX).derive(secret)
    nonce = os.urandom(12)
    wire = pub(sender) + nonce + AESGCM(key).encrypt(nonce, compact(packet), aad)
    return seq, base64.b64encode(wire).decode()

class Jobs:
    def __init__(self, path, master, fetch=lookup, clock=time.time):
        self.path, self.fetch, self.clock = path, fetch, clock
        self.store = AESGCM(master)
        self.throttle = 0
        with closing(self.db()) as db:
            db.executescript("""
              PRAGMA journal_mode=WAL;
              PRAGMA secure_delete=ON;
              CREATE TABLE IF NOT EXISTS jobs(
                id TEXT PRIMARY KEY, owner TEXT, private BLOB, expires INTEGER,
                room TEXT, recipient TEXT, paper TEXT, seq INTEGER DEFAULT 0, version INT DEFAULT 0);
              CREATE TABLE IF NOT EXISTS players(
                id TEXT, name TEXT, levels TEXT, due INTEGER, PRIMARY KEY(id,name));
              CREATE TABLE IF NOT EXISTS events(
                id TEXT, seq INTEGER, at INTEGER, wire TEXT, PRIMARY KEY(id,seq));
              CREATE TABLE IF NOT EXISTS seen(hash TEXT PRIMARY KEY, until INTEGER);
            """)

    def db(self):
        db = sqlite3.connect(self.path, timeout=3)
        db.row_factory = sqlite3.Row
        db.execute("PRAGMA secure_delete=ON")
        db.execute("PRAGMA max_page_count=65536")
        return db

    def wrap(self, label, data):
        nonce = os.urandom(12)
        return nonce + self.store.encrypt(nonce, data, label.encode())

    def unwrap(self, label, data):
        return self.store.decrypt(data[:12], data[12:], label.encode())

    def signer(self, job):
        data = self.unwrap("agent/" + job["id"], job["private"])
        return serialization.load_der_private_key(data, password=None)

    def cleanup(self):
        now = self.clock()
        with closing(self.db()) as db, db:
            db.execute("DELETE FROM players WHERE id IN (SELECT id FROM jobs WHERE expires<=?)", (now,))
            db.execute("DELETE FROM jobs WHERE expires<=?", (now,))
            db.execute("DELETE FROM seen WHERE until<=?", (now,))
            db.execute("DELETE FROM events WHERE at<=?", (now - MAX_LEASE,))

    def command(self, action, body):
        now = int(self.clock())
        if action == "read":
            aid, after = handle(body["id"]), body["after"]
            check(type(after) is int and 0 <= after < 2**53)
            with closing(self.db()) as db:
                rows = db.execute("SELECT seq,wire FROM events WHERE id=? AND seq>? ORDER BY seq LIMIT 16", (aid, after))
                active = db.execute("SELECT 1 FROM jobs WHERE id=? AND expires>?", (aid, now)).fetchone() is not None
                return {"events": [[r[0], r[1]] for r in rows], "active": active}
        check(action in ("prepare", "attach", "roster", "stop"), 404)
        raw = body["request"]
        check(isinstance(raw, str))
        request = json.loads(raw)
        owner = request["owner"]
        check(request["action"] == action and type(request["at"]) is int and abs(now - request["at"]) < 180, 403)
        check(request["provider"] == PROVIDER)
        handle(request["nonce"])
        verify(owner, DOMAIN + raw.encode(), body["sig"])
        with closing(self.db()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            db.execute("DELETE FROM seen WHERE until<=?", (now,))
            if not db.execute("INSERT OR IGNORE INTO seen VALUES (?,?)", (digest(raw.encode()), now + 370)).rowcount:
                raise Refused(409)
            if action == "prepare":
                check(db.execute("SELECT count(*) FROM events").fetchone()[0] < 24000, 429)
                check(db.execute("SELECT count(*) FROM jobs WHERE owner=?", (owner,)).fetchone()[0] < 3, 429)
                check(db.execute("SELECT count(*) FROM jobs").fetchone()[0] < MAX_JOBS, 429)
                key = ec.generate_private_key(CURVE)
                private = key.private_bytes(serialization.Encoding.DER, serialization.PrivateFormat.PKCS8, serialization.NoEncryption())
                public = pub(key).hex()
                db.execute("INSERT INTO jobs(id,owner,private,expires) VALUES(?,?,?,?)",
                           (ident(public), owner, self.wrap("agent/" + ident(public),private), now+600))
                return {"agent": public}
            aid = handle(request["id"])
            job = db.execute("SELECT * FROM jobs WHERE id=? AND owner=?", (aid, owner)).fetchone()
            if action == "stop":
                if job:
                    db.execute("DELETE FROM players WHERE id=?", (aid,))
                    db.execute("DELETE FROM jobs WHERE id=?", (aid,))
                return {"ok": True}
            check(job and job["expires"] > now, 404)
            if action == "attach":
                check(job["paper"] is None, 409)
                d = request["grant"]
                verify_grant(d, owner, pub(self.signer(job)).hex(), now)
                room = handle(request["room"])
                point(request["recipient"])
                check(not db.execute("SELECT 1 FROM jobs WHERE owner=? AND room=? AND paper IS NOT NULL", (owner, room)).fetchone(), 409)
                db.execute("UPDATE jobs SET room=?,recipient=?,paper=?,expires=? WHERE id=?",
                           (room, request["recipient"], compact(d), d["ex"]//1000, aid))
            else:
                check(job["paper"] is not None, 409)
            roster = request["players"]
            check(isinstance(roster, list) and 1 <= len(roster) <= 25)
            names = {player_key(n): n for n in roster}
            check(len(names) == len(roster))
            old = {player_key(self.unwrap("name/" + aid,r[0]).decode()):r[0] for r in db.execute("SELECT name FROM players WHERE id=?", (aid,))}
            check(len(names.keys()-old.keys()) <= 5)
            check(db.execute("SELECT count(*) FROM players").fetchone()[0] + len(names)-len(old) <= MAX_PLAYERS, 429)
            for k in old.keys()-names.keys():
                db.execute("DELETE FROM players WHERE id=? AND name=?", (aid, old[k]))
            for k in names.keys()-old.keys():
                db.execute("INSERT INTO players VALUES(?,?,NULL,?)", (aid, self.wrap("name/" + aid, names[k].encode()), now))
            db.execute("UPDATE jobs SET version=version+1 WHERE id=?", (aid,))
            return {"ok": True}

    def tick(self):
        now = int(self.clock())
        if now < self.throttle:
            return
        with closing(self.db()) as db:
            item = db.execute("""SELECT players.*,jobs.version FROM players JOIN jobs USING(id)
                               WHERE due<=? AND expires>? ORDER BY due,players.rowid LIMIT 1""", (now,now)).fetchone()
            if not item:
                return
            aid, stored = item["id"], item["name"]
            name = self.unwrap("name/" + aid,stored).decode()
            label = "levels/" + aid + "/" + name
            try:
                result = self.fetch(name)
                retry = 3600 if result is None else 300
            except Throttle as error:
                self.throttle = now + error.args[0]
                return
            except (OSError, KeyError, ValueError, TypeError, Refused, http.client.HTTPException):
                result, retry = None, 120
            now = int(self.clock())
            with db:
                db.execute("BEGIN IMMEDIATE")
                job = db.execute("SELECT * FROM jobs WHERE id=? AND expires>? AND version=?", (aid, now, item["version"])).fetchone()
                if not job:
                    return
                db.execute("UPDATE players SET due=? WHERE id=? AND name=?", (now+retry,aid,stored))
                if not result:
                    return
                levels, xp, total = result
                prior = json.loads(self.unwrap(label,item["levels"])) if item["levels"] else {}
                gains = [(s, prior[s], lv) for s,lv in levels.items() if s in prior and lv > prior[s]]
                if gains:
                    seq, wire = publish(job, self.signer(job), card(name, gains, xp, total, now), now)
                    db.execute("INSERT INTO events VALUES(?,?,?,?)", (aid,seq,now,wire))
                    db.execute("UPDATE jobs SET seq=? WHERE id=?", (seq,aid))
                    db.execute("DELETE FROM events WHERE id=? AND seq<=?", (aid,seq-MAX_EVENTS))
                for skill, lv in levels.items():
                    prior[skill] = max(prior.get(skill,0), lv)
                db.execute("UPDATE players SET levels=? WHERE id=? AND name=?", (self.wrap(label,compact(prior)),aid,stored))


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def setup(self):
        super().setup()
        self.connection.settimeout(6)

    def reply(self, status, payload):
        data = compact(payload)
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == PATH+"health":
            self.reply(200, {"service":"uplink-bots","version":1})
        else:
            self.reply(404, {})

    def do_POST(self):
        try:
            check(self.path.startswith(PATH), 404)
            action = self.path[len(PATH):]
            check("Transfer-Encoding" not in self.headers and self.headers.get_content_type() == "application/json")
            size = int(self.headers.get("Content-Length",0))
            check(0 < size <= 8192, 413)
            now = time.monotonic()
            address = self.headers.get("X-Uplink-Client", self.client_address[0])
            check(self.server.admit(address, now, action), 429)
            body = json.loads(self.rfile.read(size))
            check(isinstance(body, dict))
            result = self.server.jobs.command(action,body)
        except Refused as error:
            return self.reply(error.status,{})
        except InvalidSignature:
            return self.reply(403,{})
        except (KeyError, ValueError, TypeError, UnicodeError, RecursionError, OverflowError, IndexError):
            return self.reply(400,{})
        except sqlite3.Error:
            return self.reply(503,{})
        self.reply(200, result)


class Service(http.server.HTTPServer):
    def __init__(self, port, jobs):
        self.jobs, self.hits = jobs, {}
        super().__init__(("127.0.0.1",port), Handler)

    def admit(self, address, now, action):
        limits = {"read":360, "prepare":8, "stop":60}
        category = action if action in limits else "other"
        if len(self.hits) >= 8192:
            self.hits = {k:v for k,v in self.hits.items() if v and v[-1] > now-60}
        if len(self.hits) >= 8192:
            return False
        q = self.hits.setdefault((address,category), deque())
        while q and q[0] <= now-60:
            q.popleft()
        if len(q) >= limits.get(category,30):
            return False
        q.append(now)
        return True


def run():
    os.umask(0o077)
    master = (Path(os.environ["CREDENTIALS_DIRECTORY"]) / "store.key").read_bytes()
    jobs = Jobs("jobs.db", master)
    jobs.cleanup()
    web = Service(18804,jobs)
    listener = threading.Thread(target=web.serve_forever, daemon=True)
    listener.start()
    for i in range(2**62):
        if not listener.is_alive():
            raise RuntimeError("Listener stopped")
        if i % 300 == 0:
            jobs.cleanup()
        jobs.tick()
        time.sleep(1)


if __name__ == "__main__":
    run()
