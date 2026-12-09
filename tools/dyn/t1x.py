"""Translate the compact notation of tools/tls/t1dsl.py into Sassembly (.t1), with a few additions used by the
dynamic-table code (tools/dyn/*.src):

    arr buf b            local byte array (w = 64-bit words)
    `raw`[i] = e         assignment to a name copied verbatim (another module's array)
    } else if a == b {   chained condition
    say "text"           print ASCII text on the console, 8 octets per call of the routine named by SAY
    msg "text"           append ASCII text to the reply buffer, 8 octets per call of the routine named by MSG
    a <= b, a >= b       written out as a < b + 1, a + 1 > b
    len(x)               number of elements of array x
    K'WORD'              the word (at most 8 letters) packed into one number, first letter highest

Everything that runs is the generated .t1; this file only saves typing."""
import os
import re
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tls"))
from t1dsl import CMP, Expr, G, N, Names  # noqa: E402


def split_cmp(cond):
    depth = 0
    i = 0
    while i < len(cond):
        c = cond[i]
        if c in "([":
            depth += 1
        elif c in ")]":
            depth -= 1
        elif c == "`":
            i = cond.index("`", i + 1)
        elif depth == 0:
            two = cond[i:i + 2]
            if two in ("==", "!=", "<=", ">="):
                return cond[:i], two, cond[i + 2:]
            if two in ("<<", ">>"):
                i += 2
                continue
            if c in "<>":
                return cond[:i], c, cond[i + 1:]
        i += 1
    raise SystemExit(f"no comparison in condition {cond!r}")


def pack8(text):
    out = []
    data = text.encode("ascii")
    for i in range(0, len(data), 8):
        v = 0
        for ch in data[i:i + 8]:
            v = v * 256 + ch
        out.append(v)
    return out


def compile_x(src, table, say="say8", msg="msg8"):
    names = Names(table)
    out = []
    ind = 0
    infn = False

    def ex(t):
        return Expr(t, names).full()

    def emit(s):
        out.append("    " * ind + s)

    def cond(kw, text):
        a, op, b = split_cmp(text)
        if op == "<=":
            op, b = "<", f"({b}) + 1"
        elif op == ">=":
            op, a = ">", f"({a}) + 1"
        ea, eb = ex(a), ex(b)
        wa = ea[0] if ea[1] else G(ea[0])
        wb = eb[0] if eb[1] else G(eb[0])
        emit(f"{kw} {wa} {CMP[op]} {wb} आदि")

    opened = []  # per open block: number of extra `इति` owed by else-if chains
    def length_of(m):
        return "`" + names(m.group(1)) + " ॱ दैर्घ्य`"

    def packed(m):
        return str(pack8(m.group(1))[0]) if len(m.group(1)) <= 8 else "0"

    for ln, line in enumerate(src.split("\n"), 1):
        s = line.strip()
        if not s.startswith(("#", "say ", "msg ")):
            s = re.sub(r"\blen\((\w+)\)", length_of, s)
            s = re.sub(r"\bK'([A-Z_0-9]+)'", packed, s)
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
            elif w[0] == "arr":
                ty = "अ८" if w[2] == "b" else "न६४"
                emit(f"चरः {names(w[1])} ॱॱ अङ्कः अन्तः {ty} भवति ० ।")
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
                opened = []
                emit("चरः अव ॱॱ न६४ भवति ० ।")
            elif s == "end":
                assert not opened, "unclosed block"
                out.append("इति")
                ind = 0
                infn = False
            elif s == "}":
                extra = opened.pop()
                for _ in range(extra + 1):
                    ind -= 1
                    emit("इति")
            elif s == "} else {":
                ind -= 1
                emit("इति अन्यथा आदि")
                ind += 1
            elif s.startswith("} else if "):
                assert s.endswith("{"), "missing {"
                ind -= 1
                emit("इति अन्यथा आदि")
                ind += 1
                cond("यदि", s[len("} else if "):-1].strip())
                ind += 1
                opened[-1] += 1
            elif w[0] in ("if", "while"):
                assert s.endswith("{"), "missing {"
                cond("यदि" if w[0] == "if" else "यावत्", s[len(w[0]):-1].strip())
                ind += 1
                opened.append(0)
            elif w[0] in ("say", "msg"):
                text = s[s.index('"') + 1:s.rindex('"')].replace("\\n", "\n")
                fn = names(say if w[0] == "say" else msg)
                for v in pack8(text):
                    emit(f"अव भवति {fn} {N(v)} ।")
            elif w[0] == "return":
                emit(f"प्रत्यागमनम् {ex(s[6:])[0]} ।")
            elif w[0] == "var":
                m = re.match(r"var (\w+) = (.*)$", s)
                emit(f"चरः {names(m.group(1))} ॱॱ न६४ भवति {ex(m.group(2))[0]} ।")
            else:
                lhs = None
                m = re.match(r"(`[^`]+`|[A-Za-z_]\w*)\s*", s)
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
                    target = lhs[0][1:-1] if lhs[0].startswith("`") else names(lhs[0])
                    if lhs[1] is not None:
                        emit(f"{target} अङ्कः {ex(lhs[1])[0]} अन्तः भवति {rhs} ।")
                    else:
                        emit(f"{target} भवति {rhs} ।")
                else:
                    emit(f"अव भवति {ex(s)[0]} ।")
        except SystemExit:
            raise
        except Exception as e:
            raise SystemExit(f"line {ln}: {line!r}: {e!r}")
    return "\n".join(out) + "\n"
