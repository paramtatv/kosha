"""P-256 (secp256r1) and ECDSA signing for src/tls13.t1, in the notation of t1dsl.py.

emit(E, block) appends the routines to the module text that gen.py builds. Everything a table or
constant needs is derived here from the curve parameters and checked before it is emitted.

Arithmetic: numbers modulo p (the field) and modulo n (the group order) are ten 26-bit limbs in the
word array ec[], kept fully reduced, in Montgomery form with R = 2^260. One product routine serves both
moduli (the modulus is ten limbs in ec[], passed by position): ten rows, each adding one multiple of
the first factor and one multiple of the modulus; the final subtraction is an arithmetic select. Points are projective (X : Y : Z); the only point operation is the complete addition of
Renes, Costello and Batina (2016, algorithm 4, a = -3), which is also correct for doubling and for the
point at infinity, so the scalar multiplication has no special cases. k*G uses a comb with four
teeth: 64 doublings and 64 additions of a table entry picked by a masked read of all 16 entries.
No branch and no array index depends on the nonce or on the private key.
"""
P = 0xffffffff00000001000000000000000000000000ffffffffffffffffffffffff
N = 0xffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551
B = 0x5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b
GX = 0x6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296
GY = 0x4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5
M26 = (1 << 26) - 1
R = 1 << 260

# slots of ten limbs in ec[]
ES = dict(RX=0, RY=10, RZ=20, QX=30, QY=40, QZ=50, X3=60, Y3=70, Z3=80, t0=90, t1=100, t2=110, t3=120, t4=130,
          B=140, ONE=150, PL1=160, ZERO=170, R2N=180, PU=190, PW=200, V=210, S=220, K=230, D=240, ZZ=250, W2=260,
          PM=270, NM=280, W=290, WD=300, TB=320, R2P=800, VA=810, VQ=840, RR=870, QT=880)
EC_WORDS = 880 + 480
N0P = (-pow(P, -1, 1 << 26)) % (1 << 26)
N0N = (-pow(N, -1, 1 << 26)) % (1 << 26)

ALG4 = """t0 = X1 * X2
t1 = Y1 * Y2
t2 = Z1 * Z2
t3 = X1 + Y1
t4 = X2 + Y2
t3 = t3 * t4
t4 = t0 + t1
t3 = t3 - t4
t4 = Y1 + Z1
X3 = Y2 + Z2
t4 = t4 * X3
X3 = t1 + t2
t4 = t4 - X3
X3 = X1 + Z1
Y3 = X2 + Z2
X3 = X3 * Y3
Y3 = t0 + t2
Y3 = X3 - Y3
Z3 = B * t2
X3 = Y3 - Z3
Z3 = X3 + X3
X3 = X3 + Z3
Z3 = t1 - X3
X3 = t1 + X3
Y3 = B * Y3
t1 = t2 + t2
t2 = t1 + t2
Y3 = Y3 - t2
Y3 = Y3 - t0
t1 = Y3 + Y3
Y3 = t1 + Y3
t1 = t0 + t0
t0 = t1 + t0
t0 = t0 - t2
t1 = t4 * Y3
t2 = t0 * Y3
Y3 = X3 * Z3
Y3 = Y3 + t2
X3 = t3 * X3
X3 = X3 - t1
Z3 = t4 * Z3
t1 = t3 * t0
Z3 = Z3 + t1"""
STEPS = [(w[0], w[3], w[2], w[4]) for w in (ln.split() for ln in ALG4.split("\n"))]


def limbs(v):
    return [(v >> (26 * i)) & M26 for i in range(10)]


# ---- reference arithmetic used to check the formula and to compute the table
def aff_add(a, c):
    if a is None:
        return c
    if c is None:
        return a
    if a[0] == c[0]:
        if (a[1] + c[1]) % P == 0:
            return None
        lam = 3 * (a[0] * a[0] - 1) * pow(2 * a[1], -1, P) % P
    else:
        lam = (c[1] - a[1]) * pow(c[0] - a[0], -1, P) % P
    x = (lam * lam - a[0] - c[0]) % P
    return (x, (lam * (a[0] - x) - a[1]) % P)


