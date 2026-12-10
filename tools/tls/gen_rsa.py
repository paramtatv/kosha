"""RSA signature verification for src/tls13.t1, in the notation of t1dsl.py: sha256WithRSAEncryption
(PKCS#1 v1.5) with a 2,048-bit modulus and the public exponent 65537, as certificate authorities use it.

Only verification: every value here is public, so branches may depend on the data. There is no RSA signing
(a private-key operation costs about 700 million instructions with rs_mm below and is not offered; v0.9.9
re-estimate: a product-scanning Montgomery product measured 169,713 instructions for 1,040 bits, so the two
CRT halves of a 2,048-bit signature still take at least 2 x 1,280 x 169,713 = about 434 million).

Numbers are 80 limbs of 26 bits in rw[]. s^65537 mod n is computed with a Montgomery product (R = 2^2080):
s R mod n by 2,080 modular doublings, sixteen squarings, one product with s itself, which also leaves the
Montgomery form. The result must equal 00 01 FF .. FF 00 || DigestInfo(SHA-256) || hash exactly.
"""
M26 = (1 << 26) - 1
NL = 80
N, A, B, T, X = 0, 80, 160, 240, 410
RW_WORDS = 490
DIGESTINFO = bytes.fromhex("3031300d060960864801650304020105000420")


