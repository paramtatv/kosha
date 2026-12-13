import sys
# ksim.py LOG MSGSTART FIRSTBAD: duplicate one octet at each position of the k message body; report positions whose parse first hits a length > 8 equal to FIRSTBAD
stream=b""
for line in open(sys.argv[1]):
    line=line.strip()
    if line.startswith("s=") and line!="s=end": stream+=bytes.fromhex(line[2:])
st=int(sys.argv[2]); bad=int(sys.argv[3]); body=st+5; tail=stream[body:body+400]
def parse(b):
    i=0
    def w():
        nonlocal i
        n=b[i]; i+=1
        if n>8: return None,n
        v=int.from_bytes(b[i:i+n],"big"); i+=n; return v,n
    v,n=w(); pages=v
    if v is None: return n
    for _ in range(pages):
        for _ in range(2):
            v,n=w()
            if v is None: return n
        cnt=v
        for _ in range(6*cnt+1):
            v,n=w()
            if v is None: return n
    return "ok"
for d in range(0,200):
    b=tail[:d+1]+tail[d:d+1]+tail[d+1:]
    r=parse(b)
    if r==bad: print("dup at offset", d, "octet %02x" % tail[d])
