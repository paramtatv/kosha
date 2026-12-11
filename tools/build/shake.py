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

--short-names also gives every kept routine that is not `सार्वजनिक` a short name in the copies (`ष`, two
letters, `र`), in its own module only. sassembly-build (v1.2.1) refuses with status 1024 when the names it
must keep pass a size it does not report: on the v0.9.10 server, sources a few hundred octets of code larger
were refused, and the same sources built once 80 long routine names were shortened. The image does not
change: a build of the v0.9.11 server with and without short names gave the same octets. The originals keep
their names, and line numbers stay the same.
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


BUILTIN_MODULES = {'अष्टक'}      # provided by the toolchain, not by a source file
IMPORT = re.compile(r'^\s*आयातः\s+(\S+)')


def check_inputs(mods):
    """Refuse inputs that sassembly-build would turn into an image without a module, or not at all.

    sassembly-build (v1.2.1) leaves out a module whose name contains an ASCII digit without saying so
    (an import of it then fails with status 1601 and no name), so a module listed for the image could be
    missing from it.  Checked here, loudly, before anything is written: every input starts with a
    `मण्डलम् NAME` line, no NAME has an ASCII digit, no NAME is given twice, and every `आयातः` names a
    module of the input (or the toolchain's own)."""
    errors = []
    names = {}
    for m in mods:
        first = m.lines[0].split() if m.lines else []
        if len(first) < 2 or first[0] != 'मण्डलम्':
            errors.append(f'{m.path}: first line is not "मण्डलम् NAME ॥"')
            continue
        if re.search(r'[0-9]', m.name):
            errors.append(f'{m.path}: module name {m.name} contains an ASCII digit; sassembly-build would '
                          f'leave the module out of the image (use Devanagari digits)')
        if m.name in names:
            errors.append(f'{m.path}: module {m.name} is also defined by {names[m.name]}')
        names[m.name] = m.path
    for m in mods:
        for raw in m.lines:
            mt = IMPORT.match(strip_comment(raw))
            if mt:
                imp = mt.group(1).rstrip('।').strip()
                if imp and imp not in names and imp not in BUILTIN_MODULES:
                    errors.append(f'{m.path}: imports {imp}, which is not in the build input')
    if errors:
        for e in errors:
            print(f'shake.py: {e}', file=sys.stderr)
        sys.exit(f'shake.py: {len(errors)} problem(s) with the modules listed for the image; nothing written')


TOKEN = re.compile(r'[^\s()।]+')
LETTERS = 'कखगघचछजझटठडढतथदधपफबभमयलवशसह'


