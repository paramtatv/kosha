#!/usr/bin/env python3
"""pack.py - send literal text 8 octets per call instead of 1.

In src/pgwire.t1 literal text (column names, command tags, error text) is sent with one
`X भवति एकप्रेषणम् <octet> ।` statement per octet: 20 octets of image per character.
This rewrites each run of 3 or more such statements into calls of
    X भवति अक्षरप्रेषणम् आरभ्य <up to 8 octets packed little-endian> ऽ <count> समाप्तम् ।
(32 octets of image per 8 characters) and adds the routine अक्षरप्रेषणम् once.
The octets sent, their order and the value left in X (the result of the last एकप्रेषणम्) are unchanged.

usage: pack.py FILE [--apply] [--skip ROUTINE,...] [--min N]
Re-runnable: converted runs no longer match; the helper is added only if missing.
"""
import re, sys
DEV = '०१२३४५६७८९'
HELPER = 'अक्षरप्रेषणम्'
SEND = 'एकप्रेषणम्'
def dnum(n): return ''.join(DEV[int(c)] for c in str(n))
def pnum(s): return int(''.join(str(DEV.index(c)) for c in s))

def main():
    a = sys.argv[1:]; path = a[0]; apply_ = '--apply' in a
    def opt(name, default=''): return a[a.index(name) + 1] if name in a else default
    skip = set(x for x in opt('--skip').split(',') if x)
    minrun = int(opt('--min', '3'))
    pat = re.compile(r'^(\s*)(\S+) भवति ' + SEND + r' (?:आरभ्य )?([०-९]+)(?: समाप्तम्)? ।(?: ॰@inl)?\s*$')
    L0 = open(path).read().split('\n')
    DEVW = 'अष्टकॱउपकरणचतुरष्टकनिधानम् आरभ्य २६८४३५७३६ ऽ'
    b1 = re.compile(r'^(\s*)यदि वाहसक्रियः समम् ० आदि\s*$')
    b2 = re.compile(r'^\s*(\S+) भवति ' + re.escape(DEVW) + r' ([०-९]+) समाप्तम् ।\s*$')
    b4 = re.compile(r'^\s*(\S+) भवति ' + SEND + r' आरभ्य ([०-९]+) समाप्तम् ।\s*$')
    L = []; i = 0; MARK = ' ॰@inl'
    while i < len(L0):
        m1 = b1.match(L0[i])
        if m1 and i + 4 < len(L0):
            m2 = b2.match(L0[i + 1]); m4 = b4.match(L0[i + 3])
            if (m2 and m4 and L0[i + 2].strip() == 'इति अन्यथा आदि' and L0[i + 4].strip() == 'इति'
                    and m2.group(1) == m4.group(1) and m2.group(2) == m4.group(2)):
                L.append(f'{m1.group(1)}{m2.group(1)} भवति {SEND} {m2.group(2)} ।{MARK}'); i += 5; continue
        L.append(L0[i]); i += 1
    def restore(line):
        if not line.endswith(MARK): return [line]
        m = pat.match(line[:-len(MARK)]); ind, var, v = m.group(1), m.group(2), m.group(3)
        return [f'{ind}यदि वाहसक्रियः समम् ० आदि', f'{ind}    {var} भवति {DEVW} {v} समाप्तम् ।', f'{ind}इति अन्यथा आदि',
                f'{ind}    {var} भवति {SEND} आरभ्य {v} समाप्तम् ।', f'{ind}इति']
    hdr = re.compile(r'^\s*(?:सार्वजनिक\s+)?वृत्तिः\s+(\S+)')
    out = []; i = 0; routine = None; nruns = 0; nchars = 0; ncalls = 0; per = {}
    while i < len(L):
        m0 = hdr.match(L[i])
        if m0: routine = m0.group(1)
        m = pat.match(L[i])
        if not m or routine in skip or routine in (SEND, HELPER):
            out += restore(L[i]); i += 1; continue
        # collect a run: same indent, same variable; comment lines in between are carried along
        ind, var = m.group(1), m.group(2)
        vals = [pnum(m.group(3))]; comments = []; j = i + 1; pend = []
        while j < len(L):
            s = L[j].strip()
            if s.startswith('॰') and not s.startswith('॰@'):
                pend.append(L[j]); j += 1; continue
            mm = pat.match(L[j])
            if mm and mm.group(1) == ind and mm.group(2) == var and pnum(mm.group(3)) < 256:
                comments += pend; pend = []; vals.append(pnum(mm.group(3))); j += 1; continue
            break
        j -= len(pend)                      # trailing comments belong to what follows
        if len(vals) < minrun or vals[0] > 255:
            out += restore(L[i]); i += 1; continue
        nruns += 1; nchars += len(vals); per[routine] = per.get(routine, 0) + len(vals)
        out += comments
        k = 0
        while k < len(vals):
            n = min(8, len(vals) - k)
            if n == 8 and vals[k + 7] >= 128: n = 7
            chunk = vals[k:k + n]
            if n == 1:
                out.append(f'{ind}{var} भवति {SEND} {dnum(chunk[0])} ।')
            else:
                packed = sum(b << (8 * t) for t, b in enumerate(chunk))
                txt = ''.join(chr(b) if 32 <= b < 127 else '\\%d' % b for b in chunk)
                out.append(f'{ind}{var} भवति {HELPER} आरभ्य {dnum(packed)} ऽ {dnum(n)} समाप्तम् । ॰ "{txt}"')
            ncalls += 1; k += n
        i = j
    text = '\n'.join(out)
    print(f'{path}: {nruns} runs, {nchars} characters -> {ncalls} calls; estimate -{nchars * 20 - ncalls * 32} octets', file=sys.stderr)
    if '--per' in a:
        for r, n in sorted(per.items(), key=lambda x: -x[1]): print(n, r, file=sys.stderr)
    if not apply_: return
    if f'वृत्तिः {HELPER} ' not in text and nruns:
        # place the helper right after एकप्रेषणम् so that it is defined next to what it wraps
        o = text.split('\n'); pos = None; inside = False
        for n_, l in enumerate(o):
            if re.match(r'^वृत्तिः ' + SEND + r' ', l): inside = True
            if inside and l.rstrip() == 'इति': pos = n_ + 1; break
        helper = ['',
                  '॰ Send the low `ग` octets of `म`, lowest first (literal text packed 8 octets to a word).',
                  f'वृत्तिः {HELPER} आदाय म ॱॱ न६४ ऽ ग ॱॱ न६४ ददाति न६४ आदि',
                  '    चरः अ ॱॱ न६४ भवति ० ।',
                  '    यदि वाहसक्रियः समम् ० आदि',
                  '        यावत् ग अधिकम् ० आदि',
                  '            अ भवति अष्टकॱउपकरणचतुरष्टकनिधानम् आरभ्य २६८४३५७३६ ऽ आरभ्य म युक् २५५ समाप्तम् समाप्तम् ।',
                  '            म भवति म दक्षिणसृ ८ ।',
                  '            ग भवति ग वियोगः १ ।',
                  '        इति',
                  '        प्रत्यागमनम् अ ।',
                  '    इति',
                  '    यावत् ग अधिकम् ० आदि',
                  f'        अ भवति {SEND} आरभ्य म युक् २५५ समाप्तम् ।',
                  '        म भवति म दक्षिणसृ ८ ।',
                  '        ग भवति ग वियोगः १ ।',
                  '    इति',
                  '    प्रत्यागमनम् अ ।',
                  'इति']
        o[pos:pos] = helper
        text = '\n'.join(o)
    open(path, 'w').write(text)
main()
