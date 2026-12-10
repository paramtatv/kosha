#!/usr/bin/env python3
"""acc.py - replace inline element access of MODULE-LEVEL arrays by calls to small accessor routines.

Why: on Sassembly v1.2.1 an inline read of a module array costs 56-124 octets and a write 84-103;
a call to an accessor costs 16-28.  Behaviour is unchanged: the accessor indexes the same module array,
so bounds traps and growth-on-write are exactly as before.

usage: acc.py FILE [--apply] [--loops ROUTINE,ROUTINE|ALL] [--skip ROUTINE,...] [--only ROUTINE,...]
                   [--skipfile F] [--min-get8 N] [--min-get64 N] [--min-set N]

Cost: a converted access executes about 25-30 more instructions (call, register saves).  Use it for
code that runs once (table set-up, start-up) or rarely (error paths, DDL), with --only; never for
routines that benchmarks exercise.
  default: accesses that are inside a `यावत्` loop are left inline (they may be hot);
  --loops names routines whose loops are cold and may be converted too.
Without --apply it only prints counts.  Re-runnable: converted sites no longer match.
"""
import re, sys

GET_SUF = 'पठ'    # NAME + पठ  = getter
SET_SUF = 'धर'    # NAME + धर  = setter
P1, P2 = 'ञक', 'ञख'

def strip_comment(line):
    toks = line.split(' ')
    for i, t in enumerate(toks):
        if t.startswith('॰'):
            return ' '.join(toks[:i]).rstrip(), ' ' + ' '.join(toks[i:])
    return line.rstrip(), ''

