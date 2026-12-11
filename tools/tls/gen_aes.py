"""AES-128-GCM and AES-256-GCM for src/tls13.t1 (TLS_AES_128_GCM_SHA256, v0.9.10 also TLS_AES_256_GCM_SHA384), in
the notation of t1dsl.py.

emit(E, block) appends the routines. Nothing here reads a table at a secret index and no branch depends on
key, plaintext or hash state:

  * AES is bit-sliced. A batch of four blocks is held as eight 64-bit words, word b holding bit b of all
    64 octets. The S-box is computed, not looked up: the octet is moved to the tower field GF((2^4)^2),
    inverted there with five 4-bit multiplications (AND / XOR of whole words) and moved back together with
    the affine map. The basis-change matrices are derived below from the field definitions and the whole
    construction is checked against the S-box definition for all 256 inputs before anything is emitted.
  * GHASH multiplies with integer multiplications of words that hold every fourth bit (the construction of
    BearSSL's ghash_ctmul64): a fixed sequence of AND, shift, multiply and XOR. It was first written out in
    Python and compared with a bit-by-bit multiplication on 2,000 random pairs.
  * Key expansion uses the same S-box routine. The round keys of the two directions are kept (slot 0 = the
    key we read with, slot 1 = the key we write with) and rebuilt only when the key changes.
"""
ALL = (1 << 64) - 1
AES_POLY = 0x11B


def gmul8(a, b):
    r = 0
    while b:
        if b & 1:
            r ^= a
        a <<= 1
        if a & 0x100:
            a ^= AES_POLY
        b >>= 1
    return r


def gmul4(a, b):
    r = 0
    for i in range(4):
        if (b >> i) & 1:
            r ^= a << i
    for k in (6, 5, 4):
        if (r >> k) & 1:
            r ^= (1 << k) | (1 << (k - 4)) | (1 << (k - 3))      # x^4 = x + 1
    return r


def sbox_def(x):
    inv = 0 if x == 0 else next(y for y in range(1, 256) if gmul8(x, y) == 1)
    r = 0
    for i in range(8):
        bit = ((inv >> i) ^ (inv >> ((i + 4) % 8)) ^ (inv >> ((i + 5) % 8)) ^ (inv >> ((i + 6) % 8)) ^ (inv >> ((i + 7) % 8)) ^ (0x63 >> i)) & 1
        r |= bit << i
    return r


SBOX = [sbox_def(x) for x in range(256)]
# lambda with y^2 + y + lambda irreducible over GF(16): no root in GF(16)
LAM = next(l for l in range(1, 16) if all(gmul4(y, y) ^ y ^ l for y in range(16)))


def tmul(a, b):
    """Product in GF(16)[y] / (y^2 + y + LAM); an element is (high << 4) | low."""
    ah, al, bh, bl = a >> 4, a & 15, b >> 4, b & 15
    hh = gmul4(ah, bh)
    return ((hh ^ gmul4(ah, bl) ^ gmul4(al, bh)) << 4) | (gmul4(hh, LAM) ^ gmul4(al, bl))


def _root():
    for beta in range(2, 256):
        pw = [1]
        for _ in range(8):
            pw.append(tmul(pw[-1], beta))
        if pw[8] ^ pw[4] ^ pw[3] ^ pw[1] ^ pw[0] == 0:
            return pw[:8]
    raise SystemExit("no root of the AES polynomial in the tower field")


BETA = _root()                                   # BETA[i] = image of x^i


def rows_from_cols(cols):
    """Matrix as eight row masks (row r = which input bits feed output bit r) from the images of the unit vectors."""
    return [sum(((cols[j] >> r) & 1) << j for j in range(8)) for r in range(8)]


def apply(rows, v):
    return sum((bin(rows[r] & v).count("1") & 1) << r for r in range(8))


def invert(rows):
    cols = [None] * 8
    for v in range(256):
        w = apply(rows, v)
        if w and w & (w - 1) == 0:
            cols[w.bit_length() - 1] = v
    assert None not in cols
    return rows_from_cols(cols)


