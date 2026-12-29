"""Process harness for hosted delivery tests. Only this fixture controls the clock and scores."""
import json
import sys
import tempfile
import time
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "services/bots"))
import hosted

now = time.time()
level = 91
with tempfile.TemporaryDirectory() as directory:
    path = directory + '/test.db'
    def worker():
        return hosted.Jobs(path, bytes(range(32)), lambda name: ({"Fishing":level,"Mining":45 if level == 91 else 47},
                           {"Fishing":6517253, "Mining":100000}, level+1790), lambda: now)
    db = worker()
    for command in sys.stdin:
        action, data = json.loads(command)
        try:
            if action == "gain":
                db.tick()
                db = worker()
                # Make the saved baseline due without changing signature time.
                with hosted.closing(db.db()) as connection, connection:
                    connection.execute("UPDATE players SET due=0")
                level = 92
                db.tick()
                db = worker()
                reply = {"ok":True}
            else:
                reply = db.command(action, data)
            print(json.dumps(reply), flush=True)
        except hosted.Refused as error:
            print(json.dumps({"status":error.status}),flush=True)
        except hosted.InvalidSignature:
            print('{"status":403}', flush=True)
