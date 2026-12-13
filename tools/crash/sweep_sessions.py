#!/usr/bin/env python3
"""Crash sweep for several sessions (scripts/kosha-front --sessions).

Session B stays connected. Session A's server process is ended inside its COMMIT by an instruction budget
(the COMMIT changes two row pages, the manifest, the text, vector and graph stores and a dynamic table).
B then reads every store. It must see all of the commit or none of it, a new server on the directory must
see the same, and the journal file must have been emptied again - or, since v0.9.9, still be whole when B
saw the commit: B's reads share the turn, and a shared turn reads through a journal without applying it
(the next turn held alone finishes it; tools/crash/sweep_shared.py checks that).

The budget at which the commit first becomes visible is found by bisection; then budgets around it are
tried one by one (instruction counts under the front end vary a little from run to run, so the points are
dense rather than exact). Each line shows the size of the journal A left and, per file the commit changes,
b = still as before, a = as after, x = neither.

v0.9.25: --durable off (the front end's default is fsync): every commit leaves its journal on disk, so the
journal is not looked at; B and a new server must still see the same state, all of the commit or none.

usage: sweep_sessions.py --psql PATH [--port N (N and N+1 are used)] [--work DIR] [--elf build/kosha_pg.elf]
                         [--from -600] [--to 1500] [--step 12] [--durable off|fsync|full]
exit status 1 when a check failed"""
import argparse, os, shutil, signal, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
W = ELF = PSQL = None
DURABLE = None
PORT = 0
BIG = 10 ** 12
JN = "कोषदैनिकी"
SETUP = ["CREATE TABLE led (id INT, amt INT);", "INSERT INTO led VALUES (1, 10);",
         "INSERT INTO vecs VALUES (101, '[1, 2, 3, 4]');", "UPDATE t SET name = 'alpha' WHERE id = 101;",
         "SELECT * FROM cypher('g', $$ CREATE (:S {id: 101, val: 5}) $$) AS (v agtype);",
         "SELECT * FROM cypher('g', $$ CREATE (:S {id: 102, val: 6}) $$) AS (v agtype);"]
TXN = ["BEGIN;", "UPDATE t SET val1 = 1 WHERE id = 101;", "UPDATE t SET val1 = 2 WHERE id = 103;",
       "UPDATE t SET name = 'beta' WHERE id = 102;", "INSERT INTO vecs VALUES (102, '[5, 6, 7, 8]');",
       "SELECT * FROM cypher('g', $$ CREATE (101)-[:KNOWS {w: 3}]->(102) $$) AS (e agtype);",
       "INSERT INTO led VALUES (2, 20);", "COMMIT;"]
VIEW = ["SELECT * FROM t;", "SELECT id, name FROM t WHERE id = 102;",
        "SELECT id, dist FROM vecs ORDER BY emb <-> '[0, 0, 0, 0]' LIMIT 5;",
        "SELECT * FROM cypher('g', $$ MATCH (a {id: 101})-[:KNOWS*1..2]->(b) RETURN b $$) AS (v agtype);",
        "SELECT * FROM led;"]


def conn(port):
    return "host=127.0.0.1 port=%d user=x dbname=kosha sslmode=disable connect_timeout=5" % port


def direct(d, sql):
    err = os.path.join(W, "srv.err")
    env = dict(os.environ, YANTRA_STEPS=str(BIG), YANTRA_FILES=d)
    with open(err, "w") as ef:
        srv = subprocess.Popen(["yantra-run", "--files", d, "--record-events", os.path.join(W, "ev.log"),
                                "--listen", "127.0.0.1:%d" % (PORT + 1), ELF], env=env, stdout=subprocess.DEVNULL, stderr=ef)
    for _ in range(400):
        if "socket: listening" in open(err).read():
            break
        time.sleep(0.02)
    args = [PSQL, conn(PORT + 1), "-At"]
    for q in sql:
        args += ["-c", q]
    p = subprocess.run(args, capture_output=True, timeout=120)
    try:
        srv.wait(timeout=60)
    except subprocess.TimeoutExpired:
        srv.kill()
        srv.wait()
    return "\n".join(l for l in p.stdout.decode().splitlines() if l.strip())


def ask(b, q):
    b.stdin.write((q + "\nSELECT 987654321;\n").encode())
    b.stdin.flush()
    out = []
    while True:
        line = b.stdout.readline().decode()
        if not line:
            return None
        if line.strip() == "987654321":
            return "\n".join(l for l in out if l.strip())
        out.append(line.rstrip("\n"))


def rd(path):
    try:
        return open(path, "rb").read()
    except OSError:
        return None


def shape(d):
    """per file that the commit changes: b = as before, a = as after, x = neither"""
    out = ""
    for name in sorted(os.listdir(os.path.join(W, "full"))):
        if name.startswith("pg.") or name.startswith(".") or name == JN:
            continue
        b0, a0, now = rd(os.path.join(W, "base", name)), rd(os.path.join(W, "full", name)), rd(os.path.join(d, name))
        if b0 == a0:
            continue
        out += "a" if now == a0 else "b" if now == b0 else "x"
    return out


