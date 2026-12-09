import hashlib
p = 2**255 - 19
L = 2**252 + 27742317777372353535851937790883648493
d = (-121665 * pow(121666, p-2, p)) % p
I = pow(2, (p-1)//4, p)
def inv(x): return pow(x, p-2, p)
def xrec(y, sign):
    xx = (y*y-1) * inv(d*y*y+1) % p
    x = pow(xx, (p+3)//8, p)
    if (x*x - xx) % p: x = x*I % p
    if (x*x - xx) % p: return None
    if x == 0 and sign: return None
    if x & 1 != sign: x = p - x
    return x
By = 4 * inv(5) % p
Bx = xrec(By, 0)
B = (Bx, By, 1, Bx*By % p)
def add(P, Q):
    x1,y1,z1,t1 = P; x2,y2,z2,t2 = Q
    a = (y1-x1)*(y2-x2) % p; b = (y1+x1)*(y2+x2) % p
    c = t1*2*d*t2 % p; dd = z1*2*z2 % p
    e = b-a; f = dd-c; g = dd+c; h = b+a
    return (e*f % p, g*h % p, f*g % p, e*h % p)
def mul(s, P):
    Q = (0,1,1,0)
    while s:
        if s & 1: Q = add(Q, P)
        P = add(P, P); s >>= 1
    return Q
def enc(P):
    zi = inv(P[2]); x = P[0]*zi % p; y = P[1]*zi % p
    return (y | ((x & 1) << 255)).to_bytes(32, 'little')
def dec(s):
    y = int.from_bytes(s, 'little'); sign = y >> 255; y &= (1<<255)-1
    if y >= p: return None
    x = xrec(y, sign)
    if x is None: return None
    return (x, y, 1, x*y % p)
def H(m): return hashlib.sha512(m).digest()
def expand(seed):
    h = H(seed); a = int.from_bytes(h[:32], 'little')
    a &= (1<<254) - 8; a |= 1 << 254
    return a, h[32:]
def pub(seed): return enc(mul(expand(seed)[0], B))
def sign(seed, m):
    a, pre = expand(seed); A = enc(mul(a, B))
    r = int.from_bytes(H(pre+m), 'little') % L
    R = enc(mul(r, B))
    k = int.from_bytes(H(R+A+m), 'little') % L
    return R + ((r + k*a) % L).to_bytes(32, 'little')
def verify(A, m, sig):
    if len(sig) != 64: return False
    P = dec(A)
    if P is None: return False
    s = int.from_bytes(sig[32:], 'little')
    if s >= L: return False
    k = int.from_bytes(H(sig[:32]+A+m), 'little') % L
    nA = (p-P[0], P[1], P[2], p-P[3])
    return enc(add(mul(s, B), mul(k, nA))) == sig[:32]
RFC = [
 ("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60","d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a","",
  "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"),
 ("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb","3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c","72",
  "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"),
 ("c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7","fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025","af82",
  "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a"),
]
if __name__ == "__main__":
    for s, pk, m, sg in RFC:
        s = bytes.fromhex(s); m = bytes.fromhex(m)
        print(pub(s).hex() == pk, sign(s, m).hex() == sg, verify(bytes.fromhex(pk), m, bytes.fromhex(sg)))
    try:
        from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
        print("cryptography available")
    except Exception as e: print("no cryptography lib")
