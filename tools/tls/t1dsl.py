"""A very small ASCII notation that is translated line by line into Sassembly (.t1).

It exists only so that the TLS module can be written and reviewed in a compact form;
everything that runs is the generated .t1. The notation:

    module NAME                      (NAME is looked up in the name table)
    import NAME
    global x = 5                     module scalar
    garr buf b 64                    module byte array with 64 elements (w = 64-bit words)
    fn name(a, b[], c[]w) pub        routine; [] = byte array parameter, []w = word array
        var x = a + 1
        x = (x << 3) & 0xff
        b[x] = c[2] ^ 7              ^ is xor, written out as a + b - 2(a AND b)
        if x == 3 { ... } else { ... }
        while x < 9 { ... }
        f(x, b)                      call, result discarded
        `Mॱa`[i] = x                 element of another module's array (backticks: copied verbatim)
        return x
    end

Operators, loosest first:  ^   &   << >>   + -   * / %.  Conditions are a single
comparison (== != < >).  `name` in backticks is copied verbatim (foreign routines).
Every sub-expression is emitted with explicit grouping, so nothing depends on the
target language's precedence.
"""
import re

DG = "०१२३४५६७८९"
LET = dict(zip("abcdefghijklmnopqrstuvwxyz", "कखगघचछजझटठडढतथदधनपफबभमयरलव"))
RESERVED = {"न६४", "अ८"}


def N(n):
    return "".join(DG[int(c)] for c in str(n))


def G(e):
    return f"आरभ्य {e} समाप्तम्"


class Names:
    def __init__(self, table):
        self.table = dict(table)
        self.used = {}

    def __call__(self, ident):
        if ident in self.table:
            out = self.table[ident]
        else:
            out = "".join(LET[c] if c in LET else DG[int(c)] if c.isdigit() else "ञ" for c in ident.lower())
        if out in RESERVED:
            raise SystemExit(f"identifier {ident} maps to reserved word {out}")
        if self.used.setdefault(out, ident) != ident:
            raise SystemExit(f"identifiers {ident} and {self.used[out]} both map to {out}")
        return out


TOK = re.compile(r"\s*(?:(0x[0-9a-fA-F]+|\d+)|(`[^`]+`)|([A-Za-z_][A-Za-z_0-9]*)|(<<|>>|==|!=|[-+*/%&^()\[\],<>]))")
BIN = {"+": "योगः", "-": "वियोगः", "*": "गुणनम्", "/": "विभाजनम्", "%": "शेषः", "&": "युक्", "<<": "वामसृ", ">>": "दक्षिणसृ"}
LEVELS = [["^"], ["&"], ["<<", ">>"], ["+", "-"], ["*", "/", "%"]]
CMP = {"==": "समम्", "!=": "असमम्", "<": "न्यूनम्", ">": "अधिकम्"}


class Expr:
    def __init__(self, text, names):
        self.toks = []
        pos = 0
        text = text.strip()
        while pos < len(text):
            m = TOK.match(text, pos)
            if not m:
                raise SystemExit(f"cannot tokenise: {text[pos:]!r} in {text!r}")
            pos = m.end()
            if m.group(1):
                self.toks.append(("num", int(m.group(1), 0)))
            elif m.group(2):
                self.toks.append(("raw", m.group(2)[1:-1]))
            elif m.group(3):
                self.toks.append(("id", m.group(3)))
            else:
                self.toks.append(("op", m.group(4)))
        self.i = 0
        self.names = names
        self.src = text

    def peek(self):
        return self.toks[self.i] if self.i < len(self.toks) else ("end", None)

    def take(self, kind=None, val=None):
        t = self.peek()
        if (kind and t[0] != kind) or (val is not None and t[1] != val):
            raise SystemExit(f"expected {val or kind}, got {t} in {self.src!r}")
        self.i += 1
        return t

    def wrap(self, e):
        return e[0] if e[1] else G(e[0])

    def level(self, k):
        if k == len(LEVELS):
            return self.primary()
        left = self.level(k + 1)
        while self.peek()[0] == "op" and self.peek()[1] in LEVELS[k]:
            op = self.take()[1]
            right = self.level(k + 1)
            a, b = self.wrap(left), self.wrap(right)
            if op == "^":
                left = (f"{G(f'{a} योगः {b}')} वियोगः {G(G(f'{a} युक् {b}') + ' वामसृ १')}", False)
            else:
                left = (f"{a} {BIN[op]} {b}", False)
        return left

    def primary(self):
        t = self.take()
        if t[0] == "num":
            return (N(t[1]), True)
        if t == ("op", "("):
            e = self.level(0)
            self.take("op", ")")
            return e
        if t[0] in ("id", "raw"):
            name = self.names(t[1]) if t[0] == "id" else t[1]
            nxt = self.peek()
            if nxt == ("op", "["):
                self.take()
                idx = self.level(0)
                self.take("op", "]")
                return (f"{name} अङ्कः {idx[0]} अन्तः", False)
            if nxt == ("op", "("):
                self.take()
                args = []
                if self.peek() != ("op", ")"):
                    args.append(self.wrap(self.level(0)))
                    while self.peek() == ("op", ","):
                        self.take()
                        args.append(self.wrap(self.level(0)))
                self.take("op", ")")
                if not args:
                    return (name, False)
                return (f"{name} आरभ्य {' ऽ '.join(args)} समाप्तम्", False)
            return (name, True)
        raise SystemExit(f"unexpected {t} in {self.src!r}")

    def full(self):
        e = self.level(0)
        if self.peek()[0] != "end":
            raise SystemExit(f"trailing tokens {self.toks[self.i:]} in {self.src!r}")
        return e