def shorten(m, lines, live, entry, used, elsewhere):
    """Rename the kept, non-public routines of module m to short names unused anywhere in the input.
    A name is replaced only as a whole word (between spaces, brackets or `।`), so `OTHERॱname` is not
    touched; those routines are public, and public routines keep their names. A name that is also a
    word of another module keeps it too: sassembly-build does not treat a routine name defined in two
    modules like two separate names (renaming one copy of such a name changed the image), so only names
    unique to their module are renamed. With this rule the image is octet for octet the same."""
    public = set()
    for raw in m.lines:
        mt = re.match(r'^\s*सार्वजनिक\s+वृत्तिः\s+(\S+)', strip_comment(raw))
        if mt:
            public.add(mt.group(1))
    names = [n for n in m.routines if (m.name, n) in live and n not in public and (m.name, n) != entry
             and n not in elsewhere[m.name]]
    names.sort(key=lambda n: -len(n.encode()))
    table = {}
    k = 0
    for n in names:
        while True:
            cand = 'ष' + LETTERS[k // len(LETTERS) % len(LETTERS)] + LETTERS[k % len(LETTERS)] + 'र'
            k += 1
            if cand not in used:
                break
        if len(cand.encode()) >= len(n.encode()):
            continue
        used.add(cand)
        table[n] = cand
    if not table:
        return 0
    pat = re.compile(r'(?<![^\s(])(' + '|'.join(map(re.escape, sorted(table, key=len, reverse=True))) + r')(?=[\s।)]|$)')
    for i, raw in enumerate(lines):
        if raw:
            lines[i] = rename_line(raw, pat, table)
    return len(table)


LOCAL_PREFIX = 'षल'


def routine_locals(lines, a, b):
    head = strip_comment(lines[a]).split()
    locs = [head[k - 1] for k in range(1, len(head)) if head[k] == 'ॱॱ']
    for i in range(a + 1, b + 1):
        w = strip_comment(lines[i]).split()
        if len(w) >= 3 and w[0] == 'चरः' and w[2] == 'ॱॱ':
            locs.append(w[1])
    return locs


def keyword_words(mods):
    """Words a routine uses without declaring them, that are not routines, globals or modules: the
    language's own words (`अन्तः`, `योगः`, ...). A local spelled like one of them keeps its name, because
    the language may read that word as itself elsewhere on the same line."""
    declared = set()
    for m in mods:
        declared.add(m.name)
        declared.update(m.routines)
        for i in m.top:
            w = strip_comment(m.lines[i]).split()
            if 'ॱॱ' in w:
                declared.add(w[w.index('ॱॱ') - 1])
    out = set()
    for m in mods:
        for name, (a, b) in m.routines.items():
            mine = set(routine_locals(m.lines, a, b))
            for i in range(a, b + 1):
                for w in TOKEN.findall(strip_comment(m.lines[i])):
                    if w not in mine and w not in declared and SEP not in w:
                        out.add(w)
    return out


def shorten_locals(m, lines, live, used, keywords):
    """Give the parameters and local variables (`चरः NAME ॱॱ`) of every kept routine of m short names
    (`षल` and one or two letters), the same short names in every routine: a local belongs to its routine.
    A short name is used only when no word of the whole input is spelled so, so it cannot meet a global,
    a routine or another local of the same routine."""
    pool = []
    for x in [''] + list(LETTERS):
        for y in LETTERS:
            c = LOCAL_PREFIX + x + y
            if c not in used:
                pool.append(c)
    count = 0
    for name, (a, b) in m.routines.items():
        if (m.name, name) not in live:
            continue
        locs = routine_locals(lines, a, b)
        seen = []
        for n in locs:
            if n not in seen and n not in keywords:
                seen.append(n)
        seen.sort(key=lambda n: -len(n.encode()))
        table = {}
        for k, n in enumerate(seen):
            if k < len(pool) and len(pool[k].encode()) < len(n.encode()):
                table[n] = pool[k]
        if not table:
            continue
        pat = re.compile(r'(?<![^\s(])(' + '|'.join(map(re.escape, sorted(table, key=len, reverse=True))) + r')(?=[\s।)]|$)')
        for i in range(a, b + 1):
            if lines[i]:
                lines[i] = rename_line(lines[i], pat, table)
        count += len(table)
    return count


def rename_line(raw, pat, table):
    """Rename in the code of one line only: not inside quoted text (`उक्तम् ... इति`, which the program
    prints) and not in the comment."""
    i = raw.find('॰')
    code, rest = (raw, '') if i < 0 else (raw[:i], raw[i:])
    parts = re.split(r'(\s+)', code)
    quoted = False
    for k, w in enumerate(parts):
        if not w or w.isspace():
            continue
        if quoted:
            if w == 'इति':
                quoted = False
            continue
        if w == 'उक्तम्':
            quoted = True
            continue
        parts[k] = pat.sub(lambda mo: table[mo.group(1)], w)
    return ''.join(parts) + rest


def main():
    args = sys.argv[1:]
    entry = out = None
    listing = False
    short = False
    files = []
    while args:
        a = args.pop(0)
        if a == '--entry':
            entry = (args.pop(0), args.pop(0))
        elif a == '--out':
            out = args.pop(0)
        elif a == '--short-names':
            short = True
        elif a == '--list':
            listing = True
        else:
            files.append(a)
    if entry is None or not files or (out is None and not listing):
        sys.exit('usage: shake.py --entry MODULE ROUTINE (--out DIR | --list) FILE.t1...')
    mods = [Module(f) for f in files]
    check_inputs(mods)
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
    used = set()
    for m in mods:
        for raw in m.lines:
            used.update(TOKEN.findall(raw))
    renamed = 0
    locals_renamed = 0
    keywords = keyword_words(mods) if short else set()
    words = {m.name: set(TOKEN.findall('\n'.join(strip_comment(r) for r in m.lines))) for m in mods}
    elsewhere = {m.name: set().union(*[w for k, w in words.items() if k != m.name]) for m in mods}
    for m in mods:
        lines = list(m.lines)
        for name, (a, b) in m.routines.items():
            if (m.name, name) not in live:
                for i in range(a, b + 1):
                    lines[i] = ''
        if short:
            n = shorten(m, lines, live, entry, used, elsewhere)
            renamed += n
            locals_renamed += shorten_locals(m, lines, live, used, keywords)
        dest = os.path.join(out, os.path.basename(m.path))
        text = '\n'.join(lines)
        old = None
        if os.path.exists(dest):
            old = open(dest, encoding='utf-8').read()
        if old != text:
            with open(dest, 'w', encoding='utf-8') as f:
                f.write(text)
    print(f'shake.py: {len(dropped)} routines ({sum(d[0] for d in dropped)} lines) not reached from '
          f'{entry[0]} {entry[1]} left out of {out}' + (f'; short names for {renamed} routines and {locals_renamed} parameters/locals' if short else ''),
          file=sys.stderr)


main()
