import sys, bisect
# kdump.py LOG PAGES OFFSET: find the k message with that page-list prefix, show its words from OFFSET-20 and record bounds
def word(b,i):
    n=b[i]; i+=1; return (int.from_bytes(b[i:i+n],"big") if n else 0), i+n
stream=b""; recs=[]
for line in open(sys.argv[1]):
    line=line.strip()
    if line.startswith("s=") and line!="s=end": recs.append(len(stream)); stream+=bytes.fromhex(line[2:])
want=[int(x) for x in sys.argv[2].split(",")]; off=int(sys.argv[3])
i=0; first=2
while i<len(stream):
    if first: i+=int.from_bytes(stream[i:i+4],"big"); first-=1; continue
    t=stream[i:i+1]; ln=int.from_bytes(stream[i+1:i+5],"big"); end=i+1+ln
    if t==b"k":
        body=i+5; j=body; pages,j=word(stream,j); pl=[]
        for _ in range(pages):
            p,j=word(stream,j); n,j=word(stream,j); pl.append(p)
            for _ in range(6*n): _,j=word(stream,j)
            _,j=word(stream,j)
        if pl[:len(want)]==want:
            print("k at", i, "len", ln, "pages", pl)
            r=bisect.bisect_right(recs,body+off)-1
            print("record of offset", off, ":", recs[r], "..", recs[r+1] if r+1<len(recs) else len(stream), " message", i, "..", end)
            for k in range(off-12, off+12):
                print(k, "%02x %d" % (stream[body+k], stream[body+k]), "<-- offset" if k==off else "")
            # words from page start
            j=body; pages,j=word(stream,j)
            ws=[]
            while j < end:
                s=j; v,j=word(stream,j); ws.append((s-body,v))
            print([w for w in ws if off-30<=w[0]<=off+30])
    i=end