def run(base, steps):
    d = os.path.join(W, "d")
    if os.path.isdir(d):
        shutil.rmtree(d)
    shutil.copytree(base, d)
    err = open(os.path.join(W, "front.err"), "w")
    front = subprocess.Popen([HERE + "/scripts/kosha-front", "--listen", "127.0.0.1:%d" % PORT, "--sessions", "4", "--data", d,
                              "--pg-elf", ELF, "--steps", str(steps), "--stats-file", os.path.join(W, "stats.json")]
                             + (["--durable", DURABLE] if DURABLE else []),
                             stdout=subprocess.DEVNULL, stderr=err, cwd=HERE)
    try:
        for _ in range(200):
            if "kosha-front: listening" in open(os.path.join(W, "front.err")).read():
                break
            time.sleep(0.05)
        b = subprocess.Popen([PSQL, conn(PORT), "-At"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        first = ask(b, "\n".join(VIEW))
        args = [PSQL, conn(PORT), "-At"]
        for q in VIEW * 40 + TXN:
            args += ["-c", q]
        a = subprocess.run(args, capture_output=True, timeout=120)
        a_ok = b"COMMIT" in a.stdout
        left = os.path.getsize(os.path.join(d, JN)) if os.path.exists(os.path.join(d, JN)) else -1
        snap = shape(d)
        seen = ask(b, "\n".join(VIEW))
        after_b = os.path.getsize(os.path.join(d, JN)) if os.path.exists(os.path.join(d, JN)) else -1
        try:
            b.stdin.close()
            b.wait(timeout=10)
        except Exception:
            b.kill()
    finally:
        front.send_signal(signal.SIGTERM)
        try:
            front.wait(timeout=20)
        except subprocess.TimeoutExpired:
            front.kill()
        err.close()
    fresh = direct(d, VIEW)
    return first, a_ok, str(left) + ' ' + snap, seen, after_b, fresh


def main():
    global W, ELF, PSQL, PORT, DURABLE
    ap = argparse.ArgumentParser()
    ap.add_argument("--psql", required=True)
    ap.add_argument("--port", type=int, default=16260)
    ap.add_argument("--work")
    ap.add_argument("--elf", default=os.path.join(HERE, "build", "kosha_pg.elf"))
    ap.add_argument("--from", dest="lo", type=int, default=-600)
    ap.add_argument("--to", dest="hi", type=int, default=1500)
    ap.add_argument("--step", type=int, default=12)
    ap.add_argument("--durable", choices=("off", "fsync", "full"))
    a = ap.parse_args()
    DURABLE = a.durable
    W, ELF, PSQL, PORT = a.work or tempfile.mkdtemp(prefix="kosha_sess_crash."), os.path.abspath(a.elf), a.psql, a.port
    os.makedirs(W, exist_ok=True)
    base = os.path.join(W, "base")
    if os.path.isdir(base):
        shutil.rmtree(base)
    os.makedirs(base)
    before = direct(base, SETUP)
    before = direct(base, VIEW)
    full = os.path.join(W, "full")
    if os.path.isdir(full):
        shutil.rmtree(full)
    shutil.copytree(base, full)
    after = direct(full, TXN + ["SELECT 1;"])
    after = direct(full, VIEW)
    assert before != after and before and after
    first, a_ok, left, seen, after_b, fresh = run(base, BIG)
    assert a_ok and seen == after and fresh == after, ("uncut run", a_ok, seen, fresh)
    lo, hi = 1000000, 400000000
    # smallest budget with which B sees the commit: just above it A ends right after its journal write
    while hi - lo > 200:
        mid = (lo + hi) // 2
        r = run(base, mid)
        if r[3] == after:
            hi = mid
        else:
            lo = mid
    print("B first sees the commit at a budget of about %d instructions" % hi)
    fails = 0
    for delta in list(range(a.lo, a.hi, a.step)) + [5000, 40000]:
        first, a_ok, left, seen, after_b, fresh = run(base, hi + delta)
        which = "after" if seen == after else "before" if seen == before else "OTHER"
        which2 = "after" if fresh == after else "before" if fresh == before else "OTHER"
        left_size = int(left.split()[0])
        ok = (which != "OTHER" and which == which2 and (not a_ok or which == "after")
              and (a.durable == "off" or after_b <= 64 or (which == "after" and after_b == left_size)))
        fails += 0 if ok else 1
        print("budget %+7d: A %s | journal left by A %s | B sees %s | journal then %d | new server sees %s | %s"
              % (delta, "committed" if a_ok else "ended", left, which, after_b, which2, "ok" if ok else "FAIL"))
        if not ok:
            print("   B:", repr(seen)[:300], "\n   new:", repr(fresh)[:300])
    print("failures", fails)
    if not a.work:
        shutil.rmtree(W, ignore_errors=True)
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
