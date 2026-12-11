"""The X.509 reading that src/tls13.t1 needs, in the notation of t1dsl.py.

emit(E, block) appends the routines. Only what the TLS server uses is read: where the
to-be-signed part and the signature are, which algorithms sign the certificate and own its key,
the validity period, issuer and subject as octet strings, and the subject's common name.
Every read is bounded by the enclosing object; a certificate that does not have the expected
shape is refused as a whole.
"""
OIDS = {
    "ed": bytes.fromhex("2b6570"),                      # id-Ed25519
    "ecpub": bytes.fromhex("2a8648ce3d0201"),           # id-ecPublicKey
    "p256": bytes.fromhex("2a8648ce3d030107"),          # prime256v1
    "ecsha": bytes.fromhex("2a8648ce3d040302"),         # ecdsa-with-SHA256
    "rsasha": bytes.fromhex("2a864886f70d01010b"),      # sha256WithRSAEncryption
    "cn": bytes.fromhex("550403"),                      # commonName
    "rsakey": bytes.fromhex("2a864886f70d010101"),      # rsaEncryption
    "cauth": bytes.fromhex("2b06010505070302"),         # id-kp-clientAuth
    "anyeku": bytes.fromhex("551d2500"),                # anyExtendedKeyUsage
}


def emit(E, block):
    block("""
# ---- X.509 (DER) ----
# Header of the object at a[p ..], which must end at or before e. Sets dtag, dlen and dval (where the
# content starts) and returns the position after the object, or 0 when it does not fit.
fn der_hdr(a[], p, e)
    if (p + 2) > e {
        return 0
    }
    dtag = a[p]
    var l = a[p + 1]
    var q = p + 2
    var nb = 0
    if l > 127 {
        nb = l & 127
        if nb == 0 {
            return 0
        }
        if nb > 3 {
            return 0
        }
        if (q + nb) > e {
            return 0
        }
        l = 0
        while nb > 0 {
            l = (l << 8) + a[q]
            q = q + 1
            nb = nb - 1
        }
    }
    if (q + l) > e {
        return 0
    }
    dval = q
    dlen = l
    return q + l
end

# Two decimal digits at a[p ..]; 999 when they are not digits.
fn der_dd(a[], p)
    var x = a[p]
    var y = a[p + 1]
    if x < 48 {
        return 999
    }
    if x > 57 {
        return 999
    }
    if y < 48 {
        return 999
    }
    if y > 57 {
        return 999
    }
    return ((x - 48) * 10) + (y - 48)
end

# UTCTime (tag 23, YYMMDDHHMMSSZ) or GeneralizedTime (tag 24, YYYYMMDDHHMMSSZ) at a[p .. p+l) as seconds
# since 1970-01-01; 0 when it is not in one of these forms or lies before 1970.
fn der_time(a[], p, l, tag)
    var y = 0
    var q = p
    var c = 0
    if tag == 23 {
        if l != 13 {
            return 0
        }
        y = der_dd(a, q)
        if y > 99 {
            return 0
        }
        if y < 50 {
            y = y + 2000
        } else {
            y = y + 1900
        }
        q = q + 2
    } else {
        if tag != 24 {
            return 0
        }
        if l != 15 {
            return 0
        }
        c = der_dd(a, q)
        y = der_dd(a, q + 2)
        if c > 99 {
            return 0
        }
        if y > 99 {
            return 0
        }
        y = (c * 100) + y
        q = q + 4
    }
    var mo = der_dd(a, q)
    var d = der_dd(a, q + 2)
    var h = der_dd(a, q + 4)
    var mi = der_dd(a, q + 6)
    var s = der_dd(a, q + 8)
    if a[q + 10] != 90 {
        return 0
    }
    if y < 1970 {
        return 0
    }
    if mo < 1 {
        return 0
    }
    if mo > 12 {
        return 0
    }
    if d < 1 {
        return 0
    }
    if d > 31 {
        return 0
    }
    if h > 23 {
        return 0
    }
    if mi > 59 {
        return 0
    }
    if s > 60 {
        return 0
    }
    var aa = (14 - mo) / 12
    var yy = (y + 4800) - aa
    var mm = (mo + (12 * aa)) - 3
    var jdn = (d + (((153 * mm) + 2) / 5) + (365 * yy) + (yy / 4) + (yy / 400)) - ((yy / 100) + 32045)
    return ((jdn - 2440588) * 86400) + (h * 3600) + (mi * 60) + s
end
""")
    E()
    block("""
# 1 when a[p .. p+l) is the n-octet object identifier whose octets are w0 (the first seven, lowest octet first)
# and w1 (the rest). v0.9.9: one loop for every identifier (each compare is an array access in the image).
fn oid_is(a[], p, l, n, w0, w1)
    var i = 0
    var w = w0
    if l != n {
        return 0
    }
    while i < n {
        if i == 7 {
            w = w1
        }
        if a[p + i] != (w & 255) {
            return 0
        }
        w = w >> 8
        i = i + 1
    }
    return 1
end
""")
    E()
    for name, oid in OIDS.items():
        w0 = int.from_bytes(oid[:7], "little")
        w1 = int.from_bytes(oid[7:], "little")
        E(f"# 1 when a[p .. p+l) is the object identifier {oid.hex()}")
        E(f"fn oid_{name}(a[], p, l)")
        E(f"    return oid_is(a, p, l, {len(oid)}, {w0}, {w1})")
        E("end")
        E()
    block("""
# Signature algorithm in the AlgorithmIdentifier content a[p .. e): 1 Ed25519, 2 ecdsa-with-SHA256,
# 3 sha256WithRSAEncryption, 0 anything else.
fn x_sigalg(a[], p, e)
    var q = der_hdr(a, p, e)
    if q == 0 {
        return 0
    }
    if dtag != 6 {
        return 0
    }
    if oid_ed(a, dval, dlen) == 1 {
        return 1
    }
    if oid_ecsha(a, dval, dlen) == 1 {
        return 2
    }
    if oid_rsasha(a, dval, dlen) == 1 {
        return 3
    }
    return 0
end

# Key algorithm in the AlgorithmIdentifier content a[p .. e): 1 Ed25519, 2 EC key on P-256, 3 RSA, 0 anything else.
fn x_keyalg(a[], p, e)
    var q = der_hdr(a, p, e)
    if q == 0 {
        return 0
    }
    if dtag != 6 {
        return 0
    }
    if oid_ed(a, dval, dlen) == 1 {
        return 1
    }
    if oid_rsakey(a, dval, dlen) == 1 {
        return 3
    }
    if oid_ecpub(a, dval, dlen) == 0 {
        return 0
    }
    q = der_hdr(a, q, e)
    if q == 0 {
        return 0
    }
    if dtag != 6 {
        return 0
    }
    if oid_p256(a, dval, dlen) == 1 {
        return 2
    }
    return 0
end

# Common name in the Name content a[p .. e): sets xcno / xcnl (0 length when there is none).
fn x_cn(a[], p0, e)
    var p = p0
    var q = 0
    var sp = 0
    var se = 0
    var ap = 0
    var ae = 0
    xcno = 0
    xcnl = 0
    while p < e {
        q = der_hdr(a, p, e)
        if q == 0 {
            return 0
        }
        sp = dval
        se = q
        p = q
        while sp < se {
            q = der_hdr(a, sp, se)
            if q == 0 {
                return 0
            }
            ap = dval
            ae = q
            sp = q
            q = der_hdr(a, ap, ae)
            if q == 0 {
                return 0
            }
            if dtag == 6 {
                if oid_cn(a, dval, dlen) == 1 {
                    q = der_hdr(a, q, ae)
                    if q == 0 {
                        return 0
                    }
                    xcno = dval
                    xcnl = dlen
                }
            }
        }
    }
    return 1
end

# The extensions a[p0 .. e) of a certificate (content of the [3] field). Sets
#   xca    1 when basicConstraints says cA          xpl   its pathLenConstraint (99 = none)
#   xku    first octet of keyUsage (65536 = absent; 128 digitalSignature, 4 keyCertSign)
#   xeku   0 = no extendedKeyUsage, 1 = it names clientAuth or anyExtendedKeyUsage, 2 = it names neither
#   xcrit  1 when an extension other than these three and the two below is marked critical
#   v0.9.10: xsao / xsae  content of subjectAltName (GeneralNames), 0 / 0 when absent
#            xnco / xnce  content of nameConstraints, 0 / 0 when absent (checked by nc_all)
fn x_exts(a[], p0, e)
    var q = der_hdr(a, p0, e)
    if q != e {
        return 0
    }
    if dtag != 48 {
        return 0
    }
    var p = dval
    var xe = 0
    var id = 0
    var crit = 0
    var vp = 0
    var ve = 0
    while p < e {
        q = der_hdr(a, p, e)
        if q == 0 {
            return 0
        }
        if dtag != 48 {
            return 0
        }
        xe = q
        q = der_hdr(a, dval, xe)
        if q == 0 {
            return 0
        }
        if dtag != 6 {
            return 0
        }
        id = 0
        if dlen == 3 {
            if a[dval] == 85 {
                if a[dval + 1] == 29 {
                    id = a[dval + 2]
                }
            }
        }
        q = der_hdr(a, q, xe)
        if q == 0 {
            return 0
        }
        crit = 0
        if dtag == 1 {
            if dlen != 1 {
                return 0
            }
            if a[dval] != 0 {
                crit = 1
            }
            q = der_hdr(a, q, xe)
            if q == 0 {
                return 0
            }
        }
        if dtag != 4 {
            return 0
        }
        if q != xe {
            return 0
        }
        vp = dval
        ve = q
        q = der_hdr(a, vp, ve)
        if q != ve {
            return 0
        }
        if id == 19 {
            crit = 0
            if dtag != 48 {
                return 0
            }
            vp = dval
            if vp < ve {
                q = der_hdr(a, vp, ve)
                if q == 0 {
                    return 0
                }
                if dtag == 1 {
                    if dlen != 1 {
                        return 0
                    }
                    if a[dval] != 0 {
                        xca = 1
                    }
                    dtag = 0
                    if q < ve {
                        q = der_hdr(a, q, ve)
                        if q == 0 {
                            return 0
                        }
                    }
                }
                if dtag == 2 {
                    if dlen != 1 {
                        return 0
                    }
                    xpl = a[dval]
                }
            }
        }
        if id == 17 {
            crit = 0
            if dtag != 48 {
                return 0
            }
            xsao = dval
            xsae = ve
        }
        if id == 30 {
            crit = 0
            if dtag != 48 {
                return 0
            }
            xnco = dval
            xnce = ve
        }
        if id == 15 {
            crit = 0
            if dtag != 3 {
                return 0
            }
            if dlen < 2 {
                return 0
            }
            xku = a[dval + 1]
        }
        if id == 37 {
            crit = 0
            if dtag != 48 {
                return 0
            }
            xeku = 2
            vp = dval
            while vp < ve {
                vp = der_hdr(a, vp, ve)
                if vp == 0 {
                    return 0
                }
                if oid_cauth(a, dval, dlen) == 1 {
                    xeku = 1
                }
                if oid_anyeku(a, dval, dlen) == 1 {
                    xeku = 1
                }
            }
        }
        if crit == 1 {
            xcrit = 1
        }
        p = xe
    }
    return 1
end

# Read the certificate a[p0 .. p0+n). Returns 1 and sets
#   xtbs / xtbl   the to-be-signed part (with its header)      xsig         its signature algorithm (x_sigalg)
#   xsgo / xsgl   the signature octets                         xiso / xisl  the issuer Name (with header)
#   xsuo / xsul   the subject Name (with header)               xnbf / xnaf  validity, seconds since 1970
#   xkind         the key algorithm (x_keyalg)                 xpko / xpkl  the public key octets
#   xcno / xcnl   the subject's common name                    xca, xpl, xku, xeku, xcrit  see x_exts
# or returns 0 when the octets are not one certificate of that shape.
fn cert_scan(a[], p0, n)
    var e = p0 + n
    var q = der_hdr(a, p0, e)
    if q != e {
        return 0
    }
    if dtag != 48 {
        return 0
    }
    var p = dval
    q = der_hdr(a, p, e)
    if q == 0 {
        return 0
    }
    if dtag != 48 {
        return 0
    }
    xtbs = p
    xtbl = q - p
    var tp = dval
    var te = q
    p = q
    q = der_hdr(a, p, e)
    if q == 0 {
        return 0
    }
    if dtag != 48 {
        return 0
    }
    p = q
    xsig = x_sigalg(a, dval, q)
    q = der_hdr(a, p, e)
    if q != e {
        return 0
    }
    if dtag != 3 {
        return 0
    }
    if dlen < 1 {
        return 0
    }
    xsgo = dval + 1
    xsgl = dlen - 1
    p = tp
    q = der_hdr(a, p, te)
    if q == 0 {
        return 0
    }
    if dtag == 160 {
        p = q
        q = der_hdr(a, p, te)
        if q == 0 {
            return 0
        }
    }
    if dtag != 2 {
        return 0
    }
    p = q
    q = der_hdr(a, p, te)
    if q == 0 {
        return 0
    }
    if dtag != 48 {
        return 0
    }
    p = q
    q = der_hdr(a, p, te)
    if q == 0 {
        return 0
    }
    if dtag != 48 {
        return 0
    }
    xiso = p
    xisl = q - p
    p = q
    q = der_hdr(a, p, te)
    if q == 0 {
        return 0
    }
    if dtag != 48 {
        return 0
    }
    var ve = q
    var vq = der_hdr(a, dval, ve)
    if vq == 0 {
        return 0
    }
    xnbf = der_time(a, dval, dlen, dtag)
    vq = der_hdr(a, vq, ve)
    if vq == 0 {
        return 0
    }
    xnaf = der_time(a, dval, dlen, dtag)
    if xnbf == 0 {
        return 0
    }
    if xnaf == 0 {
        return 0
    }
    p = ve
    q = der_hdr(a, p, te)
    if q == 0 {
        return 0
    }
    if dtag != 48 {
        return 0
    }
    xsuo = p
    xsul = q - p
    var sq = q
    if x_cn(a, dval, q) == 0 {
        return 0
    }
    p = sq
    q = der_hdr(a, p, te)
    if q == 0 {
        return 0
    }
    if dtag != 48 {
        return 0
    }
    var se = q
    sq = der_hdr(a, dval, se)
    if sq == 0 {
        return 0
    }
    if dtag != 48 {
        return 0
    }
    xkind = x_keyalg(a, dval, sq)
    sq = der_hdr(a, sq, se)
    if sq == 0 {
        return 0
    }
    if dtag != 3 {
        return 0
    }
    if dlen < 1 {
        return 0
    }
    xpko = dval + 1
    xpkl = dlen - 1
    xca = 0
    xpl = 99
    xku = 65536
    xeku = 0
    xcrit = 0
    xsao = 0
    xsae = 0
    xnco = 0
    xnce = 0
    p = se
    while p < te {
        q = der_hdr(a, p, te)
        if q == 0 {
            return 0
        }
        if dtag == 163 {
            if x_exts(a, dval, q) == 0 {
                return 0
            }
        }
        p = q
    }
    return 1
end

# ---- Name constraints (RFC 5280 4.2.1.10), v0.9.10 ----
# Forms checked: directoryName (the subject, and directoryName entries of subjectAltName; the base must be a
# leading run of whole RDNs, compared octet for octet), dNSName (the base and any labels added on the left; a
# base ".x" only below x) and rfc822Name (a mailbox, every mailbox at a host, or ".x": at any host below x);
# dNSName and rfc822Name ignore ASCII case. A subjectAltName entry of any other form is refused when the
# constraints name that form. A subtree with minimum or maximum, or a constraint that cannot be read, is refused.

# 1 when the base c[bp .. bp+bl) of form t covers the name hs[ap .. ae); 2 when the base cannot be read.
fn nc_match(c[], t, bp, bl, ap, ae)
    var nl = ae - ap
    var i = 0
    var d = 0
    var x = 0
    var y = 0
    var b = bp
    var n = bl
    if t == 164 {
        if der_hdr(c, b, b + n) != (b + n) {
            return 2
        }
        if dtag != 48 {
            return 2
        }
        b = dval
        n = dlen
        if n > nl {
            return 0
        }
        while i < n {
            d = d + (c[b + i] ^ hs[ap + i])
            i = i + 1
        }
        if d == 0 {
            return 1
        }
        return 0
    }
    if n == 0 {
        return 1
    }
    if n > nl {
        return 0
    }
    while i < n {
        x = c[b + i]
        y = hs[(ae - n) + i]
        if x > 64 {
            if x < 91 {
                x = x + 32
            }
        }
        if y > 64 {
            if y < 91 {
                y = y + 32
            }
        }
        d = d + (x ^ y)
        i = i + 1
    }
    if d != 0 {
        return 0
    }
    if c[b] == 46 {
        if nl > n {
            return 1
        }
        return 0
    }
    if nl == n {
        return 1
    }
    i = 0
    while i < n {
        if c[b + i] == 64 {
            return 0
        }
        i = i + 1
    }
    x = hs[(ae - n) - 1]
    if t == 130 {
        if x == 46 {
            return 1
        }
        return 0
    }
    if x == 64 {
        return 1
    }
    return 0
end

# 1 when the name hs[ap .. ae) of form t (a GeneralName tag; 164 = a Name's content) satisfies the
# NameConstraints content c[np .. ne): inside a permitted subtree of its form when there is one, inside no
# excluded subtree. 0 otherwise or when the constraints cannot be read.
fn nc_name(c[], np, ne, t, ap, ae)
    var p = np
    var q = 0
    var sp = 0
    var se = 0
    var md = 0
    var hasp = 0
    var okp = 0
    var m = 0
    var sup = 0
    if t == 164 {
        sup = 1
    }
    if t == 130 {
        sup = 1
    }
    if t == 129 {
        sup = 1
    }
    while p < ne {
        q = der_hdr(c, p, ne)
        if q == 0 {
            return 0
        }
        md = dtag
        if md < 160 {
            return 0
        }
        if md > 161 {
            return 0
        }
        sp = dval
        se = q
        p = q
        while sp < se {
            q = der_hdr(c, sp, se)
            if q == 0 {
                return 0
            }
            if dtag != 48 {
                return 0
            }
            if der_hdr(c, dval, q) != q {
                return 0
            }
            sp = q
            if dtag == t {
                if sup == 0 {
                    return 0
                }
                m = nc_match(c, t, dval, dlen, ap, ae)
                if m == 2 {
                    return 0
                }
                if md == 160 {
                    hasp = 1
                    if m == 1 {
                        okp = 1
                    }
                } else {
                    if m == 1 {
                        return 0
                    }
                }
            }
        }
    }
    if hasp == okp {
        return 1
    }
    return 0
end

# 1 when every name of the certificates 0 .. n-1 of the chain (subjects in nso / nsl, subjectAltName in
# nao / nae, positions in hs[]) satisfies the NameConstraints content c[np .. ne).
fn nc_all(c[], np, ne, n)
    var j = 0
    var p = 0
    var e = 0
    var q = 0
    var t = 0
    while j < n {
        if nsl[j] > 0 {
            if nc_name(c, np, ne, 164, nso[j], nso[j] + nsl[j]) == 0 {
                return 0
            }
        }
        p = nao[j]
        e = nae[j]
        while p < e {
            q = der_hdr(hs, p, e)
            if q == 0 {
                return 0
            }
            t = dtag
            if t == 164 {
                if der_hdr(hs, dval, q) != q {
                    return 0
                }
            }
            if nc_name(c, np, ne, t, dval, dval + dlen) == 0 {
                return 0
            }
            p = q
        }
        j = j + 1
    }
    return 1
end

fn put32(o[], p, v)
    o[p] = (v >> 24) & 255
    o[p + 1] = (v >> 16) & 255
    o[p + 2] = (v >> 8) & 255
    o[p + 3] = v & 255
    return 0
end

# Test entry: reads c[0 .. n) and writes sixteen 4-octet big-endian values to o[]: result, xtbs, xtbl, xsig,
# xsgo, xsgl, xiso, xisl, xsuo, xsul, xkind, xpko, xpkl, xcno, xcnl, then the two validity times as 8 octets each.
fn cert_test(c[], n, o[]) pub
    setup()
    var r = cert_scan(c, 0, n)
    put32(o, 0, r)
    put32(o, 4, xtbs)
    put32(o, 8, xtbl)
    put32(o, 12, xsig)
    put32(o, 16, xsgo)
    put32(o, 20, xsgl)
    put32(o, 24, xiso)
    put32(o, 28, xisl)
    put32(o, 32, xsuo)
    put32(o, 36, xsul)
    put32(o, 40, xkind)
    put32(o, 44, xpko)
    put32(o, 48, xpkl)
    put32(o, 52, xcno)
    put32(o, 56, xcnl)
    put32(o, 60, xnbf >> 32)
    put32(o, 64, xnbf & 0xffffffff)
    put32(o, 68, xnaf >> 32)
    put32(o, 72, xnaf & 0xffffffff)
    return r
end

""")
    E()
