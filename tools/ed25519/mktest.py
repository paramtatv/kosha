import sys, hashlib
import os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ref
DG = "०१२३४५६७८९"
def N(n): return "".join(DG[int(c)] for c in str(n))
HEAD = '''मण्डलम् वक्रपरीक्षा ॥
आयातः अष्टक ।
आयातः वक्रमुद्रा ।

सार्वजनिक चरः बी ॱॱ अङ्कः अन्तः अ८ भवति ० ।
सार्वजनिक चरः सा ॱॱ अङ्कः अन्तः अ८ भवति ० ।
सार्वजनिक चरः सं ॱॱ अङ्कः अन्तः अ८ भवति ० ।
सार्वजनिक चरः मु ॱॱ अङ्कः अन्तः अ८ भवति ० ।
सार्वजनिक चरः अपे ॱॱ अङ्कः अन्तः अ८ भवति ० ।
सार्वजनिक चरः फल ॱॱ अङ्कः अन्तः अ८ भवति ० ।

वृत्तिः सूचना आदाय क्र ॱॱ न६४ ऽ ठीक ॱॱ न६४ ददाति न६४ आदि
    चरः अ ॱॱ न६४ भवति अष्टकॱमुद्रणम् आरभ्य ४८ योगः आरभ्य क्र विभाजनम् १० समाप्तम् समाप्तम् ।
    अ भवति अष्टकॱमुद्रणम् आरभ्य ४८ योगः आरभ्य क्र शेषः १० समाप्तम् समाप्तम् ।
    अ भवति अष्टकॱमुद्रणम् ३२ ।
    यदि ठीक समम् १ आदि
        अ भवति अष्टकॱमुद्रणम् ८० ।
        अ भवति अष्टकॱमुद्रणम् ६५ ।
        अ भवति अष्टकॱमुद्रणम् ८३ ।
        अ भवति अष्टकॱमुद्रणम् ८३ ।
    इति अन्यथा आदि
        अ भवति अष्टकॱमुद्रणम् ७० ।
        अ भवति अष्टकॱमुद्रणम् ६५ ।
        अ भवति अष्टकॱमुद्रणम् ७३ ।
        अ भवति अष्टकॱमुद्रणम् ७६ ।
    इति
    अ भवति अष्टकॱमुद्रणम् १० ।
    प्रत्यागमनम् ० ।
इति

वृत्तिः तुलना आदाय दै ॱॱ न६४ ददाति न६४ आदि
    चरः ज ॱॱ न६४ भवति ० ।
    चरः ठीक ॱॱ न६४ भवति १ ।
    यावत् ज न्यूनम् दै आदि
        यदि आरभ्य फल अङ्कः ज अन्तः समाप्तम् असमम् आरभ्य अपे अङ्कः ज अन्तः समाप्तम् आदि
            ठीक भवति ० ।
        इति
        ज भवति ज योगः १ ।
    इति
    प्रत्यागमनम् ठीक ।
इति
'''
body = []; routines = []; cnt = [0]
def B(s): body.append("    " + s)
def fill(arr, data):
    # long fills go in their own routine to keep the entry routine small
    name = f"भरणम्{N(len(routines))}"
    r = [f"वृत्तिः {name} ददाति न६४ आदि"]
    for i, b in enumerate(data): r.append(f"    {arr} अङ्कः {N(i)} अन्तः भवति {N(b)} ।")
    r += ["    प्रत्यागमनम् ० ।", "इति", ""]
    routines.append("\n".join(r)); B(f"अ भवति {name} ।")
def report(expr_ok):
    cnt[0] += 1
    B(f"ठ भवति {expr_ok} ।"); B(f"अ भवति सूचना आरभ्य {N(cnt[0])} ऽ ठ समाप्तम् ।")
labels = []
def t_sha(msg):
    fill("सं", msg); fill("अपे", hashlib.sha512(msg).digest())
    B(f"अ भवति वक्रमुद्राॱशा५१२ आरभ्य सं ऽ {N(len(msg))} ऽ फल समाप्तम् ।"); report("तुलना ६४"); labels.append(f"sha512 len={len(msg)}")
def t_pub(seed, pk):
    fill("बी", seed); fill("अपे", pk)
    B("अ भवति वक्रमुद्राॱसार्वकुञ्जीरचना आरभ्य बी ऽ फल समाप्तम् ।"); report("तुलना ३२"); labels.append("pubkey")
def t_sign(seed, msg, sig):
    fill("बी", seed); fill("सं", msg); fill("अपे", sig)
    B(f"अ भवति वक्रमुद्राॱहस्ताक्षररचना आरभ्य बी ऽ सं ऽ {N(len(msg))} ऽ फल समाप्तम् ।"); report("तुलना ६४"); labels.append(f"sign len={len(msg)}")
def t_ver(pk, msg, sig, want, what):
    fill("सा", pk); fill("सं", msg); fill("मु", sig)
    B(f"अ भवति वक्रमुद्राॱहस्ताक्षरपरीक्षा आरभ्य सा ऽ सं ऽ {N(len(msg))} ऽ मु समाप्तम् ।")
    cnt[0] += 1
    B(f"ठ भवति ० ।"); B(f"यदि अ समम् {N(want)} आदि"); B("    ठ भवति १ ।"); B("इति")
    B(f"अ भवति सूचना आरभ्य {N(cnt[0])} ऽ ठ समाप्तम् ।"); labels.append(f"verify {what} expect {want}")