M_IN = rows_from_cols(BETA)
# the affine map of the S-box without its constant: bit i = b(i) + b(i+4) + b(i+5) + b(i+6) + b(i+7)
AFF = [sum(1 << ((i + k) % 8) for k in (0, 4, 5, 6, 7)) for i in range(8)]
_BACK = invert(M_IN)
M_OUT = rows_from_cols([apply(AFF, apply(_BACK, 1 << j)) for j in range(8)])
# low nibble of the result = LAM * ah^2 + al^2 ; high nibble 0
M_D = rows_from_cols([gmul4(LAM, gmul4(v >> 4, v >> 4)) ^ gmul4(v & 15, v & 15) for v in (1 << j for j in range(8))])
M_SQ = rows_from_cols([gmul4(v, v) if v < 16 else 0 for v in (1 << j for j in range(8))])


def sbox_model(x):
    """Exactly the steps the emitted a_sbox performs, on one octet."""
    t = apply(M_IN, x)
    e = apply(M_D, t)
    ah, al = t >> 4, t & 15
    d = gmul4(ah, al) ^ (e & 15)
    d2 = apply(M_SQ, d)
    d4 = apply(M_SQ, d2)
    d8 = apply(M_SQ, d4)
    dinv = gmul4(gmul4(d2, d4), d8)
    o = (gmul4(ah, dinv) << 4) | gmul4(ah ^ al, dinv)
    return apply(M_OUT, o) ^ 0x63


assert all(sbox_model(x) == SBOX[x] for x in range(256)), "tower-field S-box does not match the definition"
assert SBOX[0] == 0x63 and SBOX[0x53] == 0xED and SBOX[0xFF] == 0x16


def paar(rows, names, fresh):
    """Straight-line XOR program for the linear map rows (masks over the inputs names), sharing common pairs
    greedily (Paar). Returns (statements, name of each output). No output is empty."""
    sets = [{names[j] for j in range(len(names)) if (r >> j) & 1} for r in rows]
    assert all(sets)
    out = []
    while True:
        count = {}
        for st in sets:
            lst = sorted(st)
            for i in range(len(lst)):
                for j in range(i + 1, len(lst)):
                    count[(lst[i], lst[j])] = count.get((lst[i], lst[j]), 0) + 1
        if not count:
            break
        (x, y), _ = max(sorted(count.items()), key=lambda kv: kv[1])
        n = fresh()
        out.append(f"    var {n} = {x} ^ {y}")
        for st in sets:
            if x in st and y in st:
                st.discard(x)
                st.discard(y)
                st.add(n)
    return out, [next(iter(st)) for st in sets]


def mul4_code(d, a, b):
    """d[0..4) = a * b in GF(16); a, b, d are lists of four names. 16 AND, 15 XOR."""
    t = []
    out = []
    for k in range(7):
        terms = [f"({a[i]} & {b[k - i]})" for i in range(4) if 0 <= k - i < 4]
        e = terms[0]
        for x in terms[1:]:
            e = f"({e} ^ {x})"
        t.append(f"{d[0]}t{k}")
        out.append(f"    var {t[k]} = {e[1:-1] if len(terms) > 1 else e[1:-1]}")
    # x^4 = x + 1, x^5 = x^2 + x, x^6 = x^3 + x^2
    out.append(f"    var {d[0]} = {t[0]} ^ {t[4]}")
    out.append(f"    var {d[1]} = ({t[1]} ^ {t[4]}) ^ {t[5]}")
    out.append(f"    var {d[2]} = ({t[2]} ^ {t[5]}) ^ {t[6]}")
    out.append(f"    var {d[3]} = {t[3]} ^ {t[6]}")
    return out


