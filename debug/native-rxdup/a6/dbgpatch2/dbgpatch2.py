import sys
HN_HEX = (
    "ef4f4191f10144f931060091f10104f9310080d2f10904f9f15b41f9f19105f9f14346f9f19505f9c0035fd6"
)
HR_HEX = (
    "ef4f4191f00544f910060091f00504f910124092f011108bf1fd07f9f15b41f9119204f9f14346f9119604f9f10944f95102"
    "00b5f10144f9110200b4f10d44f931060091f10d04f93f2200f168010054310600d1f015118bf15b41f9111204f9f14346f9"
    "111604f9f19145f9111a04f9f10144f9111e04f9ff0904f9f1fd47f9c0035fd6"
)
HD_HEX = (
    "ef4f4191f09945f9b00a00b5300080d2f09905f9fef907f9430f001051000094e00144f956000094430f00104f000094e005"
    "44f952000094e30e00304b000094e04346f94e000094a30e005047000094e00d44f94a000094c311003043000094e09145f9"
    "54000094c31100703f000094e09545f9420000945a000094e90d44f93f2100f10a0180d229918a9a080080d21f0109eb0203"
    "0054830c005031000094eb15088b601144f943000094230e00302e000094eb15088b601544f930000094830e003029000094"
    "eb15088b601944f939000094030f003024000094eb15088b601d44f9260000943e00009408050091e8ffff17e90544f9287d"
    "00f12a0080d208818a9a1f0109eb88020054630b005014000094e00308aa19000094430b0070120000940b114092eb110b8b"
    "609144f921000094e30900300c0000940b114092eb110b8b609544f90d0000942500009408050091ecffff17fef947f9c003"
    "5fd6e1012d91e20301aa641440386400003424140038fdffff17c0035fd6e5c13c914a0180d20608ca9ac7800a9be7c00091"
    "a7fc1f38e00306aa60ffffb5e6c13c91a714403827140038bf0006eba3ffff54c0035fd6850380d20624c59ac60c4092df28"
    "00f1c7c00091c65c0191c620879a26140038a51000f10affff54c0035fd64401805224140038220002cbe1012d91400080d2"
    "900080d2011000d4c0035fd6727861756469743a206e657874733d002072783d0020706f707065643d0020616e6f6d616c69"
    "65733d00727861756469743a20414e4f4d414c5920285258206c6f61642077697468206e6f204e4558542073696e63652074"
    "68652070726576696f7573205258292070636f66663d30780020706f707065643d00727861756469743a2072782300207063"
    "6f66663d307800206c6173746e65787470636f66663d307800206c6173746e6578745f706f707065643d00206e657874733d"
    "00000000"
)
# dbgpatch2.py ANUVADA_T1 [OUT]: KOSHA-RXDUP runtime audit for the v1.2.2 aarch64-macos socket runtime.
# Patches the translator source (tools/native-spike/t1/anuvada.t1 of Sassembly v1.2.2 = sansos e2c5903a); writes OUT
# (default: ANUVADA_T1 + ".audit"). Three edits, all Darwin-arm64 only (two-arm literals with an empty Linux arm, or
# a conditional on the Darwin target code 268), so every other translation is byte-identical:
#   1. NEXT store (rt_store_slow, after the value-must-be-0 check): count NEXTs, set "pending".
#   2. RX load slow path (diff 4 from 0x1000_0110): count RX loads, remember the guest pc offset and the octets popped
#      so far in a ring of 32, and list (first 16) every RX load with no NEXT since the previous RX load.
#   3. stderr lines "rxaudit: ..." (counters, the guest pc of the last NEXT store, anomalies with pc + stream index + the pc of the
#      last NEXT store + the NEXT count, ring), printed ONCE at session end on whichever exit path comes first: the idle/refusal
#      report (as in round 5) and the normal exit (Finisher halt: the common report-then-exit tail, ka1398; round 5 printed
#      nothing there). A "dumped" flag makes the second call return at once.
#   4. (OPTIONAL, off unless the third argument is "x18fix") the six instruction words of the ADR-0082 TCP-window test in
#      rt_store_slow that use x18, Darwin's reserved platform register, moved to x15/x16 (sansos agent/a6-rxdup-h7 car A).
# The audit routines are audit.s (assembled by clang, bytes embedded below) placed after the last runtime section.
# Label numbers 2624..2626 are unused in v1.2.2 (checked: asserted below).
R = sys.argv[1]; OUT = sys.argv[2] if len(sys.argv) > 2 else R + ".audit"
X18FIX = len(sys.argv) > 3 and sys.argv[3] == "x18fix"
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
# 3b. the normal exit: the common report-then-exit tail ("L:ka1398 str x0; bl rt_sk_report; ldr x0; b rt_exit"); Darwin only
a = tr(enc("L:ka1398 e0 cf 06 f9 P:94000000:ka790"))
once(a, a + tr(arm_mac(enc("P:94000000:ka%d" % HD_LAB))), "NORMAL EXIT")
# 3c. optional: the x18 words (rt_store_slow TCP-window test, anuvada.t1 L20583-20593 of v1.2.2), Darwin and Linux alike
if X18FIX:
    D2 = "०१२३४५६७८९"
    def dv(n): return "".join(D2[int(c)] for c in str(n))
    for o, n, note in ((3406758418, 3406758415, "sub x15,x16,x15"), (4043350623, 4043350527, "cmp x15,#0x28"),
                       (4064283231, 4064283135, "tst x15,#7"), (3036676114, 3036676111, "cbnz x15"),
                       (3406758450, 3406758448, "sub x16,x17,x15"), (3943629407, 3943629343, "cmp x16,x15")):
        sfx = " ऽ २६०२ समाप्तम्" if o == 3036676114 else " ।"   # cbnz's word is the base of a patched branch: anchor on its label
        once(" " + dv(o) + sfx, " " + dv(n) + sfx, "X18 " + note)
# 4. the routines, after the last statement of the final runtime section (it ends in an unconditional branch)
a = "    प्रत्यागमनम् ० ।\nइति\n\n> " if False else "    प्रत्यागमनम् ० ।\nइति\n\nवृत्तिः बाहुकुहरधावनलेखनम् आदाय"
body = "    यदि लक्ष्ययन्त्रम् समम् २६८ आदि\n"
for lab, by in ((HN_LAB, HN), (HR_LAB, HR), (HD_LAB, HD)):
    body += LIT % tr(enc("L:ka%d " % lab + by))
body += "    इति\n"
once(a, body + a, "ROUTINES")
open(OUT, "w", encoding="utf-8").write(s)
print("dbgpatch2: wrote", OUT, "(HN %d, HR %d, HD %d octets)" % (len(HN.split()), len(HR.split()), len(HD.split())))
