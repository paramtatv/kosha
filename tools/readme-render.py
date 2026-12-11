"""Render the README and docs illustrations (assets/readme/*.png) with headless Chrome.
Figures are KoshaDB v0.9.10 (BENCHMARKS.md, measured 2026-12-11, Apple M5 Max, median of 3 runs).
Run: python3 tools/readme-render.py <kosha checkout>   (needs Google Chrome; fonts from Sassembly's thumbnails set or system fallbacks)."""
import html, os, subprocess, sys

# Moved from kosha main (tools/readme/render.py) to the gh-pages branch, so the main branch carries no Python.
# Usage: python3 tools/readme-render.py <kosha checkout on main>   (writes <checkout>/assets/readme/*.png)
ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else sys.exit("usage: readme-render.py <kosha checkout>")
OUT = os.path.join(ROOT, "assets", "readme")
CHROME = os.environ.get("CHROME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
FONTS = os.environ.get("KOSHA_FONTS", "/Users/Prabhat.KS/SassemblyDemos/thumbnails/assets/fonts/")
e = html.escape

BASE = f"""@font-face{{font-family:Sp;font-weight:800;src:url(file://{FONTS}Spectral-ExtraBold.ttf)}}
@font-face{{font-family:Sp;font-weight:500;src:url(file://{FONTS}Spectral-Medium.ttf)}}
@font-face{{font-family:Ti;src:url(file://{FONTS}TiroDevanagariSanskrit-Regular.ttf)}}
*{{margin:0;box-sizing:border-box}}
body{{overflow:hidden;position:relative;background:radial-gradient(ellipse 80% 75% at 50% 40%,#211c16 0%,#0e0c0a 75%);color:#f4efe6;font-family:-apple-system,'Helvetica Neue',Ti,sans-serif}}
.k{{position:absolute;width:40px;height:40px;border:0 solid #5a5248}}
.k1{{left:24px;top:24px;border-left-width:3px;border-top-width:3px}}.k2{{right:24px;top:24px;border-right-width:3px;border-top-width:3px}}
.k3{{left:24px;bottom:24px;border-left-width:3px;border-bottom-width:3px}}.k4{{right:24px;bottom:24px;border-right-width:3px;border-bottom-width:3px}}
.mono{{font-family:Menlo,'JetBrains Mono',monospace}}
.kick{{font:600 24px Menlo,monospace;letter-spacing:6px;color:#ff6a3d}}
.h{{font:800 76px Sp,Ti,serif;line-height:1.05}}.h i{{color:#ff6a3d}}
.sub{{font:500 34px Sp,Ti,serif;color:#cfc6b8;line-height:1.35}}
.chip{{display:inline-block;border:2px solid #5a5248;border-radius:40px;padding:10px 24px;font:600 24px Menlo,monospace;color:#e8dfd0;margin:0 12px 12px 0;background:rgba(14,12,10,.6)}}
.chip b{{color:#ff6a3d;font-weight:600}}
.tile{{border:2px solid #3f3931;border-radius:22px;background:rgba(20,18,15,.85);padding:30px 32px}}
.tile .n{{font:600 22px Menlo,monospace;color:#ff6a3d;letter-spacing:3px}}
.tile .t{{font:800 40px Sp,Ti,serif;margin:10px 0 10px}}
.tile .d{{font:500 26px -apple-system,Ti,sans-serif;color:#cfc6b8;line-height:1.35}}
.tile code{{font:22px Menlo,monospace;color:#ffb08f}}
.box{{border:3px solid #5a5248;border-radius:16px;padding:18px 22px;text-align:center;background:rgba(20,18,15,.9);font:600 28px -apple-system,Ti,sans-serif}}
.box small{{display:block;font:400 21px Menlo,monospace;color:#a39a8b;margin-top:6px}}
.box.o{{border-color:#ff6a3d}}.box.g{{border-color:#5fb98a}}.box.b{{border-color:#6c9cf0}}.box.y{{border-color:#e0b43a}}
.ar{{font:700 44px sans-serif;color:#8c8475;text-align:center}}
.dev{{font-family:Ti}}
"""
CORNERS = '<div class="k k1"></div><div class="k k2"></div><div class="k k3"></div><div class="k k4"></div>'


def shot(name, w, h, body, css=""):
    p = os.path.join(OUT, f"_{name}.html")
    open(p, "w").write(f'<!doctype html><meta charset="utf-8"><style>{BASE}body{{width:{w}px;height:{h}px}}{css}</style>{CORNERS}{body}')
    png = os.path.join(OUT, f"{name}.png")
    subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", f"--window-size={w},{h}",
                    "--virtual-time-budget=2000", f"--screenshot={png}", "file://" + p], capture_output=True, timeout=90)
    os.remove(p)
    print(png)


