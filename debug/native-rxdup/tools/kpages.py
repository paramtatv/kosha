import sys
# Print each k message's page list with body offsets; with a 2nd arg (page list prefix) dump the matching message.
def word(b, i):
    n = b[i]; i += 1
    return (int.from_bytes(b[i:i+n], "big") if n else 0), i + n
stream = b""; recs=[]
for line in open(sys.argv[1]):
    line=line.strip()
    if line.startswith("s=") and line!="s=end":
        recs.append(len(stream)); stream += bytes.fromhex(line[2:])
i=0; first=2; want=[int(x) for x in sys.argv[2].split(",")]
while i < len(stream):
    if first:
        i += int.from_bytes(stream[i:i+4],"big"); first-=1; continue
    t=stream[i:i+1]; ln=int.from_bytes(stream[i+1:i+5],"big"); end=i+1+ln
    if t==b"k":
        body=i+5; j=body; pages,j=word(stream,j); pl=[]
        for _ in range(pages):
            off=j-body; p,j=word(stream,j); n,j=word(stream,j); pl.append((off,p,n))
            for _ in range(6*n): _,j=word(stream,j)
            _,j=word(stream,j)
        if [p for _,p,_ in pl][:len(want)]==want:
            print("k at stream", i, "len", ln, "pages", pages, pl)
            import bisect
            r=bisect.bisect_right(recs, body+178)-1
            print("offset 178 is stream", body+178, "record", r, "record starts", recs[r], "next", recs[r+1] if r+1<len(recs) else None)
            print("message records:", [ (k,recs[k]) for k in range(len(recs)) if i<=recs[k]<end])
            print("octets 160..200:", stream[body+160:body+200].hex(" "))
    i=end