def sbox_program():
    """The S-box as statements on the locals x0..x7 (bit planes in), leaving the result in the returned names."""
    cnt = [0]

    def fresh():
        cnt[0] += 1
        return f"n{cnt[0]}"
    xs = [f"x{i}" for i in range(8)]
    # one linear layer from the input: t (8), e = M_D t (4), ah ^ al (4)
    comp = lambda rows: [sum(((bin(r & apply_col(j)).count("1") & 1) << j) for j in range(8)) for r in rows]

    def apply_col(j):
        return apply(M_IN, 1 << j)
    md_in = comp(M_D[:4])
    sum_rows = [M_IN[i] ^ M_IN[4 + i] for i in range(4)]
    code, names = paar(M_IN + md_in + sum_rows, xs, fresh)
    t, e, sm = names[:8], names[8:12], names[12:16]
    al, ah = t[:4], t[4:]
    d = [f"da{i}" for i in range(4)]
    code += mul4_code(d, ah, al)
    dd = []
    for i in range(4):
        n = fresh()
        code.append(f"    var {n} = {d[i]} ^ {e[i]}")
        dd.append(n)
    # squarings in GF(16): linear on four inputs
    sq4 = M_SQ[:4]
    c2, d2 = paar(sq4, dd, fresh)
    c4, d4 = paar(sq4, d2, fresh)
    c8, d8 = paar(sq4, d4, fresh)
    code += c2 + c4 + c8
    p1 = [f"db{i}" for i in range(4)]
    dinv = [f"dc{i}" for i in range(4)]
    code += mul4_code(p1, d2, d4)
    code += mul4_code(dinv, p1, d8)
    oh = [f"dd{i}" for i in range(4)]
    ol = [f"de{i}" for i in range(4)]
    code += mul4_code(oh, ah, dinv)
    code += mul4_code(ol, sm, dinv)
    co, outs = paar(M_OUT, ol + oh, fresh)
    code += co
    return code, outs


def _run_program(x):
    """Evaluate the emitted program on one octet (bit i of x in plane i)."""
    code, outs = sbox_program()
    env = {f"x{i}": (x >> i) & 1 for i in range(8)}
    for ln in code:
        name, expr = ln.strip()[4:].split(" = ", 1)
        env[name] = eval(expr, {}, env)
    v = sum((env[outs[i]] & 1) << i for i in range(8))
    return v ^ 0x63


assert all(_run_program(x) == SBOX[x] for x in range(256)), "straight-line S-box program is wrong"


# slots of eight words in aw[]: the state at 0, two scratch slots of MixColumns
TT, RR = 8, 16


def rep16(nib_mask, nibbles):
    """16-bit pattern with nib_mask in the given nibbles, repeated over 64 bits."""
    g = sum(nib_mask << (4 * n) for n in nibbles)
    return g | (g << 16) | (g << 32) | (g << 48)


