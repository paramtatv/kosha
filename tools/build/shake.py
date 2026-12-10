#!/usr/bin/env python3
"""shake.py - leave out the routines an image never calls.

sassembly-build (v1.2.1) keeps every routine of every module in the image, called or not, and refuses
an image whose code passes 1 MiB (status 1024).  The server image links modules it shares with the
CLI, so it carried about 55,000 octets of routines only the CLI calls.

    shake.py --entry MODULE ROUTINE --out DIR FILE.t1...

writes a copy of each FILE.t1 into DIR in which every routine that cannot be reached from
MODULE.ROUTINE is replaced by blank lines (line numbers stay the same, so compiler messages still
point at the right line of the real source).  The originals are not touched.

What counts as "reached" is deliberately generous:
  * a routine is reached when its name appears as a word in the body of a reached routine of the same
    module, or as `OTHERॱname` in a reached routine of any module;
  * names that appear in module-level code (outside any routine) are reached;
  * words inside comments (from `॰` to the end of the line) do not count.
A mistake in this analysis cannot produce a wrong program: a routine that was left out but is needed
makes sassembly-build stop with status 1601 (unresolved name).

--list prints the routines left out, largest source first, and writes nothing.
"""
import os
import re
import sys

HDR = re.compile(r'^\s*(?:सार्वजनिक\s+)?वृत्तिः\s+(\S+)')
SEP = 'ॱ'


def strip_comment(line):
    i = line.find('॰')
    return line if i < 0 else line[:i]


class Module:
    def __init__(self, path):
        self.path = path
        self.lines = open(path, encoding='utf-8').read().split('\n')
        first = self.lines[0].split() if self.lines else []
        self.name = first[1] if len(first) > 1 and first[0] == 'मण्डलम्' else os.path.basename(path)[:-3]
        self.routines = {}      # name -> (first line index, last line index)
        self.top = []           # module-level line indexes
        cur = None
        for i, raw in enumerate(self.lines):
            code = strip_comment(raw)
            if cur is None:
                m = HDR.match(code)
                if m:
                    cur = (m.group(1), i)
                else:
                    self.top.append(i)
            if cur is not None and code.rstrip() == 'इति':
                if cur[0] in self.routines:
                    sys.exit(f'shake.py: {path}: routine {cur[0]} defined twice')
                self.routines[cur[0]] = (cur[1], i)
                cur = None
        if cur is not None:
            sys.exit(f'shake.py: {path}: routine {cur[0]} has no closing इति in column 0')

    def words(self, a, b):
        out = set()
        for i in range(a, b + 1):
            out.update(strip_comment(self.lines[i]).split())
        return out


def main():
    args = sys.argv[1:]
    entry = out = None
    listing = False
    files = []
    while args:
        a = args.pop(0)
        if a == '--entry':
            entry = (args.pop(0), args.pop(0))
        elif a == '--out':
            out = args.pop(0)
        elif a == '--list':
            listing = True
        else:
            files.append(a)
    if entry is None or not files or (out is None and not listing):
        sys.exit('usage: shake.py --entry MODULE ROUTINE (--out DIR | --list) FILE.t1...')
    mods = [Module(f) for f in files]
    by_name = {m.name: m for m in mods}
    if entry[0] not in by_name or entry[1] not in by_name[entry[0]].routines:
        sys.exit(f'shake.py: entry {entry[0]} {entry[1]} not found')

    live = set()
    work = []

    def reach(mod, words):
        for w in words:
            if SEP in w:
                parts = w.split(SEP)
                target = by_name.get(parts[0])
                name = parts[-1]
                cands = [target] if target is not None else mods
                for c in cands:
                    if name in c.routines and (c.name, name) not in live:
                        live.add((c.name, name)); work.append((c, name))
            elif w in mod.routines and (mod.name, w) not in live:
                live.add((mod.name, w)); work.append((mod, w))

    live.add(entry); work.append((by_name[entry[0]], entry[1]))
    for m in mods:
        top = set()
        for i in m.top:
            top.update(strip_comment(m.lines[i]).split())
        reach(m, top)
    while work:
        m, name = work.pop()
        a, b = m.routines[name]
        reach(m, m.words(a + 1, b))      # the header line names only the routine itself and its parameters

    dropped = []
    for m in mods:
        for name, (a, b) in m.routines.items():
            if (m.name, name) not in live:
                dropped.append((b - a + 1, m.path, name))
    if listing:
        for n, p, name in sorted(dropped, reverse=True):
            print(f'{n:6d} lines  {p}  {name}')
        print(f'{len(dropped)} routines, {sum(d[0] for d in dropped)} lines not reached from {entry[0]} {entry[1]}')
        return
    os.makedirs(out, exist_ok=True)
    for m in mods:
        lines = list(m.lines)
        for name, (a, b) in m.routines.items():
            if (m.name, name) not in live:
                for i in range(a, b + 1):
                    lines[i] = ''
        dest = os.path.join(out, os.path.basename(m.path))
        text = '\n'.join(lines)
        old = None
        if os.path.exists(dest):
            old = open(dest, encoding='utf-8').read()
        if old != text:
            with open(dest, 'w', encoding='utf-8') as f:
                f.write(text)
    print(f'shake.py: {len(dropped)} routines ({sum(d[0] for d in dropped)} lines) not reached from '
          f'{entry[0]} {entry[1]} left out of {out}', file=sys.stderr)


main()
