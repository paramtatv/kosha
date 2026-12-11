#!/usr/bin/env python3
"""A commit journal left on disk while several sessions read at the same time (v0.9.9).

A server process is ended inside its COMMIT right after the journal write (instruction budget, found by
bisection). Under scripts/kosha-front --sessions two sessions are connected; the files of that ended
process appear in the directory under a write turn (the front end's --turn-hook copies them in), and then
both sessions read at once, in shared turns. Up to v0.9.8 both processes applied the journal together;
with a master key their write-order tables then disagreed and one session ended with गुप्तदोषः 9. Now a
shared turn writes nothing and reads through the journal; the next turn held alone finishes it.

Checked per run: both sessions see the whole commit; a session then writes (INSERT) and the other sees that
row; a new server on the directory sees the commit and the row; no session was disconnected.

usage: sweep_shared.py --psql PATH [--port N (N and N+1 are used)] [--work DIR] [--elf build/kosha_pg.elf]
                       [--key-file PEM] [--runs 4]
exit status 1 when a check failed"""
import argparse, os, shutil, subprocess, sys, tempfile, threading, time

HERE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
JN = "कोषदैनिकी"
SETUP = ["CREATE TABLE led (id INT, amt INT);", "INSERT INTO led VALUES (1, 10);",
         "UPDATE t SET name = 'alpha' WHERE id = 101;"]
TXN = ["BEGIN;", "UPDATE t SET val1 = 1 WHERE id = 101;", "UPDATE t SET val1 = 2 WHERE id = 103;",
       "UPDATE t SET name = 'beta' WHERE id = 102;", "INSERT INTO led VALUES (2, 20);", "COMMIT;"]
VIEW = ["SELECT * FROM t;", "SELECT * FROM led;"]
A = None


def conn(port):
    return "host=127.0.0.1 port=%d user=x dbname=kosha sslmode=disable connect_timeout=5" % port


def keyenv(env):
    if A.key_file:
        env.update(YANTRA_INPUT=os.path.abspath(A.key_file), YANTRA_INPUT_NAME="kosha_master.pem")
    return env


def direct(d, sql, steps=10 ** 12):
    err = os.path.join(A.work, "srv.err")
    env = keyenv(dict(os.environ, YANTRA_STEPS=str(steps), YANTRA_FILES=d))
    with open(err, "w") as ef:
        srv = subprocess.Popen(["yantra-run", "--files", d, "--record-events", os.devnull,
                                "--listen", "127.0.0.1:%d" % (A.port + 1), A.elf], env=env,
                               stdout=subprocess.DEVNULL, stderr=ef)
    for _ in range(400):
        if "socket: listening" in open(err).read():
            break
        time.sleep(0.02)
    args = [A.psql, conn(A.port + 1), "-At"]
    for q in sql:
        args += ["-c", q]
    p = subprocess.run(args, capture_output=True, timeout=120)
    try:
        srv.wait(timeout=60)
    except subprocess.TimeoutExpired:
        srv.kill()
        srv.wait()
    return p.stdout.decode()


def jsize(d):
    p = os.path.join(d, JN)
    return os.path.getsize(p) if os.path.exists(p) else -1


def fresh(name):
    d = os.path.join(A.work, name)
    if os.path.isdir(d):
        shutil.rmtree(d)
    return d


def ask(b, q):
    try:
        b.stdin.write((q + "\nSELECT 987654321;\n").encode())
        b.stdin.flush()
    except OSError:
        return None             # the session's server process has ended
    out = []
    while True:
        line = b.stdout.readline().decode()
        if not line:
            return None
        if line.strip() == "987654321":
            return "".join(out)
        out.append(line)


def hook(left, d, flag):
    """--turn-hook: once asked to (flag.go), copy the files of the ended process into the directory"""
    if os.path.exists(flag) or not os.path.exists(flag + ".go"):
        return
    for name in os.listdir(left):
        if name.startswith("pg."):
            continue
        a, b = os.path.join(left, name), os.path.join(d, name)
        if not os.path.exists(b) or open(a, "rb").read() != open(b, "rb").read():
            shutil.copyfile(a, b)
    open(flag, "w").close()
    time.sleep(1.5)             # hold the write turn: both readers queue behind it and start together