def emit(E, block):
    nl = "\n"
    PACKDECL = nl.join(f"    var w{b} = 0" for b in range(8))
    PACKBODY = nl.join(f"        w{b} = (w{b} << 8) + ((x >> {8 * b}) & 255)" if b else "        w0 = (w0 << 8) + (x & 255)" for b in range(8))
    PACKSTORE = nl.join(f"    aw[{b}] = w{b}" for b in range(8))
    UNPACKLOAD = nl.join(f"    var w{b} = aw[{b}]" for b in range(8))
    UNPACKEXPR = " + ".join(f"(((w{b} >> gs) & 255) << {8 * b})" if b else "((w0 >> gs) & 255)" for b in range(8))
    code, outs = sbox_program()
    SBOXLOAD = nl.join(f"    var x{b} = aw[{b}]" for b in range(8))
    SBOXCODE = nl.join(code)
    SBOXSTORE = nl.join(f"    aw[{b}] = {ALL} - {outs[b]}" if (0x63 >> b) & 1 else f"    aw[{b}] = {outs[b]}" for b in range(8))
    block(f"""
# ---- AES-128-GCM (bit-sliced; see tools/tls/gen_aes.py) ----
# The 64 octets akb[] as eight words aw[0 .. 8): bit i of word b is bit b of octet i. v0.9.9: eight octets at a
# time, as an 8 x 8 bit matrix that a_tr transposes (about half the instructions of one bit at a time).
fn a_pack()
    var g = 8
    var m = 0
    var x = 0
{PACKDECL}
    while g > 0 {{
        g = g - 1
        x = 0
        m = 8
        while m > 0 {{
            m = m - 1
            x = (x << 8) + akb[(g << 3) + m]
        }}
        x = a_tr(x)
{PACKBODY}
    }}
{PACKSTORE}
    return 0
end

fn a_unpack()
    var g = 0
    var m = 0
    var x = 0
    var gs = 0
{UNPACKLOAD}
    while g < 8 {{
        x = a_tr({UNPACKEXPR})
        m = 0
        while m < 8 {{
            akb[(g << 3) + m] = x & 255
            x = x >> 8
            m = m + 1
        }}
        gs = gs + 8
        g = g + 1
    }}
    return 0
end

# Bit 8 m + b of x to bit 8 b + m (three swaps of bit groups; Hacker's Delight 7-3).
fn a_tr(xz)
    var x = xz
    var t = ((x >> 7) ^ x) & {0x00AA00AA00AA00AA}
    x = (x ^ t) ^ (t << 7)
    t = ((x >> 14) ^ x) & {0x0000CCCC0000CCCC}
    x = (x ^ t) ^ (t << 14)
    t = ((x >> 28) ^ x) & {0x00000000F0F0F0F0}
    return (x ^ t) ^ (t << 28)
end

# The S-box on all 64 octets of the state aw[0 .. 8): a fixed sequence of AND and XOR on whole words
# (tower field GF((2^4)^2); generated and checked for all 256 inputs by tools/tls/gen_aes.py).
fn a_sbox()
{SBOXLOAD}
{SBOXCODE}
{SBOXSTORE}
    return 0
end

# ShiftRows: octet 4 c + r of a block (row r, column c) takes the octet of row r, column c + r.
fn a_sr()
    var b = 0
    var w = 0
    var v = 0
    var x = 0
    var y = 0
    while b < 8 {{
        w = aw[b]
        v = w & {rep16(1, range(4))}
""")
    for r in (1, 2, 3):
        E(f"        x = w & {rep16(1 << r, range(4))}")
        E(f"        y = x >> {4 * r}")
        E(f"        v = v + (y & {rep16(1 << r, range(4 - r))})")
        E(f"        y = x << {16 - 4 * r}")
        E(f"        v = v + (y & {rep16(1 << r, range(4 - r, 4))})")
    block(f"""
        aw[b] = v
        b = b + 1
    }}
    return 0
end

# MixColumns: row r becomes 2 a(r) + 3 a(r+1) + a(r+2) + a(r+3) = x (a(r) + a(r+1)) + a(r+1) + a(r+2) + a(r+3);
# then the round key words rkp[k .. k+8) are added (v0.9.9: AddRoundKey as part of the last store).
fn a_mc(k)
    var b = 0
    var w = 0
    var p = 0
    var q = 0
    var s = 0
    var y = 0
    while b < 8 {{
        w = aw[b]
        y = w >> 1
        p = y & {rep16(7, range(4))}
        y = w << 3
        p = p + (y & {rep16(8, range(4))})
        y = w >> 2
        q = y & {rep16(3, range(4))}
        y = w << 2
        q = q + (y & {rep16(12, range(4))})
        y = w >> 3
        s = y & {rep16(1, range(4))}
        y = w << 1
        s = s + (y & {rep16(14, range(4))})
        aw[{TT} + b] = w ^ p
        aw[{RR} + b] = (p ^ q) ^ s
        b = b + 1
    }}
    y = aw[{TT + 7}]
    b = 0
    while b < 8 {{
        w = aw[{RR} + b]
        if b > 0 {{
            w = w ^ aw[{TT - 1} + b]
        }}
        if ((27 >> b) & 1) == 1 {{
            w = w ^ y
        }}
        aw[b] = w ^ rkp[k + b]
        b = b + 1
    }}
    return 0
end

# state = state XOR the round key words rkp[k .. k+8)
fn a_ark(k)
    var b = 0
    while b < 8 {{
        aw[b] = aw[b] ^ rkp[k + b]
        b = b + 1
    }}
    return 0
end

# AES encryption of the four blocks in akb[0 .. 64) with the round keys of slot c, in place: 10 rounds for a
# 16-octet key, 14 for a 32-octet key (akl).
fn a_enc(c)
    var k = c * 120
    var r = 1
    var nr = (akl >> 2) + 6
    a_pack()
    a_ark(k)
    while r < nr {{
        a_sbox()
        a_sr()
        a_mc(k + (r << 3))
        r = r + 1
    }}
    a_sbox()
    a_sr()
    a_ark(k + (nr << 3))
    a_unpack()
    return 0
end

# Key expansion for the key k[kp .. kp+akl) (16 or 32 octets) into slot c, and the GHASH key H = E(0) of that
# slot. A 32-octet key (AES-256) also passes word 4 of each 8 through the S-box, without rotation or constant.
fn a_key(k[], kp, c)
    var kl = akl
    var tot = (kl + 28) << 2
    var i = 0
    var j = 0
    var ro = 0
    var rc = 1
    var r = 0
    while i < kl {{
        ark[i] = k[kp + i]
        gk[(c << 5) + i] = k[kp + i]
        i = i + 1
    }}
    while i < tot {{
        r = i & (kl - 1)
        if (r & 15) == 0 {{
            ro = 0
            if r == 0 {{
                ro = 1
            }}
            j = 0
            while j < 4 {{
                akb[j] = ark[(i - 4) + ((j + ro) & 3)]
                j = j + 1
            }}
            a_pack()
            a_sbox()
            a_unpack()
            if ro == 1 {{
                akb[0] = akb[0] ^ rc
                rc = rc << 1
                if rc > 255 {{
                    rc = rc ^ 283
                }}
            }}
            j = 0
            while j < 4 {{
                ark[i + j] = ark[(i - kl) + j] ^ akb[j]
                j = j + 1
            }}
        }} else {{
            j = 0
            while j < 4 {{
                ark[i + j] = ark[(i - kl) + j] ^ ark[(i - 4) + j]
                j = j + 1
            }}
        }}
        i = i + 4
    }}
    r = 0
    while r < (tot >> 4) {{
        i = 0
        while i < 64 {{
            akb[i] = ark[(r << 4) + (i & 15)]
            i = i + 1
        }}
        a_pack()
        i = 0
        while i < 8 {{
            rkp[(c * 120) + (r << 3) + i] = aw[i]
            i = i + 1
        }}
        r = r + 1
    }}
    i = 0
    while i < 64 {{
        akb[i] = 0
        i = i + 1
    }}
    a_enc(c)
    r = 0
    j = 0
    i = 0
    while i < 8 {{
        r = (r << 8) + akb[i]
        j = (j << 8) + akb[8 + i]
        i = i + 1
    }}
    gh[c * 6] = j
    gh[(c * 6) + 1] = r
    gh[(c * 6) + 2] = j ^ r
    j = g_rev(j)
    r = g_rev(r)
    gh[(c * 6) + 3] = j
    gh[(c * 6) + 4] = r
    gh[(c * 6) + 5] = j ^ r
    i = 0
    while i < 240 {{
        ark[i] = 0
        i = i + 1
    }}
    gkv[c] = 1
    return 0
end

# Carry-less product of two 64-bit words, low 64 bits (BearSSL's bmul64): each word is split into four
# words holding every fourth bit, so that the carries of the integer products fall into the gaps.
fn g_bm(x, y)
    var xa = x & 1229782938247303441
    var ya = y & 1229782938247303441
    var xb = x & 2459565876494606882
    var yb = y & 2459565876494606882
    var xc = x & 4919131752989213764
    var yc = y & 4919131752989213764
    var xd = x & 9838263505978427528
    var yd = y & 9838263505978427528
    var z = ((((xa * ya) ^ (xb * yd)) ^ (xc * yc)) ^ (xd * yb)) & 1229782938247303441
    z = z + (((((xa * yb) ^ (xb * ya)) ^ (xc * yd)) ^ (xd * yc)) & 2459565876494606882)
    z = z + (((((xa * yc) ^ (xb * yb)) ^ (xc * ya)) ^ (xd * yd)) & 4919131752989213764)
    z = z + (((((xa * yd) ^ (xb * yc)) ^ (xc * yb)) ^ (xd * ya)) & 9838263505978427528)
    return z
end

# The 64 bits of x in reverse order.
fn g_rev(xz)
    var x = xz
    var y = 0
    y = x >> 1
    x = ((x & 6148914691236517205) << 1) + (y & 6148914691236517205)
    y = x >> 2
    x = ((x & 3689348814741910323) << 2) + (y & 3689348814741910323)
    y = x >> 4
    x = ((x & 1085102592571150095) << 4) + (y & 1085102592571150095)
    y = x >> 8
    x = ((x & 71777214294589695) << 8) + (y & 71777214294589695)
    y = x >> 16
    x = ((x & 281470681808895) << 16) + (y & 281470681808895)
    y = x >> 32
    return (x << 32) + y
end

# GHASH step: the block a[p .. p+n) (n <= 16, padded with zeros) is added to the state (gyh, gyl) and the
# state multiplied by H of slot c in GF(2^128): three carry-less products for the low halves and three on the
# bit-reversed words for the high halves (Karatsuba), then the reduction. A fixed sequence of operations.
fn g_blk(a[], p, n, c)
    var xh = 0
    var xl = 0
    var i = 0
    var b = 0
    var k = c * 6
    while i < 16 {{
        b = 0
        if i < n {{
            b = a[p + i]
        }}
        if i < 8 {{
            xh = (xh << 8) + b
        }} else {{
            xl = (xl << 8) + b
        }}
        i = i + 1
    }}
    xh = xh ^ gyh
    xl = xl ^ gyl
    var xhr = g_rev(xh)
    var xlr = g_rev(xl)
    var za = g_bm(xl, gh[k])
    var zb = g_bm(xh, gh[k + 1])
    var zc = g_bm(xl ^ xh, gh[k + 2])
    var zd = g_bm(xlr, gh[k + 3])
    var ze = g_bm(xhr, gh[k + 4])
    var zf = g_bm(xlr ^ xhr, gh[k + 5])
    zc = (zc ^ za) ^ zb
    zf = (zf ^ zd) ^ ze
    var t = g_rev(zd)
    zd = t >> 1
    t = g_rev(ze)
    ze = t >> 1
    t = g_rev(zf)
    zf = t >> 1
    var va = za
    var vb = zd ^ zc
    var vc = zb ^ zf
    var vd = ze
    t = vc >> 63
    vd = (vd << 1) + t
    t = vb >> 63
    vc = (vc << 1) + t
    t = va >> 63
    vb = (vb << 1) + t
    va = va << 1
    t = va >> 1
    vc = (vc ^ va) ^ t
    t = va >> 2
    vc = vc ^ t
    t = va >> 7
    vc = vc ^ t
    vb = ((vb ^ (va << 63)) ^ (va << 62)) ^ (va << 57)
    t = vb >> 1
    vd = (vd ^ vb) ^ t
    t = vb >> 2
    vd = vd ^ t
    t = vb >> 7
    vd = vd ^ t
    vc = ((vc ^ (vb << 63)) ^ (vb << 62)) ^ (vb << 57)
    gyh = vd
    gyl = vc
    return 0
end

# GHASH over a[p .. p+n) in blocks of 16.
fn g_data(a[], p, n, c)
    var off = 0
    var m = 0
    while off < n {{
        m = n - off
        if m > 16 {{
            m = 16
        }}
        g_blk(a, p + off, m, c)
        off = off + 16
    }}
    return 0
end

# The counter blocks nn[] || c0, c0 + 1, c0 + 2, c0 + 3 into akb[] and their encryption in place.
fn a_ctr(c0, c)
    var j = 0
    var i = 0
    var v = 0
    while j < 4 {{
        i = 0
        while i < 12 {{
            akb[(j << 4) + i] = nn[i]
            i = i + 1
        }}
        v = c0 + j
        akb[(j << 4) + 12] = (v >> 24) & 255
        akb[(j << 4) + 13] = (v >> 16) & 255
        akb[(j << 4) + 14] = (v >> 8) & 255
        akb[(j << 4) + 15] = v & 255
        j = j + 1
    }}
    return a_enc(c)
end

# The tag of the message into tg[]: GHASH state after the lengths block, XOR the mask gtm[].
fn g_tag(n, c)
    var i = 0
    var v = 0
    while i < 16 {{
        pyb[i] = 0
        i = i + 1
    }}
    v = adn << 3
    pyb[6] = v >> 8
    pyb[7] = v & 255
    v = n << 3
    pyb[12] = (v >> 24) & 255
    pyb[13] = (v >> 16) & 255
    pyb[14] = (v >> 8) & 255
    pyb[15] = v & 255
    g_blk(pyb, 0, 16, c)
    i = 0
    while i < 8 {{
        v = gyh
        tg[i] = ((v >> (56 - (i << 3))) & 255) ^ gtm[i]
        v = gyl
        tg[8 + i] = ((v >> (56 - (i << 3))) & 255) ^ gtm[8 + i]
        i = i + 1
    }}
    return 0
end

# AES-GCM with the key k[kp .. kp+akl) (akl = 16 or 32), nonce nn[], associated data ad[0 .. adn): mode 1 seals
# b[p .. p+n) in place and appends the tag; mode 0 checks the tag at b[p+n ..] and, only when it is right, decrypts.
fn gcm(k[], kp, b[], p, n, mode)
    var c = mode
    var i = 0
    var d = 0
    var off = 0
    var kpos = 16
    var ctr = 5
    var q = p + n
    while i < akl {{
        d = d + (gk[(c << 5) + i] ^ k[kp + i])
        i = i + 1
    }}
    if gkv[c] == 0 {{
        d = 1
    }}
    if d != 0 {{
        a_key(k, kp, c)
    }}
    gyh = 0
    gyl = 0
    g_data(ad, 0, adn, c)
    a_ctr(1, c)
    i = 0
    while i < 16 {{
        gtm[i] = akb[i]
        i = i + 1
    }}
    if mode == 0 {{
        g_data(b, p, n, c)
        g_tag(n, c)
        d = 0
        i = 0
        while i < 16 {{
            d = d + (tg[i] ^ b[q + i])
            i = i + 1
        }}
        if d != 0 {{
            return 0
        }}
    }}
    while off < n {{
        if kpos == 64 {{
            a_ctr(ctr, c)
            ctr = ctr + 4
            kpos = 0
        }}
        b[p + off] = b[p + off] ^ akb[kpos]
        kpos = kpos + 1
        off = off + 1
    }}
    if mode == 1 {{
        g_data(b, p, n, c)
        g_tag(n, c)
        i = 0
        while i < 16 {{
            b[q + i] = tg[i]
            i = i + 1
        }}
    }}
    return 1
end

# Test entry: AES-GCM with a 12-octet nonce and an octets of associated data; as गुप्तमुद्रा. mode 0 / 1 open /
# seal with a 16-octet key (AES-128), 2 / 3 with a 32-octet key (AES-256).
fn gcm_test(key[], nonce[], aad[], an, b[], n, mode) pub
    setup()
    var i = 0
    while i < 12 {{
        nn[i] = nonce[i]
        i = i + 1
    }}
    i = 0
    while i < an {{
        ad[i] = aad[i]
        i = i + 1
    }}
    adn = an
    akl = 16 << (mode >> 1)
    gkv[mode & 1] = 0
    return gcm(key, 0, b, 0, n, mode & 1)
end
""")
    E()
