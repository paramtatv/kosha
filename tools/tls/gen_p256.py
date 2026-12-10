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
          PM=270, NM=280, W=290, WD=300, TB=320, R2P=800, VA=810, VQ=840, RR=870, QT=880, GT=1360,
          J0=1760, J1=1770, J2=1780, J3=1790, J4=1800, J5=1810, J6=1820, TD=1830, RM=1880, PWT=1890)
EC_WORDS = 1970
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

    PL = limbs(P)
    E("# ---- P-256: field and scalar arithmetic (ten 26-bit limbs in ec[], Montgomery form, R = 2^260) ----")
    E("# v0.9.9: the field routines for p keep the limbs in locals and the modulus as constants; an element is")
    E("# read once and written once (an array access costs about 25 instructions, a product 4).")
    E()
    def fin(name, ML, what):
        E(f"# t0..t9 (limbs below 2^26, t9 below 2^25: a number below twice {what}) minus {what} when that is not negative,")
        E("# into ec[g ..]. Arithmetic select, no branch.")
        E(f"fn {name}(g, " + ", ".join(TN) + ")")
        E("    var v = 0")
        E("    var bw = 0")
        for i in range(10):
            E(f"    var d{i} = 0")
        for i in range(10):
            E(f"    v = ({TN[i]} + {(1 << 26) - ML[i]}) - bw")
            E(f"    d{i} = v & {M26}")
            E("    bw = 1 - (v >> 26)")
        E("    bw = 1 - bw")
        E("    # the stores sit in a loop that runs once: the machine stores into a module array inside a loop body")
        E("    # for about 25 instructions, outside one for about 115 (measured, Sassembly v1.2.1)")
        E("    var q = 0")
        E("    while q < 1 {")
        for i in range(10):
            E(f"        ec[g + {i}] = {TN[i]} + (bw * (d{i} - {TN[i]}))" if i else f"        ec[g] = {TN[0]} + (bw * (d0 - {TN[0]}))")
        E("        q = 1")
        E("    }")
        E("    return 0")
        E("end")
        E()
    fin("pfin", PL, "p")
    # 2p with every limb but the top one raised by 2^26 - 1 (the lowest by 2^26) and the top one lowered by 1:
    # c - b needs no borrow for any b below p.
    L2 = limbs(2 * P)
    C2 = [L2[0] + (1 << 26)] + [L2[i] + (1 << 26) - 1 for i in range(1, 9)] + [L2[9] - 1]
    assert sum(c << (26 * i) for i, c in enumerate(C2)) == 2 * P and C2[9] >= 1 << 22
    E("# ec[g ..] = k ec[a ..] + ec[b ..] (s = 0) or ec[a ..] + 2p - ec[b ..] (k = 1, s = 1) modulo p, k = 1 .. 7.")
    E("# The sum (below 2^259) minus q p, q = its bits from 2^256 up (below 2p then), with borrows of up to 8 per")
    E("# limb; then pfin. 2p is held as limbs that are each at least the limb of b they lose it.")
    E("fn pq(g, a, b, k, s)")
    E("    var v = 0")
    E("    var q = 0")
    E("    var bw = 0")
    E("    var x = 0")
    for i in range(10):
        E(f"    var {TN[i]} = 0")
    for i in range(10):
        E(f"    x = ec[b + {i}]" if i else "    x = ec[b]")
        at = f"ec[a + {i}]" if i else "ec[a]"
        E(f"    v = (v >> 26) + (k * {at}) + x + (s * ({C2[i]} - (x + x)))" if i else
          f"    v = (k * {at}) + x + (s * ({C2[i]} - (x + x)))")
        E(f"    {TN[i]} = v & {M26}" if i < 9 else f"    {TN[i]} = v")
    E(f"    q = {TN[9]} >> 22")
    for i in range(9):
        E(f"    v = ({TN[i]} + {8 << 26}) - ((q * {PL[i]}) + bw)")
        E(f"    {TN[i]} = v & {M26}")
        E("    bw = 8 - (v >> 26)")
    E(f"    {TN[9]} = {TN[9]} - ((q * {PL[9]}) + bw)")
    E("    return pfin(g, " + ", ".join(TN) + ")")
    E("end")
    E()
    # p + 1 = 2^256 - 2^224 + 2^192 + 2^96 and -1/p = 1 modulo 2^26: one row of the reduction adds m 2^96,
    # m 2^192 and m (2^32 - 1) 2^224 (all positive) and drops the lowest limb, whose low 26 bits are m.
    assert (-pow(P, -1, 1 << 26)) % (1 << 26) == 1 and P + 1 == (1 << 256) - (1 << 224) + (1 << 192) + (1 << 96)
    E("# Montgomery product modulo p: ec[g ..] = ec[a ..] * ec[b ..] / 2^260. Row i adds a * b[i], then m = its lowest")
    E("# limb (-1/p = 1 modulo 2^26) times p + 1 = 2^256 - 2^224 + 2^192 + 2^96 (as m 2^96 + m 2^192 + m (2^32 - 1) 2^224,")
    E("# all positive), minus m in the lowest limb, which leaves that limb a multiple of 2^26: it is dropped.")
    E("fn pm(g, a, b)")
    E("    var v = 0")
    E("    var m = 0")
    E("    var bi = 0")
    E("    var i = 0")
    for i in range(10):
        E(f"    var {AN[i]} = ec[a + {i}]" if i else f"    var {AN[i]} = ec[a]")
    for i in range(10):
        E(f"    var {TN[i]} = 0")
    E("    while i < 10 {")
    E("        bi = ec[b + i]")
    for i in range(10):
        E(f"        {TN[i]} = {TN[i]} + ({AN[i]} * bi)")
    E(f"        m = {TN[0]} & {M26}")
    E("        v = (m << 32) - m")
    E(f"        {TN[0]} = {TN[1]} + ({TN[0]} >> 26)")
    E(f"        {TN[1]} = {TN[2]}")
    E(f"        {TN[2]} = {TN[3]} + (m << 18)")
    E(f"        {TN[3]} = {TN[4]}")
    E(f"        {TN[4]} = {TN[5]}")
    E(f"        {TN[5]} = {TN[6]}")
    E(f"        {TN[6]} = {TN[7]} + (m << 10)")
    E(f"        {TN[7]} = {TN[8]} + ((v & 1023) << 16)")
    E(f"        {TN[8]} = {TN[9]} + (v >> 10)")
    E(f"        {TN[9]} = 0")
    E("        i = i + 1")
    E("    }")
    for i in range(9):
        E(f"    {TN[i + 1]} = {TN[i + 1]} + ({TN[i]} >> 26)")
        E(f"    {TN[i]} = {TN[i]} & {M26}")
    E("    return pfin(g, " + ", ".join(TN) + ")")
    E("end")
    E()
    block(f"""
# Last step of an operation modulo n: the ten limbs at ec[{W} ..] (each below 2^26, the number below twice the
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
""")
    E()
    E("# Montgomery product modulo n: ec[g ..] = ec[a ..] * ec[b ..] / 2^260; n0 = -1/n mod 2^26. Inputs and result")
    E("# fully reduced. Row i adds a * b[i] and the multiple of n that clears the lowest limb, then drops that limb.")
    E("fn nm(g, a, b)")
    E("    var v = 0")
    E("    var m = 0")
    E("    var bi = 0")
    E("    var i = 0")
    NL = limbs(N)
    for i in range(10):
        E(f"    var {AN[i]} = ec[a + {i}]" if i else f"    var {AN[i]} = ec[a]")
    for i in range(10):
        E(f"    var {TN[i]} = 0")
    E("    while i < 10 {")
    E("        bi = ec[b + i]")
    for i in range(10):
        E(f"        {TN[i]} = {TN[i]} + ({AN[i]} * bi)")
    E(f"        m = (({TN[0]} & {M26}) * {N0N}) & {M26}")
    E(f"        v = ({TN[0]} + (m * {NL[0]})) >> 26")
    for i in range(1, 10):
        E(f"        {TN[i - 1]} = {TN[i]} + (m * {NL[i]})" + (" + v" if i == 1 else ""))
    E(f"        {TN[9]} = 0")
    E("        i = i + 1")
    E("    }")
    E("    while i < 11 {")
    for i in range(9):
        E(f"        {TN[i + 1]} = {TN[i + 1]} + ({TN[i]} >> 26)")
        E(f"        ec[{W + i}] = {TN[i]} & {M26}")
    E(f"        ec[{W + 9}] = {TN[9]}")
    E("        i = 11")
    E("    }")
    E(f"    return ec_fin(g, {ES['NM']})")
    E("end")
    E()
    block(f"""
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
    E("# entry 0 the point at infinity (0 : 1 : 0). An entry is X, Y, Z (30 limbs) at ec[TB + 30 j ..]. v0.9.9: only")
    E("# entries 1, 2, 4 and 8 are constants here; ec_mulg adds up the others the first time it runs.")
    E("fn ec_setup()")
    E("    var j = 1")
    E("    if ecrdy == 1 {")
    E("        return 0")
    E("    }")
    for slot, v in (("B", B * R % P), ("ONE", R % P), ("PL1", 1), ("R2N", R * R % N), ("PM", P), ("NM", N),
                    ("R2P", R * R % P)):
        E(f"    ec_unp({ES[slot]}, {pack(v)})")
    TB = ES["TB"]
    for j in (1, 2, 4, 8):
        for c in range(2):
            E(f"    ec_unp({TB + j * 30 + c * 10}, {pack(TABLE[j][c] * R % P)})")
    E(f"    ec_cp({TB + 10}, {ES['ONE']})")
    E("    while j < 16 {")
    E(f"        ec_cp({TB + 20} + (j * 30), {ES['ONE']})")
    E("        j = j + j")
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
        E(f"    pm({opn[d]}, {opn[x]}, {opn[y]})" if op == "*" else
          f"    pq({opn[d]}, {opn[x]}, {opn[y]}, 1, {0 if op == '+' else 1})")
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
    var i = 0
    var e = 0
    var acc = 0
    while i < 30 {{
        acc = 0
        e = 0
        while e < 16 {{
            acc = acc + ((1 - (((j ^ e) + 15) >> 4)) * ec[{ES['TB']} + (e * 30) + i])
            e = e + 1
        }}
        ec[{ES['QX']} + i] = acc
        i = i + 1
    }}
    return 0
end

# The point at slot 0 becomes k G for the 32-octet big-endian scalar kb[].
fn ec_mulg()
    var i = 0
    var c = 64
    var by = 0
    var sf = 0
    var j = 3
    var k = 0
    # entry j = entry (j without its lowest bit) + entry (its lowest bit); public data, once per process
    while cbrdy == 0 {{
        k = j & (j - 1)
        if k != 0 {{
            ec_pcp({ES['TB']} + (j * 30), {ES['TB']} + (k * 30))
            ec_padd({ES['TB']} + (j * 30), {ES['TB']} + ((j - k) * 30))
        }}
        j = j + 1
        if j == 16 {{
            cbrdy = 1
        }}
    }}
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
    E("    var i = 256")
    E("    var j = 0")
    E("    var k = 0")
    E("    var v = 0")
    E("    var sd = 0")
    E("    if wh == 0 {")
    E(f"        ec_wr({ES['PM']}, exb, 0)")
    E("    } else {")
    E(f"        ec_wr({ES['NM']}, exb, 0)")
    E("    }")
    E("    # both moduli end in an octet above 1, so the exponent m - 2 differs from m in the last octet only")
    E("    exb[31] = exb[31] - 2")
    block(f"""
    # v0.9.9: sliding window of 4 bits over the (public) exponent: a, a^3, .., a^15 at ec[{ES['PWT']} ..]; the order
    # of products depends on the exponent only
    ec_cp({ES['PWT']}, a)
    ec_mul2({ES['PU']}, a, a, wh)
    while j < 7 {{
        ec_mul2({ES['PWT'] + 10} + (j * 10), {ES['PWT']} + (j * 10), {ES['PU']}, wh)
        j = j + 1
    }}
    while i > 0 {{
        if ec_bit(i - 1) == 0 {{
            ec_mul2({ES['PU']}, {ES['PU']}, {ES['PU']}, wh)
            i = i - 1
        }} else {{
            j = 0
            if i > 4 {{
                j = i - 4
            }}
            while ec_bit(j) == 0 {{
                j = j + 1
            }}
            v = 0
            k = i
            while k > j {{
                k = k - 1
                v = (v << 1) + ec_bit(k)
                if sd == 1 {{
                    ec_mul2({ES['PU']}, {ES['PU']}, {ES['PU']}, wh)
                }}
            }}
            if sd == 0 {{
                ec_cp({ES['PU']}, {ES['PWT']} + ((v >> 1) * 10))
                sd = 1
            }} else {{
                ec_mul2({ES['PU']}, {ES['PU']}, {ES['PWT']} + ((v >> 1) * 10), wh)
            }}
            i = j
        }}
    }}
    ec_cp(g, {ES['PU']})
    return 0
end

# Bit i of the 32-octet big-endian exb[].
fn ec_bit(i)
    return (exb[31 - (i >> 3)] >> (i & 7)) & 1
end

# Product modulo p (wh = 0) or n (wh = 1).
fn ec_mul2(g, a, b, wh)
    if wh == 0 {{
        return pm(g, a, b)
    }}
    return nm(g, a, b)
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
    while i < 80 {{
        ec[{ES['PWT']} + i] = 0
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
    pq(g, g, {ES['ZERO']}, 1, 0)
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
    pq({ES['t1']}, {ES['VQ']}, {ES['VQ']}, 1, 0)
    pq({ES['t1']}, {ES['t1']}, {ES['VQ']}, 1, 0)
    pq({ES['t0']}, {ES['t0']}, {ES['t1']}, 1, 1)
    pq({ES['t0']}, {ES['t0']}, {ES['B']}, 1, 0)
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
    # u1 G + u2 Q: width-5 NAF of both multipliers, one shared run of 257 doublings (Jacobian coordinates)
    ec_wnaf(kb, wg)
    ec_wnaf(ech, wq)
    if gtrdy == 0 {{
        jodd({ES['TB'] + 30}, {ES['GT']})
        gtrdy = 1
    }}
    jodd({ES['VQ']}, {ES['QT']})
    jinf = 1
    i = 257
    while i > 0 {{
        i = i - 1
        if jinf == 0 {{
            jdbl(0)
        }}
        j = wg[i]
        if j > 16 {{
            jadd(0, {ES['GT']} + (((j - 17) >> 1) * 50), 0)
        }}
        if j < 16 {{
            jadd(0, {ES['GT']} + (((15 - j) >> 1) * 50), 1)
        }}
        j = wq[i]
        if j > 16 {{
            jadd(0, {ES['QT']} + (((j - 17) >> 1) * 50), 0)
        }}
        if j < 16 {{
            jadd(0, {ES['QT']} + (((15 - j) >> 1) * 50), 1)
        }}
    }}
    if jinf == 1 {{
        return 0
    }}
    # x = X / Z^2 must equal r modulo n. First r Z^2 = X, which needs no inversion; else (r + n, or a bad
    # signature) x itself, reduced modulo n.
    ec_rd({ES['RM']}, sgr, 0)
    pm({ES['RM']}, {ES['RM']}, {ES['R2P']})
    pm({ES['t0']}, {ES['RZ']}, {ES['RZ']})
    pm({ES['t1']}, {ES['RM']}, {ES['t0']})
    if ec_eq({ES['t1']}, 0) == 1 {{
        return 1
    }}
    ec_pow({ES['V']}, {ES['RZ']}, 0)
    pm({ES['V']}, {ES['V']}, {ES['V']})
    pm({ES['V']}, 0, {ES['V']})
    pm({ES['V']}, {ES['V']}, {ES['PL1']})
    na({ES['V']}, {ES['V']}, {ES['ZERO']})
    return ec_eq({ES['V']}, {ES['RR']})
end

# Doubling of the point at pp in Jacobian coordinates (x = X / Z^2, y = Y / Z^3), a = -3 (dbl-2001-b with
# Z3 = 2 Y Z: 4M + 4S).
# Z = 0 (the point at infinity) stays 0.
fn jdbl(pp)
    pm({ES['J0']}, pp + 20, pp + 20)
    pm({ES['J1']}, pp + 10, pp + 10)
    pm({ES['J2']}, pp, {ES['J1']})
    pq({ES['J3']}, pp, {ES['J0']}, 1, 1)
    pq({ES['J4']}, pp, {ES['J0']}, 1, 0)
    pm({ES['J3']}, {ES['J3']}, {ES['J4']})
    pq({ES['J5']}, {ES['J3']}, {ES['J3']}, 2, 0)
    pm(pp + 20, pp + 10, pp + 20)
    pq(pp + 20, pp + 20, pp + 20, 1, 0)
    pm(pp, {ES['J5']}, {ES['J5']})
    pq({ES['J2']}, {ES['J2']}, {ES['J2']}, 3, 0)
    pq({ES['J4']}, {ES['J2']}, {ES['J2']}, 1, 0)
    pq(pp, pp, {ES['J4']}, 1, 1)
    pm({ES['J1']}, {ES['J1']}, {ES['J1']})
    pq({ES['J1']}, {ES['J1']}, {ES['J1']}, 7, 0)
    pq({ES['J3']}, {ES['J2']}, pp, 1, 1)
    pm({ES['J3']}, {ES['J5']}, {ES['J3']})
    pq(pp + 10, {ES['J3']}, {ES['J1']}, 1, 1)
    return 0
end

# The point at pp plus the table entry at qq (X, Y, Z, Z^2, Z^3; its negative when ng = 1), Jacobian coordinates.
# jinf = 1: the point at pp is the point at infinity. Equal points are doubled, opposite ones give infinity.
fn jadd(pp, qq, ng)
    if jinf == 1 {{
        ec_pcp(pp, qq)
        if ng == 1 {{
            pq(pp + 10, {ES['ZERO']}, pp + 10, 1, 1)
        }}
        jinf = 0
        return 0
    }}
    pm({ES['J0']}, pp + 20, pp + 20)
    pm({ES['J1']}, pp, qq + 30)
    pm({ES['J2']}, qq, {ES['J0']})
    pm({ES['J3']}, pp + 10, qq + 40)
    pm({ES['J4']}, {ES['J0']}, pp + 20)
    pm({ES['J4']}, qq + 10, {ES['J4']})
    if ng == 1 {{
        pq({ES['J4']}, {ES['ZERO']}, {ES['J4']}, 1, 1)
    }}
    pq({ES['J2']}, {ES['J2']}, {ES['J1']}, 1, 1)
    pq({ES['J4']}, {ES['J4']}, {ES['J3']}, 1, 1)
    if ec_eq({ES['J2']}, {ES['ZERO']}) == 1 {{
        if ec_eq({ES['J4']}, {ES['ZERO']}) == 1 {{
            return jdbl(pp)
        }}
        jinf = 1
        return 0
    }}
    pm({ES['J5']}, {ES['J2']}, {ES['J2']})
    pm({ES['J6']}, {ES['J2']}, {ES['J5']})
    pm({ES['J5']}, {ES['J1']}, {ES['J5']})
    pm(pp + 20, pp + 20, qq + 20)
    pm(pp + 20, pp + 20, {ES['J2']})
    pm(pp, {ES['J4']}, {ES['J4']})
    pq(pp, pp, {ES['J6']}, 1, 1)
    pq(pp, pp, {ES['J5']}, 1, 1)
    pq(pp, pp, {ES['J5']}, 1, 1)
    pq({ES['J5']}, {ES['J5']}, pp, 1, 1)
    pm({ES['J5']}, {ES['J4']}, {ES['J5']})
    pm({ES['J3']}, {ES['J3']}, {ES['J6']})
    pq(pp + 10, {ES['J5']}, {ES['J3']}, 1, 1)
    return 0
end

# The odd multiples P, 3P, .., 15P of the affine point (X, Y at ec[src], ec[src + 10]) as eight table entries of
# 50 limbs (X, Y, Z, Z^2, Z^3) at dst.
fn jodd(src, dst)
    var j = 1
    var d = dst
    ec_cp(dst, src)
    ec_cp(dst + 10, src + 10)
    ec_cp(dst + 20, {ES['ONE']})
    ec_cp(dst + 30, {ES['ONE']})
    ec_cp(dst + 40, {ES['ONE']})
    ec_pcp({ES['TD']}, dst)
    jdbl({ES['TD']})
    pm({ES['TD']} + 30, {ES['TD']} + 20, {ES['TD']} + 20)
    pm({ES['TD']} + 40, {ES['TD']} + 30, {ES['TD']} + 20)
    jinf = 0
    while j < 8 {{
        d = dst + (j * 50)
        ec_pcp(d, d - 50)
        jadd(d, {ES['TD']}, 0)
        pm(d + 30, d + 20, d + 20)
        pm(d + 40, d + 30, d + 20)
        j = j + 1
    }}
    return 0
end

# w (at most 5) bits of the 32-octet big-endian number k[] from bit pos on; bits above 255 are 0.
fn ec_bits(k[], pos, w)
    var r = 0
    var j = 0
    var b = 0
    while j < w {{
        b = pos + j
        if b < 256 {{
            r = r + (((k[31 - (b >> 3)] >> (b & 7)) & 1) << j)
        }}
        j = j + 1
    }}
    return r
end

# Width-5 NAF of k[] into o[0 .. 257): o[i] = 16 + the digit of 2^i (0, or odd from -15 to 15).
fn ec_wnaf(k[], o[])
    var i = 0
    var c = 0
    var d = 0
    while i < 262 {{
        o[i] = 16
        i = i + 1
    }}
    i = 0
    while i < 257 {{
        if ec_bits(k, i, 1) == c {{
            i = i + 1
        }} else {{
            d = ec_bits(k, i, 5) + c
            c = d >> 4
            o[i] = (d + 16) - (c << 5)
            i = i + 5
        }}
    }}
    return 0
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