def hero():
    body = """<div style="position:absolute;left:90px;top:96px;width:1000px">
<div class="kick">KOSHADB v0.9.10 · WRITTEN IN SANSKRIT SASSEMBLY</div>
<div class="h" style="font-size:104px;margin-top:18px"><span class="dev">कोष</span>DB <span style="color:#ff6a3d">॥</span></div>
<div class="sub" style="margin-top:18px">One engine for <b style="color:#f4efe6">SQL</b>, <b style="color:#f4efe6">vectors</b>, a <b style="color:#f4efe6">property graph</b> and <b style="color:#f4efe6">GraphRAG</b>,<br>with one commit journal and the PostgreSQL wire protocol.</div>
<div style="margin-top:34px"><span class="chip"><b>136×</b> graph compute</span><span class="chip"><b>3.20×</b> vector compute</span><span class="chip"><b>~5.3 MB</b> RAM</span><span class="chip"><b>547 KB</b> CLI image</span><span class="chip">psql 17.12 compatible</span></div>
</div>
<div style="position:absolute;right:90px;top:120px;width:380px" class="mono">
<div class="tile" style="padding:26px"><div class="n">ONE SQL CALL</div>
<div style="font:24px Menlo,monospace;line-height:1.6;margin-top:12px;color:#e8dfd0"><span style="color:#ff8a5c">SELECT</span> * <span style="color:#ff8a5c">FROM</span><br>graphrag('[10,20,30,40]',<br>&nbsp;&nbsp;1, 2);<br><br>101 · <span class="dev">पाणिनिः</span><br>102 · <span class="dev">अष्टाध्यायी</span><br>103 · <span class="dev">आर्यभटः</span></div></div></div>
<div class="mono" style="position:absolute;left:90px;bottom:52px;font-size:20px;color:#8c8475;letter-spacing:2px">vs PostgreSQL 17.12 on the same host · Apple M5 Max · median of 3 runs · BENCHMARKS.md</div>"""
    shot("hero", 1600, 620, body)


def features():
    T = [("01", "One commit for every store", "Rows, vectors, graph edges and text go through one journal, <span class='dev'>कोषदैनिकी</span>."),
         ("02", "Speaks PostgreSQL", "Wire protocol v3. Your <code>psql</code> and Postgres drivers work as they are."),
         ("03", "GraphRAG in one call", "Vector seed, graph walk and text context: <code>graphrag(q, k, hops)</code>."),
         ("04", "Refuse, don't guess", "CRC-32C on every page. Damage stops with <code>FATAL XX001</code>."),
         ("05", "Security built in", "SCRAM, Ed25519 keys, TLS 1.3, ChaCha20 at rest. No OpenSSL in the engine."),
         ("06", "Replay any session", "Record live, replay offline bit-exact: same steps, same SHA-256.")]
    tiles = "".join(f'<div class="tile"><div class="n">{n}</div><div class="t">{t}</div><div class="d">{d}</div></div>' for n, t, d in T)
    body = f'<div style="position:absolute;left:70px;top:60px" class="kick">WHY KOSHADB</div><div style="position:absolute;left:70px;right:70px;top:110px;display:grid;grid-template-columns:repeat(3,1fr);gap:26px">{tiles}</div>'
    shot("features", 1600, 760, body)