def aff_mul(k, a):
    r = None
    while k:
        if k & 1:
            r = aff_add(r, a)
        a = aff_add(a, a)
        k >>= 1
    return r


def proj_add(a, c):
    v = dict(X1=a[0], Y1=a[1], Z1=a[2], X2=c[0], Y2=c[1], Z2=c[2], B=B)
    for d, op, x, y in STEPS:
        v[d] = (v[x] * v[y] if op == "*" else v[x] + v[y] if op == "+" else v[x] - v[y]) % P
    return (v["X3"], v["Y3"], v["Z3"])


def _selfcheck():
    g = (GX, GY)
    assert (GY * GY - GX ** 3 + 3 * GX - B) % P == 0 and aff_mul(N, g) is None
    for k1, k2 in [(1, 1), (1, 2), (5, 7), (N - 1, 1), (N - 1, 2), (12345, N - 12345)]:
        a, c = aff_mul(k1, g), aff_mul(k2, g)
        r = proj_add((a[0] * 3 % P, a[1] * 3 % P, 3), (c[0] * 5 % P, c[1] * 5 % P, 5))
        want = aff_add(a, c)
        got = None if r[2] == 0 else (r[0] * pow(r[2], -1, P) % P, r[1] * pow(r[2], -1, P) % P)
        assert got == want, (k1, k2)
    o = (0, 1, 0)
    assert proj_add(o, o)[2] == 0 and proj_add(o, (GX, GY, 1)) [2] != 0


_selfcheck()
TABLE = [None] + [aff_mul(sum(((j >> t) & 1) << (64 * t) for t in range(4)), (GX, GY)) for j in range(1, 16)]