def emit(E, block):
    block(f"""
# ---- RSA-2048 signature verification (PKCS#1 v1.5, SHA-256, e = 65537); public data only ----
# rw[d ..] = rw[a ..] * rw[b ..] / 2^2080 modulo the modulus at rw[0 ..]; inputs and result below the modulus.
fn rs_mm(d, a, b)
    var i = 0
    var j = 0
    var bi = 0
    var m = 0
    var c = 0
    var v = 0
    while i < {2 * NL + 2} {{
        rw[{T} + i] = 0
        i = i + 1
    }}
    i = 0
    while i < {NL} {{
        bi = rw[b + i]
        c = 0
        j = 0
        while j < {NL} {{
            v = rw[{T} + i + j] + (rw[a + j] * bi) + c
            rw[{T} + i + j] = v & {M26}
            c = v >> 26
            j = j + 1
        }}
        v = rw[{T + NL} + i] + c
        rw[{T + NL} + i] = v & {M26}
        rw[{T + NL + 1} + i] = rw[{T + NL + 1} + i] + (v >> 26)
        m = (rw[{T} + i] * rn0) & {M26}
        c = 0
        j = 0
        while j < {NL} {{
            v = rw[{T} + i + j] + (rw[j] * m) + c
            rw[{T} + i + j] = v & {M26}
            c = v >> 26
            j = j + 1
        }}
        v = rw[{T + NL} + i] + c
        rw[{T + NL} + i] = v & {M26}
        rw[{T + NL + 1} + i] = rw[{T + NL + 1} + i] + (v >> 26)
        i = i + 1
    }}
    j = 0
    while j < {NL} {{
        rw[d + j] = rw[{T + NL} + j]
        j = j + 1
    }}
    if rw[{T + 2 * NL}] != 0 {{
        return rs_sub(d)
    }}
    if rs_ge(d) == 1 {{
        return rs_sub(d)
    }}
    return 0
end

# 1 when the number at rw[a ..] is not below the modulus.
fn rs_ge(a)
    var i = {NL}
    while i > 0 {{
        i = i - 1
        if rw[a + i] > rw[i] {{
            return 1
        }}
        if rw[a + i] < rw[i] {{
            return 0
        }}
    }}
    return 1
end

# rw[a ..] = rw[a ..] - modulus (limb by limb, the final borrow dropped).
fn rs_sub(a)
    var i = 0
    var bw = 0
    var v = 0
    while i < {NL} {{
        v = ((rw[a + i] + {1 << 26}) - rw[i]) - bw
        rw[a + i] = v & {M26}
        bw = 1 - (v >> 26)
        i = i + 1
    }}
    return 0
end

# The n big-endian octets a[p .. p+n) (n <= 256) as limbs at rw[g ..].
fn rs_load(g, a[], p, n)
    var i = 0
    var ix = 0
    var tot = n << 3
    while i < {NL} {{
        rw[g + i] = 0
        i = i + 1
    }}
    i = 0
    while i < tot {{
        ix = i / 26
        rw[g + ix] = rw[g + ix] + (((a[p + ((n - 1) - (i >> 3))] >> (i & 7)) & 1) << (i - (ix * 26)))
        i = i + 1
    }}
    return 0
end

# 1 when sgn[so .. so+sl) is a PKCS#1 v1.5 signature over the SHA-256 hash hh[0 .. 32) by the RSA key
# key[ko .. ko+kl) (DER SEQUENCE {{ modulus, exponent }}): modulus of exactly 2,048 bits, exponent 65537.
fn rs_verify(hh[], sgn[], so, sl, key[], ko, kl)
    var e = ko + kl
    var q = der_hdr(key, ko, e)
    var i = 0
    var c = 0
    var v = 0
    var x = 1
    var mp = 0
    if q != e {{
        return 0
    }}
    if dtag != 48 {{
        return 0
    }}
    q = der_hdr(key, dval, e)
    if q == 0 {{
        return 0
    }}
    if dtag != 2 {{
        return 0
    }}
    mp = dval
    if dlen == 257 {{
        if key[mp] != 0 {{
            return 0
        }}
        mp = mp + 1
        dlen = 256
    }}
    if dlen != 256 {{
        return 0
    }}
    if key[mp] < 128 {{
        return 0
    }}
    q = der_hdr(key, q, e)
    if q != e {{
        return 0
    }}
    if dtag != 2 {{
        return 0
    }}
    if dlen != 3 {{
        return 0
    }}
    if ((key[dval] << 16) + (key[dval + 1] << 8) + key[dval + 2]) != 65537 {{
        return 0
    }}
    if sl != 256 {{
        return 0
    }}
    rs_load(0, key, mp, 256)
    if (rw[0] & 1) == 0 {{
        return 0
    }}
    rs_load({A}, sgn, so, 256)
    if rs_ge({A}) == 1 {{
        return 0
    }}
    # rn0 = -1 / modulus mod 2^26 (Newton: the number of right bits doubles each round)
    while i < 5 {{
        v = (rw[0] * x) & {M26}
        x = (x * ({M26 + 3} - v)) & {M26}
        i = i + 1
    }}
    rn0 = ({M26 + 1} - x) & {M26}
    # B = s 2^2080 mod n
    i = 0
    while i < {NL} {{
        rw[{B} + i] = rw[{A} + i]
        i = i + 1
    }}
    q = 0
    while q < {26 * NL} {{
        c = 0
        i = 0
        while i < {NL} {{
            v = (rw[{B} + i] << 1) + c
            rw[{B} + i] = v & {M26}
            c = v >> 26
            i = i + 1
        }}
        if rs_ge({B}) == 1 {{
            rs_sub({B})
        }}
        q = q + 1
    }}
    rs_mm({X}, {B}, {B})
    i = 1
    while i < 16 {{
        rs_mm({X}, {X}, {X})
        i = i + 1
    }}
    rs_mm({X}, {X}, {A})
    # the expected encoded message
    rem[0] = 0
    rem[1] = 1
    i = 2
    while i < 204 {{
        rem[i] = 255
        i = i + 1
    }}
    rem[204] = 0
""")
    for i, ch in enumerate(DIGESTINFO):
        E(f"    rem[{205 + i}] = {ch}")
    block(f"""
    i = 0
    while i < 32 {{
        rem[224 + i] = hh[i]
        i = i + 1
    }}
    rs_load({B}, rem, 0, 256)
    i = 0
    while i < {NL} {{
        if rw[{X} + i] != rw[{B} + i] {{
            return 0
        }}
        i = i + 1
    }}
    return 1
end
""")
    E()