def architecture():
    body = """<div style="position:absolute;left:70px;top:56px" class="kick">ARCHITECTURE · ONE PROCESS</div>
<div style="position:absolute;left:70px;right:70px;top:110px;display:flex;flex-direction:column;gap:18px">
<div style="display:flex;gap:22px;justify-content:center"><div class="box b" style="width:330px">psql 17.12<small>simple + extended query</small></div><div class="box b" style="width:330px">Postgres drivers<small>$1..$16 parameters</small></div><div class="box b" style="width:330px">Pravaha HTTP<small>zero-copy bridge</small></div></div>
<div class="ar">↓</div>
<div class="box o">pgwire v3 server · SCRAM-SHA-256 · Ed25519 .pem keys · TLS 1.3 · ring-fence · tenant RLS<small>src/pgwire.t1 · src/tls13.t1 · src/auth_catalog.t1</small></div>
<div class="ar">↓</div>
<div class="box">Engine core · MVCC snapshot isolation · row locks + wait-for-graph deadlock detector · 3-pass ARIES recovery<small>src/kosha.t1 · src/locks.t1 · src/btree.t1</small></div>
<div class="ar">↓</div>
<div style="display:flex;gap:18px;justify-content:center"><div class="box b" style="flex:1">Tables<small>8 PG types · JSONB</small></div><div class="box o" style="flex:1">Vectors<small>&lt;-&gt; &lt;=&gt; &lt;#&gt; · IVFFlat</small></div><div class="box g" style="flex:1">Graph<small>CSR · BFS · Dijkstra · PageRank</small></div><div class="box y" style="flex:1">Text<small>UTF-8 Devanagari</small></div></div>
<div class="ar">↓</div>
<div class="box g">One commit journal <span class="dev">कोषदैनिकी</span> · CRC-32C on every page · ChaCha20 at rest · hash-chained audit<small>src/security.t1 · src/crc32c.t1</small></div>
</div>"""
    shot("architecture", 1600, 1160, body)


def graphrag():
    body = """<div style="position:absolute;left:70px;top:56px" class="kick">HYBRID GRAPHRAG · ONE QUERY</div>
<div style="position:absolute;left:70px;right:70px;top:120px;display:flex;align-items:center;gap:20px">
<div class="box b" style="flex:1">Question<small>embedding q</small></div><div class="ar">→</div>
<div class="box o" style="flex:1.2">Vector seed<small>ORDER BY emb &lt;=&gt; q</small><div class="dev" style="font-size:30px;margin-top:8px">101 · पाणिनिः</div></div><div class="ar">→</div>
<div class="box g" style="flex:1.4">Graph walk, 2 hops<small>CSR adjacency · BFS</small><div class="dev" style="font-size:30px;margin-top:8px">102 · अष्टाध्यायी<br>103 · आर्यभटः</div></div><div class="ar">→</div>
<div class="box y" style="flex:1">Context<small>to the LLM</small></div></div>
<div class="mono" style="position:absolute;left:70px;bottom:60px;font-size:28px;color:#e8dfd0"><span style="color:#ff8a5c">SELECT</span> * <span style="color:#ff8a5c">FROM</span> graphrag('[10, 20, 30, 40]', 1, 2);</div>"""
    shot("graphrag", 1600, 520, body)