def emit(E, block):
    AN = [f"a{i}" for i in range(10)]
    MN = [f"m{i}" for i in range(10)]
    TN = [f"t{i}" for i in range(10)]
    W, WD = ES["W"], ES["WD"]

    E("# ---- P-256: field and scalar arithmetic (ten 26-bit limbs in ec[], Montgomery form, R = 2^260) ----")
    block(f"""
# Last step of every operation: the ten limbs at ec[{W} ..] (each below 2^26, the number below twice the
# modulus at ec[md ..]) minus the modulus when that is not negative, into ec[g ..]. Arithmetic select.
fn ec_fin(g, md)
    var v = 0
    var bw = 0
    var i = 0
    while i < 10 {{
        v = ((ec[{W} + i] + {1 << 26}) - ec[md + i]) - bw
        ec[{WD} + i] = v & {M26}
        bw = 1 - (v >> 26)
        i = i + 1
    }}
    bw = 1 - bw
    i = 0
    while i < 10 {{
        v = ec[{W} + i]
        ec[g + i] = v + (bw * (ec[{WD} + i] - v))
        i = i + 1
    }}
    return 0
end

# ec[g ..] = ec[a ..] + ec[b ..] modulo the modulus at ec[md ..].
fn ec_add(g, a, b, md)
    var v = 0
    var i = 0
    while i < 10 {{
        v = v + ec[a + i] + ec[b + i]
        ec[{W} + i] = v & {M26}
        v = v >> 26
        i = i + 1
    }}
    return ec_fin(g, md)
end

# ec[g ..] = ec[a ..] - ec[b ..] modulo the modulus at ec[md ..], as a + (modulus - b).
fn ec_sub(g, a, b, md)
    var v = 0
    var bw = 0
    var c = 0
    var i = 0
    while i < 10 {{
        v = ((ec[md + i] + {1 << 26}) - ec[b + i]) - bw
        bw = 1 - (v >> 26)
        c = c + ec[a + i] + (v & {M26})
        ec[{W} + i] = c & {M26}
        c = c >> 26
        i = i + 1
    }}
    return ec_fin(g, md)
end
""")
    E()
    E("# Montgomery product: ec[g ..] = ec[a ..] * ec[b ..] / 2^260 modulo the modulus at ec[md ..]; n0 = -1/modulus")
    E("# mod 2^26. Inputs and result fully reduced. Row i adds a * b[i] and the multiple of the modulus that clears")
    E("# the lowest limb, then drops that limb; a limb takes part in at most ten rows, so it stays below 2^58.")
    E("fn ec_mm(g, a, b, md, n0)")
    E("    var v = 0")
    E("    var m = 0")
    E("    var bi = 0")
    E("    var i = 0")
    for i in range(10):
        E(f"    var {AN[i]} = ec[a + {i}]" if i else f"    var {AN[i]} = ec[a]")
    for i in range(10):
        E(f"    var {MN[i]} = ec[md + {i}]" if i else f"    var {MN[i]} = ec[md]")
    for i in range(10):
        E(f"    var {TN[i]} = 0")
    E("    while i < 10 {")
    E("        bi = ec[b + i]")
    for i in range(10):
        E(f"        {TN[i]} = {TN[i]} + ({AN[i]} * bi)")
    E(f"        m = (({TN[0]} & {M26}) * n0) & {M26}")
    E(f"        v = ({TN[0]} + (m * {MN[0]})) >> 26")
    for i in range(1, 10):
        E(f"        {TN[i - 1]} = {TN[i]} + (m * {MN[i]})" + (" + v" if i == 1 else ""))
    E(f"        {TN[9]} = 0")
    E("        i = i + 1")
    E("    }")
    for i in range(9):
        E(f"    v = {TN[i]} >> 26")
        E(f"    ec[{W + i}] = {TN[i]} & {M26}")
        E(f"    {TN[i + 1]} = {TN[i + 1]} + v")
    E(f"    ec[{W + 9}] = {TN[9]}")
    E("    return ec_fin(g, md)")
    E("end")
    E()
    block(f"""
fn pm(g, a, b)
    return ec_mm(g, a, b, {ES['PM']}, {N0P})
end

fn pa(g, a, b)
    return ec_add(g, a, b, {ES['PM']})
end

fn ps(g, a, b)
    return ec_sub(g, a, b, {ES['PM']})
end

fn nm(g, a, b)
    return ec_mm(g, a, b, {ES['NM']}, {N0N})
end

fn na(g, a, b)
    return ec_add(g, a, b, {ES['NM']})
end
""")
    E()

    block("""
# The fully reduced limbs at g as 32 big-endian octets into o[p .. p+32).
fn ec_wr(g, o[], p)
    var b = 0
    var bit = 0
    var ix = 0
    var sf = 0
    var lo = 0
    var hi = 0
    while b < 32 {
        bit = b << 3
        ix = bit / 26
        sf = bit - (ix * 26)
        lo = ec[g + ix]
        hi = 0
        if ix < 9 {
            hi = ec[g + ix + 1]
        }
        lo = (lo >> sf) + (hi << (26 - sf))
        o[p + (31 - b)] = lo & 255
        b = b + 1
    }
    return 0
end

fn ec_cp(g, a)
    var i = 0
    while i < 10 {
        ec[g + i] = ec[a + i]
        i = i + 1
    }
    return 0
end
""")
    E()

    def pack(v):
        return ", ".join(str((v >> (52 * i)) & ((1 << 52) - 1)) for i in range(5))

    E("# The number w0 + w1 2^52 + .. + w4 2^208 as ten limbs at ec[d ..].")
    E("fn ec_unp(d, w0, w1, w2, w3, w4)")
    for i in range(5):
        E(f"    ec[d + {2 * i}] = w{i} & {M26}" if i else f"    ec[d] = w{i} & {M26}")
        E(f"    ec[d + {2 * i + 1}] = w{i} >> 26")
    E("    return 0")
    E("end")
    E()
    E("# Constants and the comb table: entry j is (bit0(j) + bit1(j) 2^64 + bit2(j) 2^128 + bit3(j) 2^192) G,")
    E("# entry 0 the point at infinity (0 : 1 : 0). An entry is X, Y, Z (30 limbs) at ec[TB + 30 j ..].")
    E("fn ec_setup()")
    E("    var j = 1")
    E("    if ecrdy == 1 {")
    E("        return 0")
    E("    }")
    for slot, v in (("B", B * R % P), ("ONE", R % P), ("PL1", 1), ("R2N", R * R % N), ("PM", P), ("NM", N),
                    ("R2P", R * R % P)):
        E(f"    ec_unp({ES[slot]}, {pack(v)})")
    TB = ES["TB"]
    for j in range(1, 16):
        for c in range(2):
            E(f"    ec_unp({TB + j * 30 + c * 10}, {pack(TABLE[j][c] * R % P)})")
    E(f"    ec_cp({TB + 10}, {ES['ONE']})")
    E("    while j < 16 {")
    E(f"        ec_cp({TB + 20} + (j * 30), {ES['ONE']})")
    E("        j = j + 1")
    E("    }")
    E(f"    ec_wr({ES['NM']}, nbb, 0)")
    E("    ecrdy = 1")
    E("    return 1")
    E("end")
    E()

    E("# 32 big-endian octets a[p .. p+32) into the ten limbs at g (not reduced).")
    block("""
fn ec_rd(g, a[], p)
    var i = 0
    var ix = 0
    while i < 10 {
        ec[g + i] = 0
        i = i + 1
    }
    i = 0
    while i < 256 {
        ix = i / 26
        ec[g + ix] = ec[g + ix] + (((a[p + (31 - (i >> 3))] >> (i & 7)) & 1) << (i - (ix * 26)))
        i = i + 1
    }
    return 0
end
""")
    E()
    opn = {"X1": "pp", "Y1": "pp + 10", "Z1": "pp + 20", "X2": "qq", "Y2": "qq + 10", "Z2": "qq + 20"}
    for k in ("X3", "Y3", "Z3", "t0", "t1", "t2", "t3", "t4", "B"):
        opn[k] = str(ES[k])
    E("# Complete projective addition (Renes-Costello-Batina 2016, algorithm 4): the point at pp becomes")
    E("# the point at pp plus the point at qq (pp = qq doubles). Each point is three elements X, Y, Z.")
    E("fn ec_padd(pp, qq)")
    E("    var i = 0")
    for d, op, x, y in STEPS:
        E(f"    {'pm' if op == '*' else 'pa' if op == '+' else 'ps'}({opn[d]}, {opn[x]}, {opn[y]})")
    E("    while i < 30 {")
    E(f"        ec[pp + i] = ec[{ES['X3']} + i]")
    E("        i = i + 1")
    E("    }")
    E("    return 0")
    E("end")
    E()
    block(f"""
# Table entry j (0..15) into the point at slot {ES['QX']}: every entry is read and multiplied by 0 or 1.
fn ec_sel(j)
    var e = 0
    var i = 0
    var mk = 0
    var base = 0
    while i < 30 {{
        ec[{ES['QX']} + i] = 0
        i = i + 1
    }}
    while e < 16 {{
        mk = 1 - (((j ^ e) + 15) >> 4)
        base = e * 30
        i = 0
        while i < 30 {{
            ec[{ES['QX']} + i] = ec[{ES['QX']} + i] + (mk * ec[{ES['TB']} + base + i])
            i = i + 1
        }}
        e = e + 1
    }}
    return 0
end

# The point at slot 0 becomes k G for the 32-octet big-endian scalar kb[].
fn ec_mulg()
    var i = 0
    var c = 64
    var by = 0
    var sf = 0
    var j = 0
    while i < 30 {{
        ec[i] = 0
        i = i + 1
    }}
    ec_cp({ES['RY']}, {ES['ONE']})
    while c > 0 {{
        c = c - 1
        ec_padd(0, 0)
        by = 31 - (c >> 3)
        sf = c & 7
        j = (kb[by] >> sf) & 1
        j = j + (((kb[by - 8] >> sf) & 1) << 1)
        j = j + (((kb[by - 16] >> sf) & 1) << 2)
        j = j + (((kb[by - 24] >> sf) & 1) << 3)
        ec_sel(j)
        ec_padd(0, {ES['QX']})
    }}
    return 0
end
""")
    E()
    E("# ec[g ..] = ec[a ..]^(m - 2) modulo m, the inverse: wh 0 = modulo p, 1 = modulo n. The exponent is public.")
    E("fn ec_pow(g, a, wh)")
    E("    var i = 255")
    E("    var bt = 0")
    E("    if wh == 0 {")
    E(f"        ec_wr({ES['PM']}, exb, 0)")
    E("    } else {")
    E(f"        ec_wr({ES['NM']}, exb, 0)")
    E("    }")
    E("    # both moduli end in an octet above 1, so the exponent m - 2 differs from m in the last octet only")
    E("    exb[31] = exb[31] - 2")
    block(f"""
    ec_cp({ES['PW']}, a)
    ec_cp({ES['PU']}, a)
    while i > 0 {{
        i = i - 1
        bt = (exb[31 - (i >> 3)] >> (i & 7)) & 1
        if wh == 0 {{
            pm({ES['PU']}, {ES['PU']}, {ES['PU']})
            if bt == 1 {{
                pm({ES['PU']}, {ES['PU']}, {ES['PW']})
            }}
        }} else {{
            nm({ES['PU']}, {ES['PU']}, {ES['PU']})
            if bt == 1 {{
                nm({ES['PU']}, {ES['PU']}, {ES['PW']})
            }}
        }}
    }}
    ec_cp(g, {ES['PU']})
    return 0
end

# ---- ECDSA with the deterministic nonce of RFC 6979 (HMAC-SHA256) ----
# One HMAC_K(V || tag || private key || hash) step followed by V = HMAC_K(V).
fn ec_nstep(tag)
    var i = 0
    while i < 32 {{
        rm[i] = rv[i]
        rm[33 + i] = seed[i]
        rm[65 + i] = ech[i]
        i = i + 1
    }}
    rm[32] = tag
    hmac(rkk, 0, 32, rm, 0, 97, rkk, 0)
    hmac(rkk, 0, 32, rv, 0, 32, rv, 0)
    return 0
end

# 1 when 0 < kb < n. Every octet is looked at; nothing is decided early.
fn ec_kok()
    var i = 32
    var bw = 0
    var nz = 0
    var v = 0
    while i > 0 {{
        i = i - 1
        v = ((kb[i] + 256) - nbb[i]) - bw
        bw = 1 - (v >> 8)
        nz = nz + kb[i]
    }}
    if bw == 0 {{
        return 0
    }}
    if nz == 0 {{
        return 0
    }}
    return 1
end

# The nonce for private key seed[] and reduced hash ech[] into kb[].
fn ec_nonce()
    var i = 0
    var ok = 0
    while i < 32 {{
        rv[i] = 1
        rkk[i] = 0
        i = i + 1
    }}
    ec_nstep(0)
    ec_nstep(1)
    while ok == 0 {{
        hmac(rkk, 0, 32, rv, 0, 32, rv, 0)
        i = 0
        while i < 32 {{
            kb[i] = rv[i]
            i = i + 1
        }}
        ok = ec_kok()
        if ok == 0 {{
            i = 0
            while i < 32 {{
                rm[i] = rv[i]
                i = i + 1
            }}
            rm[32] = 0
            hmac(rkk, 0, 32, rm, 0, 33, rkk, 0)
            hmac(rkk, 0, 32, rv, 0, 32, rv, 0)
        }}
    }}
    return 0
end

# DER INTEGER from the 32 big-endian octets a[0 .. 32) into o[q ..]; returns the position after it.
fn ec_derint(a[], o[], q0)
    var q = q0
    var z = 0
    var n = 0
    var i = 0
    var run = 1
    while run == 1 {{
        run = 0
        if z < 31 {{
            if a[z] == 0 {{
                z = z + 1
                run = 1
            }}
        }}
    }}
    n = 32 - z
    o[q] = 2
    if a[z] > 127 {{
        o[q + 1] = n + 1
        o[q + 2] = 0
        q = q + 3
    }} else {{
        o[q + 1] = n
        q = q + 2
    }}
    while i < n {{
        o[q + i] = a[z + i]
        i = i + 1
    }}
    return q + n
end

# ECDSA signature over the 32-octet hash h[hp ..] with the private key seed[0 .. 32) (big-endian scalar).
# The signature, DER SEQUENCE {{ r, s }}, goes to o[op ..]; returns its length (at most 72), or 0 if r or s is 0.
fn ec_sign(hh[], hq, o[], op)
    var i = 0
    var acc = 0
    var q = 0
    ec_setup()
    ec_rd({ES['ZZ']}, hh, hq)
    na({ES['ZZ']}, {ES['ZZ']}, {ES['ZERO']})
    ec_wr({ES['ZZ']}, ech, 0)
    ec_nonce()
    ec_mulg()
    ec_pow({ES['V']}, {ES['RZ']}, 0)
    pm({ES['V']}, {ES['RX']}, {ES['V']})
    pm({ES['V']}, {ES['V']}, {ES['PL1']})
    na({ES['S']}, {ES['V']}, {ES['ZERO']})
    ec_wr({ES['S']}, sgr, 0)
    ec_rd({ES['K']}, kb, 0)
    nm({ES['K']}, {ES['K']}, {ES['R2N']})
    ec_pow({ES['K']}, {ES['K']}, 1)
    ec_rd({ES['D']}, seed, 0)
    nm({ES['D']}, {ES['D']}, {ES['R2N']})
    nm({ES['W2']}, {ES['S']}, {ES['R2N']})
    nm({ES['W2']}, {ES['W2']}, {ES['D']})
    nm({ES['ZZ']}, {ES['ZZ']}, {ES['R2N']})
    na({ES['W2']}, {ES['W2']}, {ES['ZZ']})
    nm({ES['W2']}, {ES['W2']}, {ES['K']})
    nm({ES['W2']}, {ES['W2']}, {ES['PL1']})
    ec_wr({ES['W2']}, sgs, 0)
    while i < 32 {{
        kb[i] = 0
        rv[i] = 0
        rkk[i] = 0
        rm[33 + i] = 0
        i = i + 1
    }}
    i = 0
    while i < 30 {{
        ec[i] = 0
        ec[{ES['QX']} + i] = 0
        ec[{ES['X3']} + i] = 0
        i = i + 1
    }}
    i = 0
    while i < 10 {{
        ec[{ES['K']} + i] = 0
        ec[{ES['D']} + i] = 0
        ec[{ES['PU']} + i] = 0
        ec[{ES['PW']} + i] = 0
        i = i + 1
    }}
    i = 0
    while i < 32 {{
        acc = acc + sgr[i]
        i = i + 1
    }}
    if acc == 0 {{
        return 0
    }}
    acc = 0
    i = 0
    while i < 32 {{
        acc = acc + sgs[i]
        i = i + 1
    }}
    if acc == 0 {{
        return 0
    }}
    q = ec_derint(sgr, o, op + 2)
    q = ec_derint(sgs, o, q)
    o[op] = 48
    o[op + 1] = (q - op) - 2
    return q - op
end

# ---- ECDSA verification (public data only: branches and table indices may depend on it) ----
# DER INTEGER at a[p ..] (ending at or before e) as 32 big-endian octets into o[0 .. 32); returns the position
# after it, or 0 when it is not an INTEGER of at most 32 significant octets.
fn ec_int(a[], p, e, o[])
    var q = der_hdr(a, p, e)
    var v = dval
    var l = dlen
    var i = 0
    if q == 0 {{
        return 0
    }}
    if dtag != 2 {{
        return 0
    }}
    if l == 33 {{
        if a[v] != 0 {{
            return 0
        }}
        v = v + 1
        l = 32
    }}
    if l > 32 {{
        return 0
    }}
    if l < 1 {{
        return 0
    }}
    while i < 32 {{
        o[i] = 0
        i = i + 1
    }}
    i = 0
    while i < l {{
        o[(32 - l) + i] = a[v + i]
        i = i + 1
    }}
    return q
end

# 1 when the ten limbs at g and at h are equal.
fn ec_eq(g, h)
    var i = 0
    while i < 10 {{
        if ec[g + i] != ec[h + i] {{
            return 0
        }}
        i = i + 1
    }}
    return 1
end

# The point (30 limbs) at a copied to g.
fn ec_pcp(g, a)
    var i = 0
    while i < 30 {{
        ec[g + i] = ec[a + i]
        i = i + 1
    }}
    return 0
end

# Coordinate key[p .. p+32) into slot g in Montgomery form; 0 when it is not below p.
fn ec_coord(g, key[], p)
    var i = 0
    ec_rd(g, key, p)
    pa(g, g, {ES['ZERO']})
    ec_wr(g, exb, 0)
    while i < 32 {{
        if exb[i] != key[p + i] {{
            return 0
        }}
        i = i + 1
    }}
    pm(g, g, {ES['R2P']})
    return 1
end

# 1 when sgn[so .. so+sl) is a DER ECDSA signature {{ r, s }} over the 32-octet hash hh[hq ..] by the P-256 key
# key[ko .. ko+65) (04 || X || Y). The key must be a point of the curve; r and s must lie in 1 .. n-1.
fn ec_verify(hh[], hq, sgn[], so, sl, key[], ko)
    var i = 0
    var j = 0
    var lb = 0
    var by = 0
    var sf = 0
    var e = so + sl
    var q = 0
    ec_setup()
    q = der_hdr(sgn, so, e)
    if q != e {{
        return 0
    }}
    if dtag != 48 {{
        return 0
    }}
    q = ec_int(sgn, dval, e, sgr)
    if q == 0 {{
        return 0
    }}
    q = ec_int(sgn, q, e, sgs)
    if q != e {{
        return 0
    }}
    while i < 32 {{
        kb[i] = sgr[i]
        i = i + 1
    }}
    if ec_kok() == 0 {{
        return 0
    }}
    i = 0
    while i < 32 {{
        kb[i] = sgs[i]
        i = i + 1
    }}
    if ec_kok() == 0 {{
        return 0
    }}
    if key[ko] != 4 {{
        return 0
    }}
    if ec_coord({ES['VQ']}, key, ko + 1) == 0 {{
        return 0
    }}
    if ec_coord({ES['VQ'] + 10}, key, ko + 33) == 0 {{
        return 0
    }}
    ec_cp({ES['VQ'] + 20}, {ES['ONE']})
    pm({ES['t0']}, {ES['VQ']}, {ES['VQ']})
    pm({ES['t0']}, {ES['t0']}, {ES['VQ']})
    pa({ES['t1']}, {ES['VQ']}, {ES['VQ']})
    pa({ES['t1']}, {ES['t1']}, {ES['VQ']})
    ps({ES['t0']}, {ES['t0']}, {ES['t1']})
    pa({ES['t0']}, {ES['t0']}, {ES['B']})
    pm({ES['t1']}, {ES['VQ'] + 10}, {ES['VQ'] + 10})
    if ec_eq({ES['t0']}, {ES['t1']}) == 0 {{
        return 0
    }}
    ec_rd({ES['S']}, sgs, 0)
    nm({ES['S']}, {ES['S']}, {ES['R2N']})
    ec_pow({ES['K']}, {ES['S']}, 1)
    ec_rd({ES['ZZ']}, hh, hq)
    na({ES['ZZ']}, {ES['ZZ']}, {ES['ZERO']})
    nm({ES['ZZ']}, {ES['ZZ']}, {ES['R2N']})
    nm({ES['ZZ']}, {ES['ZZ']}, {ES['K']})
    nm({ES['ZZ']}, {ES['ZZ']}, {ES['PL1']})
    ec_wr({ES['ZZ']}, kb, 0)
    ec_rd({ES['RR']}, sgr, 0)
    nm({ES['W2']}, {ES['RR']}, {ES['R2N']})
    nm({ES['W2']}, {ES['W2']}, {ES['K']})
    nm({ES['W2']}, {ES['W2']}, {ES['PL1']})
    ec_wr({ES['W2']}, ech, 0)
    # comb table for the key: entry j = (bit0(j) + bit1(j) 2^64 + bit2(j) 2^128 + bit3(j) 2^192) Q at ec[QT + 30 j ..]
    ec_pcp({ES['QT'] + 30}, {ES['VQ']})
    j = 2
    while j < 16 {{
        ec_pcp({ES['QT']} + (j * 30), {ES['QT']} + ((j >> 1) * 30))
        i = 0
        while i < 64 {{
            ec_padd({ES['QT']} + (j * 30), {ES['QT']} + (j * 30))
            i = i + 1
        }}
        j = j << 1
    }}
    j = 3
    while j < 16 {{
        lb = 1
        while (j & lb) == 0 {{
            lb = lb << 1
        }}
        if lb != j {{
            ec_pcp({ES['QT']} + (j * 30), {ES['QT']} + ((j - lb) * 30))
            ec_padd({ES['QT']} + (j * 30), {ES['QT']} + (lb * 30))
        }}
        j = j + 1
    }}
    # u1 G + u2 Q: 64 doublings, each followed by one base-point table entry and one key table entry
    i = 0
    while i < 30 {{
        ec[i] = 0
        i = i + 1
    }}
    ec_cp({ES['RY']}, {ES['ONE']})
    i = 64
    while i > 0 {{
        i = i - 1
        ec_padd(0, 0)
        by = 31 - (i >> 3)
        sf = i & 7
        j = (kb[by] >> sf) & 1
        j = j + (((kb[by - 8] >> sf) & 1) << 1)
        j = j + (((kb[by - 16] >> sf) & 1) << 2)
        j = j + (((kb[by - 24] >> sf) & 1) << 3)
        ec_sel(j)
        ec_padd(0, {ES['QX']})
        j = (ech[by] >> sf) & 1
        j = j + (((ech[by - 8] >> sf) & 1) << 1)
        j = j + (((ech[by - 16] >> sf) & 1) << 2)
        j = j + (((ech[by - 24] >> sf) & 1) << 3)
        if j != 0 {{
            ec_padd(0, {ES['QT']} + (j * 30))
        }}
    }}
    if ec_eq({ES['RZ']}, {ES['ZERO']}) == 1 {{
        return 0
    }}
    ec_pow({ES['V']}, {ES['RZ']}, 0)
    pm({ES['V']}, {ES['RX']}, {ES['V']})
    pm({ES['V']}, {ES['V']}, {ES['PL1']})
    na({ES['V']}, {ES['V']}, {ES['ZERO']})
    return ec_eq({ES['V']}, {ES['RR']})
end

# Test entry: 1 when sgn[0 .. sl) is a valid signature over hash h[0 .. 32) by key k[0 .. 65).
fn ecver_test(h[], sgn[], sl, k[]) pub
    setup()
    return ec_verify(h, 0, sgn, 0, sl, k, 0)
end

# Test entry: o[0 .. 64) = affine x and y of k G for the 32-octet big-endian scalar k[] (0 < k < n).
fn ecmul_test(k[], o[]) pub
    setup()
    ec_setup()
    var i = 0
    while i < 32 {{
        kb[i] = k[i]
        i = i + 1
    }}
    ec_mulg()
    ec_pow({ES['V']}, {ES['RZ']}, 0)
    pm({ES['S']}, {ES['RX']}, {ES['V']})
    pm({ES['S']}, {ES['S']}, {ES['PL1']})
    ec_wr({ES['S']}, o, 0)
    pm({ES['S']}, {ES['RY']}, {ES['V']})
    pm({ES['S']}, {ES['S']}, {ES['PL1']})
    ec_wr({ES['S']}, o, 32)
    return 64
end

# Test entry: private key d[0 .. 32), hash h[0 .. 32); DER signature into o[]; returns its length.
fn ecdsa_test(d[], h[], o[]) pub
    setup()
    var i = 0
    while i < 32 {{
        seed[i] = d[i]
        i = i + 1
    }}
    return ec_sign(h, 0, o, 0)
end
""")
    E()