def main():
    a = sys.argv[1:]
    path = a[0]
    apply_ = '--apply' in a
    def opt(name, default=''):
        return a[a.index(name) + 1] if name in a else default
    loops_ok = set(x for x in opt('--loops').split(',') if x)
    skip = set(x for x in opt('--skip').split(',') if x)
    sf = opt('--skipfile')
    if sf:
        skip |= set(l.split()[0] for l in open(sf) if l.strip() and not l.startswith('#'))
    only = set(x for x in opt('--only').split(',') if x)
    min_get8 = int(opt('--min-get8', '4')); min_get64 = int(opt('--min-get64', '2')); min_set = int(opt('--min-set', '3'))

    lines = open(path).read().split('\n')
    # module-level arrays
    marr = {}
    depth = 0
    hdr = re.compile(r'^\s*(?:सार्वजनिक\s+)?वृत्तिः\s+(\S+)')
    in_routine = False
    for l in lines:
        code, _ = strip_comment(l)
        if hdr.match(code): in_routine = True
        if not in_routine:
            m = re.match(r'^\s*(?:सार्वजनिक\s+)?चरः\s+(\S+)\s+ॱॱ\s+अङ्कः\s+अन्तः\s+(\S+)', code)
            if m: marr[m.group(1)] = m.group(2)
        if code.strip() == 'इति' and not code.startswith(' ') and not code.startswith('\t'):
            in_routine = False
    allnames = set(re.findall(r'\S+', '\n'.join(lines)))

    # pass 1: collect sites
    sites = []   # (line_no, routine, inloop)
    routine = None; shadow = set(); stack = []
    info = []    # per line: (routine, inloop, eligible)
    for ln, l in enumerate(lines):
        code, _ = strip_comment(l)
        s = code.strip()
        m = hdr.match(code)
        if m:
            routine = m.group(1); shadow = set(); stack = ['routine']
            for pm in re.finditer(r'(\S+)\s+ॱॱ', code): shadow.add(pm.group(1))
            info.append((routine, False, False)); continue
        if routine is None:
            info.append((None, False, False)); continue
        toks = s.split()
        lm = re.match(r'^चरः\s+(\S+)\s+ॱॱ', s)
        if lm: shadow.add(lm.group(1))
        if toks and toks[0] == 'इति':
            if stack: stack.pop()
            if not stack:
                info.append((routine, False, False)); routine = None; continue
        is_loop_hdr = bool(toks) and toks[0] == 'यावत्'
        inloop = ('loop' in stack) or is_loop_hdr
        if toks and toks[-1] == 'आदि':
            stack.append('loop' if is_loop_hdr else 'if')
        info.append((routine, inloop, True))
        # remember shadow set snapshot per line lazily: store on the side
        info[-1] = (routine, inloop, frozenset(shadow))

    def eligible_routine(r, inloop):
        if r is None or r in skip or r.endswith(GET_SUF) and r[:-2] in marr or r.endswith(SET_SUF) and r[:-2] in marr: return False
        if only and r not in only: return False
        if inloop and not ('ALL' in loops_ok or r in loops_ok): return False
        return True

    def find_close(toks, i):
        # toks[i] == 'अङ्कः' ; return index of matching 'अन्तः'
        d = 0
        for j in range(i, len(toks)):
            if toks[j] == 'अङ्कः': d += 1
            elif toks[j] == 'अन्तः':
                d -= 1
                if d == 0: return j
        return -1

    counts = {}  # name -> [gets, sets]
    def conv(toks, shadow, do, allow):
        """convert reads in token list; returns new list"""
        out = []; i = 0
        while i < len(toks):
            t = toks[i]
            if i + 1 < len(toks) and toks[i + 1] == 'अङ्कः' and t in marr and t not in shadow and (i == 0 or toks[i - 1] != 'ॱॱ'):
                j = find_close(toks, i + 1)
                if j < 0: raise ValueError('unbalanced')
                inner = conv(toks[i + 2:j], shadow, do, allow)
                counts.setdefault(t, [0, 0])
                if do is None: counts[t][0] += 1
                if do is not None and t in do['get']:
                    out += ['आरभ्य', t + GET_SUF, 'आरभ्य'] + inner + ['समाप्तम्', 'समाप्तम्']
                else:
                    out += [t, 'अङ्कः'] + inner + ['अन्तः']
                i = j + 1
            else:
                out.append(t); i += 1
        return out

    def conv_line(l, shadow, do):
        code, cm = strip_comment(l)
        if 'अङ्कः' not in code: return l
        ind = code[:len(code) - len(code.lstrip())]
        toks = code.split()
        if not toks or toks[-1] not in ('।', 'आदि'): return l
        if toks[0] == 'चरः' and 'अङ्कः' in toks[:4]: return l     # local array declaration
        # write at statement start?
        if len(toks) > 2 and toks[1] == 'अङ्कः' and toks[0] in marr and toks[0] not in shadow:
            j = find_close(toks, 1)
            if j > 0 and j + 1 < len(toks) and toks[j + 1] == 'भवति' and toks[-1] == '।':
                name = toks[0]
                idx = conv(toks[2:j], shadow, do, True)
                val = conv(toks[j + 2:-1], shadow, do, True)
                counts.setdefault(name, [0, 0])
                if do is None: counts[name][1] += 1
                if do is not None and name in do['set']:
                    if 'ऽ' in idx or 'ऽ' in val:
                        # a comma at top level cannot occur, but one inside a nested call is fine: wrap both
                        pass
                    new = [name + SET_SUF, 'आरभ्य', 'आरभ्य'] + idx + ['समाप्तम्', 'ऽ', 'आरभ्य'] + val + ['समाप्तम्', 'समाप्तम्', '।']
                else:
                    new = [name, 'अङ्कः'] + idx + ['अन्तः', 'भवति'] + val + ['।']
                return ind + ' '.join(new) + cm
        new = conv(toks, shadow, do, True)
        return ind + ' '.join(new) + cm

    # pass 1 count
    for ln, l in enumerate(lines):
        r, inloop, sh = info[ln]
        if sh is False or sh is True or not eligible_routine(r, inloop): continue
        conv_line(l, sh, None)
    do = {'get': set(), 'set': set()}
    for n, (g, s) in counts.items():
        need = min_get8 if marr[n] == 'अ८' else min_get64
        if g >= need: do['get'].add(n)
        if s >= min_set: do['set'].add(n)
    text = '\n'.join(lines)
    have_get = set(n for n in marr if f'वृत्तिः {n}{GET_SUF} आदाय {P1} ' in text)
    have_set = set(n for n in marr if f'वृत्तिः {n}{SET_SUF} आदाय {P1} ' in text)
    do['get'] |= set(n for n in have_get if n in counts); do['set'] |= set(n for n in have_set if n in counts)
    skip_acc = set(n + GET_SUF for n in have_get) | set(n + SET_SUF for n in have_set)
    for n in list(do['get']):
        if n not in have_get and n + GET_SUF in allnames: print('name clash', n + GET_SUF, file=sys.stderr); do['get'].discard(n)
    for n in list(do['set']):
        if n not in have_set and n + SET_SUF in allnames: print('name clash', n + SET_SUF, file=sys.stderr); do['set'].discard(n)
    if (P1 in allnames or P2 in allnames) and not (have_get or have_set):
        print('parameter name clash', file=sys.stderr); sys.exit(2)
    g = sum(counts[n][0] for n in do['get']); s = sum(counts[n][1] for n in do['set'])
    g64 = sum(counts[n][0] for n in do['get'] if marr[n] != 'अ८')
    est = g64 * 100 + (g - g64) * 36 + s * 66 - len(do['get']) * 150 - len(do['set']) * 190
    print(f'{path}: arrays {len(marr)}; convert {g} reads ({g64} of 64-bit arrays) via {len(do["get"])} getters, {s} writes via {len(do["set"])} setters; estimate -{est} octets', file=sys.stderr)
    if not apply_: return
    out = []
    for ln, l in enumerate(lines):
        r, inloop, sh = info[ln]
        if sh is False or sh is True or not eligible_routine(r, inloop):
            out.append(l); continue
        out.append(conv_line(l, sh, do))
    while out and out[-1] == '': out.pop()
    out.append('')
    if (do['get'] - have_get) or (do['set'] - have_set):
        out.append('॰ Accessors for module arrays (generated by acc.py): one call instead of an inline bounds-checked access.')
    for n in sorted(do['get'] - have_get):
        out += [f'वृत्तिः {n}{GET_SUF} आदाय {P1} ॱॱ न६४ ददाति न६४ आदि', f'    प्रत्यागमनम् {n} अङ्कः {P1} अन्तः ।', 'इति']
    for n in sorted(do['set'] - have_set):
        out += [f'वृत्तिः {n}{SET_SUF} आदाय {P1} ॱॱ न६४ ऽ {P2} ॱॱ न६४ ददाति न६४ आदि', f'    {n} अङ्कः {P1} अन्तः भवति {P2} ।', '    प्रत्यागमनम् ० ।', 'इति']
    out.append('')
    open(path, 'w').write('\n'.join(out))

main()