mode = sys.argv[2]
vec = [(bytes.fromhex(s), bytes.fromhex(pk), bytes.fromhex(m), bytes.fromhex(sg)) for s, pk, m, sg in ref.RFC]
if mode == "all":
    t_sha(b"abc"); t_sha(b""); t_sha(bytes(range(256))[:111]); t_sha(bytes(range(256))[:112]); t_sha(bytes((7*i+3) & 255 for i in range(1024)))
    for i, (s, pk, m, sg) in enumerate(vec):
        t_pub(s, pk); t_sign(s, m, sg); t_ver(pk, m, sg, 1, f"RFC TEST {i+1}")
    s, pk, m, sg = vec[2]
    bad = bytearray(sg); bad[3] ^= 4; t_ver(pk, m, bytes(bad), 0, "flipped R bit")
    bad = bytearray(sg); bad[40] ^= 1; t_ver(pk, m, bytes(bad), 0, "flipped S bit")
    t_ver(pk, bytes([m[0] ^ 1, m[1]]), sg, 0, "flipped message bit")
    t_ver(vec[1][1], m, sg, 0, "wrong public key")
    mal = sg[:32] + (int.from_bytes(sg[32:], 'little') + ref.L).to_bytes(32, 'little')
    assert not ref.verify(pk, m, mal); t_ver(pk, m, mal, 0, "S+L malleated")
    t_ver(pk, m + b"\x00", sg, 0, "message one byte longer")
    t_ver(ref.p.to_bytes(32, 'little'), m, sg, 0, "non-canonical key y=p")
    t_ver((2).to_bytes(32, 'little'), m, sg, 0, "key not on curve (y=2)") if ref.dec((2).to_bytes(32,'little')) is None else None
    big = bytes((31*i+5) & 255 for i in range(1023)); seed = hashlib.sha256(b"kosha ed25519 test").digest()
    pk2 = ref.pub(seed); sg2 = ref.sign(seed, big); assert ref.verify(pk2, big, sg2)
    t_pub(seed, pk2); t_sign(seed, big, sg2); t_ver(pk2, big, sg2, 1, "1023-byte message (reference-generated)")
    bad = bytearray(big); bad[1022] ^= 128; t_ver(pk2, bytes(bad), sg2, 0, "1023-byte message, last bit flipped")
    m3 = bytes(range(200)); sg3 = ref.sign(seed, m3); t_sign(seed, m3, sg3); t_ver(pk2, m3, sg3, 1, "200-byte message")
    # signatures whose key has the sign bit set / clear, many seeds
    for j in range(4):
        sd = hashlib.sha256(bytes([j])).digest(); mm = hashlib.sha256(sd).digest()[:j*9]
        t_pub(sd, ref.pub(sd)); t_ver(ref.pub(sd), mm, ref.sign(sd, mm), 1, f"random seed {j}")
elif mode == "ctpub":
    # constant-path check: one key generation for the seed given in hex (see ctcheck.py)
    sd = bytes.fromhex(sys.argv[3]); t_pub(sd, ref.pub(sd))
elif mode == "ctsign":
    # constant-path check: one signature for the seed and message given in hex
    sd = bytes.fromhex(sys.argv[3]); mm = bytes.fromhex(sys.argv[4]) if len(sys.argv) > 4 else b""
    t_sign(sd, mm, ref.sign(sd, mm))
elif mode == "init":
    B("अ भवति वक्रमुद्राॱशा५१२ आरभ्य सं ऽ ० ऽ फल समाप्तम् ।")
elif mode == "pub":
    fill("बी", vec[2][0]); B("अ भवति वक्रमुद्राॱसार्वकुञ्जीरचना आरभ्य बी ऽ फल समाप्तम् ।")
elif mode == "sign":
    fill("बी", vec[2][0]); fill("सं", vec[2][2]); B("अ भवति वक्रमुद्राॱहस्ताक्षररचना आरभ्य बी ऽ सं ऽ २ ऽ फल समाप्तम् ।")
elif mode == "verify":
    fill("सा", vec[2][1]); fill("सं", vec[2][2]); fill("मु", vec[2][3]); B("अ भवति वक्रमुद्राॱहस्ताक्षरपरीक्षा आरभ्य सा ऽ सं ऽ २ ऽ मु समाप्तम् ।")
    B("अ भवति सूचना आरभ्य १ ऽ अ समाप्तम् ।")
main = ["सार्वजनिक वृत्तिः मुख्यम् ददाति न६४ आदि", "    चरः अ ॱॱ न६४ भवति ० ।", "    चरः ठ ॱॱ न६४ भवति ० ।",
        "    बी अङ्कः ३१ अन्तः भवति ० ।", "    सा अङ्कः ३१ अन्तः भवति ० ।", "    सं अङ्कः १०२३ अन्तः भवति ० ।", "    मु अङ्कः ६३ अन्तः भवति ० ।",
        "    अपे अङ्कः ६३ अन्तः भवति ० ।", "    फल अङ्कः ६३ अन्तः भवति ० ।"] + body + ["    प्रत्यागमनम् ० ।", "इति", ""]
open(sys.argv[1], "w", encoding="utf-8").write(HEAD + "\n" + "\n".join(routines) + "\n" + "\n".join(main))
open(sys.argv[1] + ".labels", "w").write("\n".join(f"{i+1:02d} {l}" for i, l in enumerate(labels)) + "\n")
