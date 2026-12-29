import json
import os
from pathlib import Path
import sqlite3
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "services/bots"))
import hosted as b


class BotTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = tmp.name + "/store.db"
        self.master = os.urandom(32)
        self.owner = b.ec.generate_private_key(b.CURVE)
        self.public = b.pub(self.owner).hex()
        self.time = 1800000000
        self.level = 90
        self.calls = 0
        self.restart()
        self.agent = self.command("prepare")["agent"]
        self.job = b.ident(self.agent)
        self.room = "a"*32
        self.space = "b"*32
        self.recipient = b.ec.generate_private_key(b.CURVE)

    def restart(self):
        self.jobs = b.Jobs(self.path, self.master, self.lookup, lambda: self.time)

    def lookup(self, name):
        self.calls += 1
        return {"Fishing":self.level}, {"Fishing":6500000}, 1880

    def envelope(self, action, signer=None, **values):
        key = signer or self.owner
        raw = b.compact(dict(action=action,provider=b.PROVIDER,at=self.time,owner=b.pub(key).hex(),
                             nonce=b.secrets.token_hex(16),**values))
        return {"request":raw.decode(),"sig":b.sign(key, b.DOMAIN + raw).hex()}

    def command(self, action, signer=None, **data):
        return self.jobs.command(action, self.envelope(action,signer,**data))

    def attach(self, **overrides):
        d = dict(aid=self.job,ak=self.agent,an=b.NAME,h="green",pk=self.public,pid=b.ident(self.public),
                 pn="Space member",sp=[self.space],at=self.time*1000,ex=(self.time+86400)*1000)
        d["s"] = b.sign(self.owner,b.compact(["uplink-agent-delegation v2",self.job,self.agent,b.NAME,"custom",
                "green",d["pid"],self.public,d["pn"],0,[],d["sp"],d["at"],d["ex"]])).hex()
        d.update(overrides)
        self.command("attach", id=self.job, room=self.room, recipient=b.pub(self.recipient).hex(),grant=d,players=["Rune Finch"])

    def read(self):
        return self.jobs.command("read",dict(id=self.job,after=0))

    def test_scope_replay_and_management(self):
        for invalid in [dict(sp=[]),dict(sp=[self.space]*2),dict(all=True),dict(pk=self.agent),
                        dict(ex=(self.time+31*86400)*1000),dict(an="Unrelated")]:
            with self.assertRaises(b.Refused):
                self.attach(**invalid)
        self.attach()
        other = b.ec.generate_private_key(b.CURVE)
        self.command("stop",signer=other,id=self.job)
        self.assertTrue(self.read()["active"])
        for bad in [[],["A","a"],["https://x"],["A","B","C","D","E","F","G"]]:
            with self.assertRaises(b.Refused):
                self.command("roster",id=self.job,players=bad)
        update = self.envelope("roster",id=self.job,players=["Oak Leaf"])
        self.jobs.command("roster",update)
        with self.assertRaises(b.Refused):
            self.jobs.command("roster",update)
        with self.assertRaises(b.Refused):
            self.jobs.command("stop",update)
        self.time += 360
        with self.assertRaises(b.Refused):
            self.jobs.command("roster",update)

    def test_quiet_baseline_durable_ciphertext_replay_and_expiry(self):
        self.attach()
        self.jobs.tick()
        self.assertEqual([],self.read()["events"])
        self.level = 91
        self.time += 301
        self.restart()
        self.jobs.tick()
        pending = self.read()["events"]
        self.assertEqual(1,len(pending))
        self.restart()
        self.time += 301
        self.jobs.tick()
        self.assertEqual(pending,self.read()["events"])
        for file in Path(self.path).parent.iterdir():
            for text in (b"Rune Finch",b"Fishing"):
                self.assertNotIn(text,file.read_bytes())
        self.time += 86400
        self.jobs.cleanup()
        self.jobs.tick()
        self.assertEqual(3,self.calls)
        self.assertFalse(self.read()["active"])
        self.time += b.MAX_LEASE
        self.jobs.cleanup()
        self.assertEqual([],self.read()["events"])

    def test_revoked_during_slow_request(self):
        self.attach()
        self.jobs.tick()
        self.time += 301
        self.level = 99
        def late(name):
            self.command("stop",id=self.job)
            return self.lookup(name)
        self.jobs.fetch = late
        self.jobs.tick()
        self.assertEqual([],self.read()["events"])
        self.assertFalse(self.read()["active"])
        with sqlite3.connect(self.path) as db:
            self.assertEqual(0,db.execute("select count(*) from players").fetchone()[0])
            self.assertEqual(0,db.execute("select count(*) from jobs").fetchone()[0])

    def test_private_api(self):
        server = b.Service(0,self.jobs)
        threading.Thread(target=server.serve_forever,daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        root = "http://127.0.0.1:%d/bots/v1/" % server.server_port
        def post(action,data):
            req = urllib.request.Request(root+action,b.compact(data),{"Content-type":"application/json"})
            with urllib.request.urlopen(req,timeout=3) as reply:
                return json.load(reply)
        self.assertIn("agent",post("prepare", self.envelope("prepare")))
        with self.assertRaises(urllib.error.HTTPError) as e:
            post("prepare", dict(request="{}",sig=""))
        self.assertIn(e.exception.code,(400,403))
        self.assertEqual(post("read",dict(id=self.job,after=0))["events"],[])


if __name__ == "__main__":
    unittest.main()