def main():
    global A
    if len(sys.argv) == 5 and sys.argv[1] == "--hook":
        hook(*sys.argv[2:5])
        return
    ap = argparse.ArgumentParser()
    ap.add_argument("--psql", required=True)
    ap.add_argument("--port", type=int, default=16270)
    ap.add_argument("--work")
    ap.add_argument("--elf", default=os.path.join(HERE, "build", "kosha_pg.elf"))
    ap.add_argument("--key-file")
    ap.add_argument("--runs", type=int, default=4)
    A = ap.parse_args()
    A.elf = os.path.abspath(A.elf)
    A.work = A.work or tempfile.mkdtemp(prefix="kosha_shared.")
    os.makedirs(A.work, exist_ok=True)
    base = fresh("base")
    os.makedirs(base)
    direct(base, SETUP)
    before = direct(base, VIEW)
    full = fresh("full")
    shutil.copytree(base, full)
    direct(full, TXN)
    after = direct(full, VIEW)
    empty = jsize(full)
    assert before and after and before != after, (before, after)

    def left_at(steps):
        d = fresh("d")
        shutil.copytree(base, d)
        out = direct(d, TXN, steps)
        return jsize(d) > max(empty, 64), out

    def begun(d):
        # v0.9.10: a commit has begun writing (its journal is on disk, or a data file already changed). Unlike
        # "a journal is left" this stays true once true, so the bisection cannot miss the short window
        # between the journal write and its emptying (shorter now that the images are not encrypted again).
        if jsize(d) > max(empty, 64):
            return True
        for n in os.listdir(d):
            if n in (JN, "कोषअग्रलेखः", "गुप्तक्रमाः", "कोषगुप्तिः") or n.startswith("pg."):
                continue
            a, b = os.path.join(base, n), os.path.join(d, n)
            if os.path.isfile(b) and (not os.path.isfile(a) or open(a, "rb").read() != open(b, "rb").read()):
                return True
        return False

    # the smallest budget after which a journal is left: just after it the process ends past its journal write
    lo, hi = 1000000, 400000000
    while hi - lo > 200:
        mid = (lo + hi) // 2
        ok, out = left_at(mid)
        if ok or "COMMIT" in out or begun(os.path.join(A.work, "d")):
            hi = mid
        else:
            lo = mid
    ok, _ = left_at(hi + 50)
    d = os.path.join(A.work, "d")
    print("a process ended at %d instructions leaves a journal of %d octets (an emptied one: %d)" % (hi + 50, jsize(d), empty))
    if not ok:
        print("failures 1")
        sys.exit(1)
    left = fresh("left")
    shutil.copytree(d, left)
    fails = 0
    for run in range(A.runs):
        d = fresh("d")
        shutil.copytree(base, d)
        flag = os.path.join(A.work, "copied")
        for f in (flag, flag + ".go"):
            if os.path.exists(f):
                os.remove(f)
        ferr = open(os.path.join(A.work, "front.err"), "w")
        args = [os.path.join(HERE, "scripts", "kosha-front"), "--listen", "127.0.0.1:%d" % A.port, "--sessions", "4",
                "--data", d, "--pg-elf", A.elf,
                "--turn-hook", "%s %s --hook %s %s %s" % (sys.executable, os.path.abspath(__file__), left, d, flag),
                "--turn-hook-interval", "0.5"]
        if A.key_file:
            args += ["--key-file", A.key_file]
        front = subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=ferr, cwd=HERE)
        cl = []
        try:
            for _ in range(200):
                if "kosha-front: listening" in open(os.path.join(A.work, "front.err")).read():
                    break
                time.sleep(0.05)
            cl = [subprocess.Popen([A.psql, conn(A.port), "-At"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=subprocess.DEVNULL) for _ in range(2)]
            first = [ask(c, "\n".join(VIEW)) for c in cl]
            open(flag + ".go", "w").close()
            for _ in range(200):
                if os.path.exists(flag):
                    break
                time.sleep(0.02)
            res = [None, None]

            def reader(i):
                res[i] = ask(cl[i], "\n".join(VIEW))

            th = [threading.Thread(target=reader, args=(i,)) for i in range(2)]
            for t in th:
                t.start()
            for t in th:
                t.join()
            w = ask(cl[0], "INSERT INTO led VALUES (3, 30);")
            seen = ask(cl[1], "SELECT * FROM led;")
        finally:
            for c in cl:
                try:
                    c.stdin.close()
                    c.wait(timeout=10)
                except Exception:
                    c.kill()
            time.sleep(1)
            front.terminate()
            try:
                front.wait(timeout=20)
            except subprocess.TimeoutExpired:
                front.kill()
                front.wait()
            ferr.close()
        newview = direct(d, VIEW)

        def kind(r):
            if r is None:
                return "disconnected"
            return "after" if r.split() == after.split() else "before" if r.split() == before.split() else "OTHER"
        nv = "after+row" if newview.split() == (after + "3|30\n").split() else kind(newview)
        ok = (kind(first[0]) == kind(first[1]) == "before" and kind(res[0]) == kind(res[1]) == "after"
              and w is not None and "INSERT 0 1" in w and seen is not None and "3|30" in seen and nv == "after+row")
        fails += 0 if ok else 1
        print("run %d: sessions saw %s, then %s | a write then: %s, seen by the other: %s | new server sees %s | %s"
              % (run, kind(first[0]), "/".join(kind(r) for r in res), "INSERT" if w and "INSERT 0 1" in w else repr(w),
                 "yes" if seen and "3|30" in seen else "no", nv, "ok" if ok else "FAIL"))
        sys.stdout.flush()
    print("failures %d" % fails)
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
