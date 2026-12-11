#!/usr/bin/env python3
"""Power-loss sweep for kosha-front --durable (v0.9.14).

A power loss keeps what was flushed to the disk and loses any write after the last flush of its file, in any
combination. The crash sweeps end the process, which loses nothing the process wrote, so they cannot show
this. Here the front end saves, at every flush (KOSHA_DURABLE_SNAPSHOTS), a copy of the data directory: what
is certainly on the disk at that point. For every interval between two flushes the sweep builds the disk
states a power loss inside it can leave: each file that changed in the interval has either its content of
the flush before or that of the flush after (every combination up to --max-files changed files, then
--samples random ones). The CLI then opens each state (it applies a whole journal, as a server start does)
and must find table t exactly as it was at one of the two flushes, never a mixture, and never a damaged
file. Commits acknowledged to the client were flushed before the acknowledgement, so this also shows that a
state never loses one.

  --control   use only the flushes at the end of a statement (as if the server did not wait for the journal
              to be flushed before writing the files it names): the sweep must then find torn states, which
              shows that it can.

Usage: tools/crash/powerloss.py --psql DIR_OF_PSQL [--front scripts/kosha-front] [--cli build/kosha_t1.elf]
       [--port 19740] [--work DIR] [--control] [--max-files 6] [--samples 64] [-v]
Exit status 0 when every state passes (with --control: when at least one state fails), 1 otherwise.
"""
import argparse, itertools, os, random, re, shutil, subprocess, sys, tempfile, time

SUMMARY = re.compile(r"पङ्क्तिगणः (\d+) \| योगफलम् (\d+)")

# Single-row and multi-row commits on table t (ids spread over the pages), a transaction, a dynamic table
# (written outside the journal while it is small) and table-t commits after it.
WORKLOAD = [
    "INSERT INTO t VALUES (9001, 9001, 1);",
    "INSERT INTO t VALUES (9002, 9002, 2);",
    "BEGIN; INSERT INTO t VALUES (9003, 9003, 3); INSERT INTO t VALUES (9100, 9100, 4); "
    "INSERT INTO t VALUES (9207, 9207, 5); COMMIT;",
    "UPDATE t SET val1 = val1 + 5 WHERE id = 9001;",
    "CREATE TABLE z (id INT, v TEXT);",
    "INSERT INTO z VALUES (1, 'a');",
    "INSERT INTO t VALUES (9300, 9300, 6);",
    "DELETE FROM t WHERE id = 9002;",
    "BEGIN; UPDATE t SET val1 = val1 - 1 WHERE id = 9100; UPDATE t SET val1 = val1 + 1 WHERE id = 9207; COMMIT;",
]


def cli_summary(cli, directory):
    env = dict(os.environ, YANTRA_STEPS="20000000000", YANTRA_FILES=directory)
    p = subprocess.run(["sassembly-run", cli, "select", "0"], env=env, capture_output=True, timeout=120)
    m = SUMMARY.search(p.stdout.decode("utf-8", "replace"))
    return (int(m.group(1)), int(m.group(2))) if m else None


def files_of(directory):
    out = {}
    for name in os.listdir(directory):
        with open(os.path.join(directory, name), "rb") as handle:
            out[name] = handle.read()
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--psql", required=True)
    ap.add_argument("--front", default="scripts/kosha-front")
    ap.add_argument("--cli", default="build/kosha_t1.elf")
    ap.add_argument("--port", type=int, default=19740)
    ap.add_argument("--work")
    ap.add_argument("--control", action="store_true")
    ap.add_argument("--max-files", type=int, default=6)
    ap.add_argument("--samples", type=int, default=64)
    ap.add_argument("-v", action="store_true")
    a = ap.parse_args()
    work = a.work or tempfile.mkdtemp(prefix="powerloss.")
    data, snaps = os.path.join(work, "data"), os.path.join(work, "snaps")
    shutil.rmtree(data, ignore_errors=True)
    shutil.rmtree(snaps, ignore_errors=True)
    os.makedirs(data)
    os.makedirs(snaps)
    env = dict(os.environ, YANTRA_STEPS="20000000000", YANTRA_FILES=data)
    subprocess.run(["sassembly-run", a.cli], env=env, capture_output=True, check=True)
    start = files_of(data)

    env = dict(os.environ, KOSHA_DURABLE_SNAPSHOTS=snaps)
    err = open(os.path.join(work, "front.err"), "w")
    front = subprocess.Popen([a.front, "--listen", "127.0.0.1:%d" % a.port, "--sessions", "2", "--data", data,
                              "--durable", "fsync"], env=env, stdout=subprocess.DEVNULL, stderr=err)
    try:
        for _ in range(200):
            if "kosha-front: listening" in open(os.path.join(work, "front.err")).read():
                break
            time.sleep(0.05)
        conn = "host=127.0.0.1 port=%d user=x dbname=kosha sslmode=disable" % a.port
        args = [os.path.join(a.psql, "psql"), conn, "-At", "-v", "ON_ERROR_STOP=1"]
        for statement in WORKLOAD:
            args += ["-c", statement]
        p = subprocess.run(args, capture_output=True, timeout=300)
        if p.returncode != 0:
            print("powerloss: the workload failed:", p.stdout.decode(), p.stderr.decode())
            return 1
    finally:
        front.terminate()
        front.wait()

    points = sorted(os.listdir(snaps))
    if a.control:
        points = [n for n in points if n.endswith("-2")]
    states = [start] + [files_of(os.path.join(snaps, n)) for n in points]
    summaries = []
    for i, files in enumerate(states):
        d = os.path.join(work, "s%d" % i)
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)
        for name, body in files.items():
            with open(os.path.join(d, name), "wb") as handle:
                handle.write(body)
        summaries.append(cli_summary(a.cli, d))
        shutil.rmtree(d)
    if None in summaries:
        print("powerloss: a flushed state does not open:", summaries.index(None))
        return 1

    checked = failed = 0
    rng = random.Random(14)
    for i in range(len(states) - 1):
        before, after = states[i], states[i + 1]
        names = sorted(set(before) | set(after))
        changed = [n for n in names if before.get(n) != after.get(n)]
        if not changed:
            continue
        if len(changed) <= a.max_files:
            choices = list(itertools.product((0, 1), repeat=len(changed)))
        else:
            choices = [tuple(rng.randint(0, 1) for _ in changed) for _ in range(a.samples)]
        good = {summaries[i], summaries[i + 1]}
        for choice in choices:
            if not any(choice) or all(choice):
                continue
            d = os.path.join(work, "state")
            shutil.rmtree(d, ignore_errors=True)
            os.makedirs(d)
            for name in names:
                take = after if (name in changed and choice[changed.index(name)]) else before
                if name in take:
                    with open(os.path.join(d, name), "wb") as handle:
                        handle.write(take[name])
            got = cli_summary(a.cli, d)
            checked += 1
            if got not in good:
                failed += 1
                if a.v or failed <= 5:
                    kept = [n for n, c in zip(changed, choice) if c]
                    print("powerloss: interval %d (%s -> %s): new %s, old the rest: %s, expected one of %s"
                          % (i, points[i - 1] if i else "start", points[i], kept, got, sorted(good, key=str)))
    print("powerloss: %d flushes, %d states checked, %d failed%s"
          % (len(points), checked, failed, " (control)" if a.control else ""))
    if a.control:
        return 0 if failed else 1
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