def split_cmp(cond):
    depth = 0
    i = 0
    while i < len(cond):
        c = cond[i]
        if c in "([":
            depth += 1
        elif c in ")]":
            depth -= 1
        elif depth == 0:
            two = cond[i:i + 2]
            if two in ("==", "!="):
                return cond[:i], two, cond[i + 2:]
            if two in ("<<", ">>"):
                i += 2
                continue
            if c in "<>":
                return cond[:i], c, cond[i + 1:]
        i += 1
    raise SystemExit(f"no comparison in condition {cond!r}")


def compile_dsl(src, table):
    names = Names(table)
    out = []
    init = []          # array sizing statements, emitted into the routine named by `initfn`
    ind = 0
    infn = False

    def ex(t):
        return Expr(t, names).full()

    def emit(s):
        out.append("    " * ind + s)

    for ln, line in enumerate(src.split("\n"), 1):
        s = line.strip()
        try:
            if not s:
                if not infn:
                    out.append("")
                continue
            if s.startswith("#"):
                emit("॰ " + s[1:].strip())
                continue
            w = s.split()
            if w[0] == "module":
                out.append(f"मण्डलम् {names(w[1])} ॥")
            elif w[0] == "import":
                out.append(f"आयातः {w[1][1:-1] if w[1].startswith('`') else names(w[1])} ।")
            elif w[0] == "global":
                m = re.match(r"global (\w+) = (\w+)$", s)
                out.append(f"सार्वजनिक चरः {names(m.group(1))} ॱॱ न६४ भवति {N(int(m.group(2), 0))} ।")
            elif w[0] == "garr":
                ty = "अ८" if w[2] == "b" else "न६४"
                out.append(f"सार्वजनिक चरः {names(w[1])} ॱॱ अङ्कः अन्तः {ty} भवति ० ।")
                init.append(f"    {names(w[1])} अङ्कः {N(int(w[3]) - 1)} अन्तः भवति ० ।")
            elif w[0] == "fn":
                m = re.match(r"fn (\w+)\((.*)\)\s*(pub)?$", s)
                ps = []
                for p in [x.strip() for x in m.group(2).split(",") if x.strip()]:
                    if p.endswith("[]w"):
                        ps.append(f"{names(p[:-3])} ॱॱ अङ्कः अन्तः न६४")
                    elif p.endswith("[]"):
                        ps.append(f"{names(p[:-2])} ॱॱ अङ्कः अन्तः अ८")
                    else:
                        ps.append(f"{names(p)} ॱॱ न६४")
                head = ("सार्वजनिक " if m.group(3) else "") + f"वृत्तिः {names(m.group(1))}"
                if ps:
                    head += " आदाय " + " ऽ ".join(ps)
                out.append(head + " ददाति न६४ आदि")
                ind = 1
                infn = True
                emit("चरः अव ॱॱ न६४ भवति ० ।")
            elif s == "sizes":
                out.extend(init)
            elif s == "end":
                out.append("इति")
                ind = 0
                infn = False
            elif s == "}":
                ind -= 1
                emit("इति")
            elif s == "} else {":
                ind -= 1
                emit("इति अन्यथा आदि")
                ind += 1
            elif w[0] in ("if", "while"):
                assert s.endswith("{"), "missing {"
                a, op, b = split_cmp(s[len(w[0]):-1].strip())
                ea, eb = ex(a), ex(b)
                wa = ea[0] if ea[1] else G(ea[0])
                wb = eb[0] if eb[1] else G(eb[0])
                emit(f"{'यदि' if w[0] == 'if' else 'यावत्'} {wa} {CMP[op]} {wb} आदि")
                ind += 1
            elif w[0] == "return":
                emit(f"प्रत्यागमनम् {ex(s[6:])[0]} ।")
            elif w[0] == "var":
                m = re.match(r"var (\w+) = (.*)$", s)
                emit(f"चरः {names(m.group(1))} ॱॱ न६४ भवति {ex(m.group(2))[0]} ।")
            else:
                lhs = None
                m = re.match(r"([A-Za-z_]\w*|`[^`]+`)\s*", s)
                if m:
                    j = m.end()
                    idx = None
                    if j < len(s) and s[j] == "[":
                        d = 0
                        for k in range(j, len(s)):
                            d += s[k] == "["
                            d -= s[k] == "]"
                            if d == 0:
                                break
                        idx = s[j + 1:k]
                        j = k + 1
                    rest = s[j:].lstrip()
                    if rest.startswith("=") and not rest.startswith("=="):
                        lhs = (m.group(1), idx, rest[1:])
                if lhs:
                    rhs = ex(lhs[2])[0]
                    nm = lhs[0][1:-1] if lhs[0].startswith("`") else names(lhs[0])
                    if lhs[1] is not None:
                        emit(f"{nm} अङ्कः {ex(lhs[1])[0]} अन्तः भवति {rhs} ।")
                    else:
                        emit(f"{nm} भवति {rhs} ।")
                else:
                    emit(f"अव भवति {ex(s)[0]} ।")
        except SystemExit:
            raise
        except Exception as e:
            raise SystemExit(f"line {ln}: {line!r}: {e!r}")
    return "\n".join(out) + "\n"