def benchmarks():
    R = [("Graph · 500V/2,000E compute", 25.0, 3396.0, "25 ms", "3,396 ms", "136×"),
         ("Vector · 500×16d compute", 19.0, 60.75, "19 ms", "60.75 ms", "3.20×"),
         ("Mixed OLTP+OLAP · Q6", 9.0, 29.0, "9 ms", "29 ms", "3.22×"),
         ("OLTP workload A", 11.5, 27.5, "11.5 ms", "27.5 ms", "2.39×"),
         ("Analytical SQL Q1–Q5 (end to end)", 18.0, 41.0, "18 ms", "41 ms", "2.28×"),
         ("Peak RAM", 5.31, 61.81, "5.31 MB", "61.81 MB", "11.6×")]
    rows = ""
    for name, k, p, ks, ps, f in R:
        m = max(k, p); kw = max(6, 680 * k / m); pw = max(6, 680 * p / m)
        rows += (f'<div style="display:flex;align-items:center;margin:16px 0"><div style="width:440px;font:600 26px -apple-system,sans-serif">{e(name)}</div>'
                 f'<div style="flex:1"><div style="display:flex;align-items:center;gap:14px"><div style="height:26px;width:{kw:.0f}px;background:#ff6a3d;border-radius:6px;box-shadow:0 0 14px rgba(255,106,61,.5)"></div><span class="mono" style="font-size:22px;white-space:nowrap">{ks}</span></div>'
                 f'<div style="display:flex;align-items:center;gap:14px;margin-top:6px"><div style="height:26px;width:{pw:.0f}px;background:#8c8475;border-radius:6px"></div><span class="mono" style="font-size:22px;color:#a39a8b;white-space:nowrap">{ps}</span></div></div>'
                 f'<div style="width:150px;text-align:right;font:800 44px Sp,serif;color:#ff6a3d">{f}</div></div>')
    body = (f'<div style="position:absolute;left:70px;top:56px" class="kick">KOSHADB v0.9.10 <span style="color:#a39a8b">vs</span> POSTGRESQL 17.12</div>'
            f'<div style="position:absolute;left:70px;right:70px;top:100px">{rows}</div>'
            '<div class="mono" style="position:absolute;left:70px;bottom:56px;font-size:20px;color:#8c8475">orange = KoshaDB · grey = PostgreSQL 17.12 · same host (Apple M5 Max) · median of 3 runs · identical results · details and caveats in BENCHMARKS.md</div>')
    shot("benchmarks", 1600, 900, body)


def banner(name, kick, title, sub, glyph):
    body = (f'<div style="position:absolute;left:90px;top:84px;width:1100px"><div class="kick">{e(kick)}</div><div class="h" style="margin-top:14px">{title}</div>'
            f'<div class="sub" style="margin-top:14px">{e(sub)}</div></div>'
            f'<div style="position:absolute;right:110px;top:70px;font:800 220px Sp,serif;color:#ff6a3d;text-shadow:0 0 40px rgba(255,106,61,.35)">{glyph}</div>')
    shot(name, 1600, 400, body)


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    hero(); features(); architecture(); graphrag(); benchmarks()
    banner("banner-ai", "DOCS · AI & AGENTS", "AI apps and agent <i>memory</i>", "Vectors, graphs, GraphRAG, consistent state and replayable runs.", "≈")
    banner("banner-security", "DOCS · SECURITY OPS", "Security, <i>built in</i>", "SCRAM, Ed25519 keys, TLS 1.3, ChaCha20 at rest, RLS, ring-fence, audit.", "⚿")
    banner("banner-dbops", "DOCS · DB OPS", "Running KoshaDB <i>day to day</i>", "Sessions, locks, MVCC, checkpoints, table checks, benchmarks.", "⋈")
    banner("banner-dr", "DOCS · DISASTER RECOVERY", "Survive the <i>bad day</i>", "One journal, CRC-32C, crash sweeps, anchors, Raft failover and PITR.", "↺")
    banner("banner-fastmemory", "DOCS · FASTMEMORY", "FastMemory graphs in <i>KoshaDB</i>", "Typo-tolerant recall, then SQL and Cypher structure in one engine.", "⌘")
