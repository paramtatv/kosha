import sys
HN_HEX = (
    "ef4f4191f10144f931060091f10104f9310080d2f10904f9c0035fd6"
)
HR_HEX = (
    "ef4f4191f00544f910060091f00504f910124092f011108bf1fd07f9f15b41f9119204f9f14346f9119604f9f10944f9d101"
    "00b5f10144f9910100b4f10d44f931060091f10d04f93f4200f1e8000054310600d1f011118bf15b41f9111204f9f14346f9"
    "111604f9ff0904f9f1fd47f9c0035fd6"
)
HD_HEX = (
    "ef4f4191fef907f9030d00103f000094e00144f944000094030d00103d000094e00544f940000094a30c003039000094e043"
    "46f93c000094630c005035000094e00d44f93800009450000094e90d44f93f4100f10a0280d229918a9a080080d21f0109eb"
    "c2010054430b005027000094eb11088b601144f939000094e30c003024000094eb11088b601544f9260000943e0000940805"
    "0091f2ffff17e90544f9287d00f12a0080d208818a9a1f0109eb88020054630b005014000094e00308aa19000094430b0070"
    "120000940b114092eb110b8b609144f921000094e30900300c0000940b114092eb110b8b609544f90d000094250000940805"
    "0091ecffff17fef947f9c0035fd6e1012d91e20301aa641440386400003424140038fdffff17c0035fd6e5c13c914a0180d2"
    "0608ca9ac7800a9be7c00091a7fc1f38e00306aa60ffffb5e6c13c91a714403827140038bf0006eba3ffff54c0035fd68503"
    "80d20624c59ac60c4092df2800f1c7c00091c65c0191c620879a26140038a51000f10affff54c0035fd64401805224140038"
    "220002cbe1012d91400080d2900080d2011000d4c0035fd6727861756469743a206e657874733d002072783d0020706f7070"
    "65643d0020616e6f6d616c6965733d00727861756469743a20414e4f4d414c5920285258206c6f61642077697468206e6f20"
    "4e4558542073696e6365207468652070726576696f7573205258292070636f66663d30780020706f707065643d0072786175"
    "6469743a20727823002070636f66663d307800000000"
)
# dbgpatch2.py ANUVADA_T1 [OUT]: KOSHA-RXDUP runtime audit for the v1.2.2 aarch64-macos socket runtime.
# Patches the translator source (tools/native-spike/t1/anuvada.t1 of Sassembly v1.2.2 = sansos e2c5903a); writes OUT
# (default: ANUVADA_T1 + ".audit"). Three edits, all Darwin-arm64 only (two-arm literals with an empty Linux arm, or
# a conditional on the Darwin target code 268), so every other translation is byte-identical:
#   1. NEXT store (rt_store_slow, after the value-must-be-0 check): count NEXTs, set "pending".
#   2. RX load slow path (diff 4 from 0x1000_0110): count RX loads, remember the guest pc offset and the octets popped
#      so far in a ring of 32, and list (first 16) every RX load with no NEXT since the previous RX load.
#   3. At the end of the socket report: stderr lines "rxaudit: ..." (counters, anomalies with pc + stream index, ring).
# The audit routines are audit.s (assembled by clang, bytes embedded below) placed after the last runtime section.
# Label numbers 2624..2626 are unused in v1.2.2 (checked: asserted below).
R = sys.argv[1]; OUT = sys.argv[2] if len(sys.argv) > 2 else R + ".audit"
K = "0123456789abcdefghijklmn"
D = "क ख ग घ ङ च छ ज झ ञ ट ठ ड ढ ण त थ द ध फ ब न प भ".split()
LT = {K[i]: D[i] for i in range(24)}
def hx(v, n): return "%0*x" % (n, v)
def tr(s): return "".join(LT[c] for c in s)
HN_LAB, HR_LAB, HD_LAB = 2624, 2625, 2626
def tok(t):
    f = t.split(":")
    if len(t) == 2: return t
    if f[0] == "L": return "g" + hx(int(f[1][2:]), 4)
    if f[0] == "N": return "l" + f[1] + hx(int(f[2][2:]), 4)
    if f[0] == "P": return "m" + f[1] + hx(int(f[2][2:]), 4)
    raise SystemExit("bad token " + t)
def enc(s): return "".join(tok(t) for t in s.split())
def arm_mac(b):        # two-arm literal: Linux arm empty, Darwin arm b (rec.awk: n + len(a) len(b) a b)
    assert len(b) <= 255
    return "n" + hx(0, 2) + hx(len(b), 2) + b
def bytes_of(h): return " ".join(h[i:i + 2] for i in range(0, len(h), 2))
HN = bytes_of(HN_HEX); HR = bytes_of(HR_HEX); HD = bytes_of(HD_HEX)
s = open(R, encoding="utf-8").read()
for n in (HN_LAB, HR_LAB, HD_LAB):
    assert tr("g" + hx(n, 4)) not in s and tr("m94000000" + hx(n, 4)) not in s, "label %d already used" % n
def once(a, b, what):
    global s
    assert s.count(a) == 1, "%s: anchor occurs %d times" % (what, s.count(a))
    s = s.replace(a, b, 1)
# 1. NEXT: after "L:ka1228 N:35000011:ka1204" (cbnz w17 -> halt), x16 is free, x15/x17 scratch
a = tr(enc("L:ka1228 N:35000011:ka1204"))
once(a, a + tr(arm_mac(enc("f0 03 1e aa P:94000000:ka%d fe 03 10 aa" % HN_LAB))), "NEXT")
# 2. RX load: "cmp x17,#4; b.ne ka1227" then "add x16,sp,#0xca8; ret": x17 free, keeps the caller's lr
a = tr(enc("N:54000001:ka1227 f0 a3 32 91"))
b = tr(enc("N:54000001:ka1227"))
once(a, b + tr(arm_mac(enc("f1 03 1e aa P:94000000:ka%d fe 03 11 aa" % HR_LAB))) + tr(enc("f0 a3 32 91")), "RX")
# 3. the call at the end of the report (last statement of the penultimate runtime section)
LIT = "        व्यर्थम् भवति अक्षरलेखः वर्णाष्टकम् %s इति ।\n"
a = "    प्रत्यागमनम् ० ।\nइति\n\nवृत्तिः बाहुकुहरधावनविंशखण्डः"
once(a, "    यदि लक्ष्ययन्त्रम् समम् २६८ आदि\n" + LIT % tr(enc("P:94000000:ka%d" % HD_LAB)) + "    इति\n" + a, "REPORT")
# 4. the routines, after the last statement of the final runtime section (it ends in an unconditional branch)
a = "    प्रत्यागमनम् ० ।\nइति\n\n> " if False else "    प्रत्यागमनम् ० ।\nइति\n\nवृत्तिः बाहुकुहरधावनलेखनम् आदाय"
body = "    यदि लक्ष्ययन्त्रम् समम् २६८ आदि\n"
for lab, by in ((HN_LAB, HN), (HR_LAB, HR), (HD_LAB, HD)):
    body += LIT % tr(enc("L:ka%d " % lab + by))
body += "    इति\n"
once(a, body + a, "ROUTINES")
open(OUT, "w", encoding="utf-8").write(s)
print("dbgpatch2: wrote", OUT, "(HN %d, HR %d, HD %d octets)" % (len(HN.split()), len(HR.split()), len(HD.split())))
