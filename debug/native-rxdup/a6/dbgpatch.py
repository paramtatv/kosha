import sys, re
# dbgpatch.py REPO: KOSHA-RXDUP debug instrumentation (scratch only, never committed).
# Every octet handed to a reader is counted by source (1 = socket RX after NEXT, 2 = kept buffer) and kept
# in a 16-entry ring (value + 1000*source). 'K' line at each 'k' message start, 'D' line (+ ring) at a word
# length > 8. Front end: each server's stdout to session.N.out.
R = sys.argv[1]
RX = "अष्टकॱउपकरणचतुरष्टकाहारः २६८४३५७३२"

def site(lines, qual):
    out = []; n = 0
    for ln in lines:
        out.append(ln)
        if RX in ln:
            m = re.match(r"^(\s*)(?:चरः )?(\S+) ", ln)
            ind, var = m.group(1), m.group(2)
            out.append("%sयदि %s न्यूनम् २५६ आदि\n" % (ind, var))
            out.append("%s    चरः दबफ ॱॱ न६४ भवति %sदबवृद्धिः आरभ्य %s ऽ १ समाप्तम् ।\n" % (ind, qual, var))
            out.append("%sइति\n" % ind)
            n += 1
    return out, n

# security.t1
p = R + "/src/security.t1"; L = open(p, encoding="utf-8").readlines()
L, n1 = site(L, "")
s = "".join(L)
anchor = "चरः स्थिरस्था ॱॱ न६४ भवति ० ।\n"
assert s.count(anchor) == 1
s = s.replace(anchor, anchor + """
सार्वजनिक चरः दबगणः ॱॱ न६४ भवति ० ।
सार्वजनिक चरः दबस्थि ॱॱ न६४ भवति ० ।
चरः दबसर्वम् ॱॱ न६४ भवति ० ।
चरः दबवलय ॱॱ अङ्कः अन्तः न६४ भवति ० ।

सार्वजनिक वृत्तिः दबवृद्धिः आदाय मम ॱॱ न६४ ऽ गग ॱॱ न६४ ददाति न६४ आदि
    यदि गग समम् १ आदि
        दबगणः भवति दबगणः योगः १ ।
    इति अन्यथा आदि
        दबस्थि भवति दबस्थि योगः १ ।
    इति
    चरः सस ॱॱ न६४ भवति गग गुणनम् १००० ।
    सस भवति सस योगः मम ।
    चरः स्थन ॱॱ न६४ भवति दबसर्वम् शेषः १६ ।
    दबवलय अङ्कः स्थन अन्तः भवति सस ।
    दबसर्वम् भवति दबसर्वम् योगः १ ।
    प्रत्यागमनम् १ ।
इति

सार्वजनिक वृत्तिः दबवलयमुद्रणम् ददाति न६४ आदि
    चरः अव ॱॱ न६४ भवति ० ।
    चरः आर ॱॱ न६४ भवति ० ।
    यदि दबसर्वम् अधिकम् १६ आदि
        आर भवति दबसर्वम् वियोगः १६ ।
    इति
    यावत् आर न्यूनम् दबसर्वम् आदि
        चरः स्थन ॱॱ न६४ भवति आर शेषः १६ ।
        चरः मू ॱॱ न६४ भवति दबवलय अङ्कः स्थन अन्तः ।
        अव भवति अष्टकॱमुद्रणम् ३२ ।
        अव भवति सङ्ख्यामुद्रणम् मू ।
        आर भवति आर योगः १ ।
    इति
    प्रत्यागमनम् ० ।
इति
""", 1)
a2 = "        चरः व ॱॱ न६४ भवति स्थिरसंग्रहः अङ्कः स्थिरस्था अन्तः ।\n"
assert s.count(a2) == 1
s = s.replace(a2, a2 + "        चरः दबफ ॱॱ न६४ भवति दबवृद्धिः आरभ्य व ऽ २ समाप्तम् ।\n", 1)
open(p, "w", encoding="utf-8").write(s)

# pgwire.t1
p = R + "/src/pgwire.t1"; L = open(p, encoding="utf-8").readlines()
L, n2 = site(L, "सुरक्षाॱ")
s = "".join(L)
a3 = "वृत्तिः अष्टग्रहणम् ददाति न६४ आदि\n"
assert s.count(a3) == 1
s = s.replace(a3, """वृत्तिः दबमुद्रणम् आदाय चिह्न ॱॱ न६४ ऽ मान ॱॱ न६४ ददाति न६४ आदि
    चरः अव ॱॱ न६४ भवति अष्टकॱमुद्रणम् चिह्न ।
    अव भवति अष्टकॱमुद्रणम् ३२ ।
    अव भवति सङ्ख्यामुद्रणम् सुरक्षाॱदबगणः ।
    अव भवति अष्टकॱमुद्रणम् ३२ ।
    अव भवति सङ्ख्यामुद्रणम् सुरक्षाॱदबस्थि ।
    अव भवति अष्टकॱमुद्रणम् ३२ ।
    अव भवति सङ्ख्यामुद्रणम् सुरक्षाॱस्थिरदै ।
    अव भवति अष्टकॱमुद्रणम् ३२ ।
    अव भवति सङ्ख्यामुद्रणम् मान ।
    यदि चिह्न असमम् ७५ आदि
        अव भवति अष्टकॱमुद्रणम् ५८ ।
        अव भवति सुरक्षाॱदबवलयमुद्रणम् ।
    इति
    अव भवति अष्टकॱमुद्रणम् १० ।
    प्रत्यागमनम् ० ।
इति

""" + a3 + "", 1)
a4 = a3 + "    चरः न ॱॱ न६४ भवति एकग्रहणम् ।\n    यदि न अधिकम् ८ आदि\n"
assert s.count(a4) == 1
s = s.replace(a4, a4 + "        चरः दबअ ॱॱ न६४ भवति दबमुद्रणम् आरभ्य ६८ ऽ न समाप्तम् ।\n", 1)
a5 = "वृत्तिः परिवर्तनग्रहणम् ददाति न६४ आदि\n"
assert s.count(a5) == 1
s = s.replace(a5, a5 + "    चरः दबअ ॱॱ न६४ भवति दबमुद्रणम् आरभ्य ७५ ऽ ० समाप्तम् ।\n", 1)
open(p, "w", encoding="utf-8").write(s)

# front end: keep each server's stdout
p = R + "/scripts/kosha-front"; s = open(p, encoding="utf-8").read()
a6 = "proc = subprocess.Popen(command, env=env, stdout=subprocess.DEVNULL, stderr=errors,"
assert s.count(a6) == 1
s = s.replace(a6, "proc = subprocess.Popen(command, env=env, stdout=(open(os.path.join(self.args.session_log_dir, "
              "\"session.%d.out\" % serial), \"wb\") if self.args.session_log_dir else subprocess.DEVNULL), stderr=errors,", 1)
open(p, "w", encoding="utf-8").write(s)
print("patched: security RX sites", n1, "pgwire RX sites", n2)
