#!/usr/bin/env python3
"""Build the KoshaDB documentation site (https://paramtatv.github.io/kosha/) from the repository's Markdown.

Usage: build.py <kosha checkout> <output dir> <paramtatv site css> <theme.js>
Markdown is rendered by GitHub's own renderer (`gh api /markdown`, GFM, context paramtatv/kosha), so the pages
read exactly as they do on github.com. Links between docs become links between pages; files that are not pages
(LICENSE, CHANGELOG, examples) link to GitHub. Mermaid diagrams are drawn in the browser.
"""
import html, json, os, re, shutil, subprocess, sys

SRC, OUT, SITE_CSS, THEME_JS = sys.argv[1:5]
GH = "https://github.com/paramtatv/kosha"

PAGES = [  # (source, output, title, section)
    ("README.md", "index.html", "KoshaDB", "home"),
    ("docs/README.md", "docs/index.html", "Guides", "guides"),
    ("docs/ai-and-agents.md", "docs/ai-and-agents.html", "AI apps and agents", "guides"),
    ("docs/fastmemory.md", "docs/fastmemory.html", "FastMemory graphs in KoshaDB", "guides"),
    ("docs/security-ops.md", "docs/security-ops.html", "Security Ops", "guides"),
    ("docs/db-ops.md", "docs/db-ops.html", "DB Ops", "guides"),
    ("docs/disaster-recovery.md", "docs/disaster-recovery.html", "Disaster recovery", "guides"),
    ("docs/reference.md", "docs/reference.html", "Full reference", "reference"),
    ("BENCHMARKS.md", "benchmarks.html", "Benchmarks", "benchmarks"),
]
PAGE_OF = {src: out for src, out, _, _ in PAGES}


def render(md):
    p = subprocess.run(["gh", "api", "-X", "POST", "/markdown", "--input", "-"],
                       input=json.dumps({"text": md, "mode": "gfm", "context": "paramtatv/kosha"}),
                       capture_output=True, text=True, check=True)
    return p.stdout


def slug(text):
    t = re.sub(r"<[^>]+>", "", html.unescape(text)).strip().lower()
    t = re.sub(r"[^\w\- ]", "", t)  # GitHub keeps letters (incl. Devanagari), digits, _ and -
    return t.replace(" ", "-")


def fix_headings(body):
    seen = {}
    def rep(m):
        tag, attrs, inner = m.group(1), m.group(2), m.group(3)
        s = slug(inner) or "section"
        n = seen.get(s, 0); seen[s] = n + 1
        sid = s if n == 0 else f"{s}-{n}"
        return f'<{tag} id="{sid}"{attrs}><a class="hanchor" href="#{sid}" aria-hidden="true">#</a>{inner}</{tag}>'
    return re.sub(r"<(h[1-4])([^>]*)>(.*?)</\1>", rep, body, flags=re.S)


def fix_mermaid(body):
    def rep(m):
        pre = re.search(r'<pre lang="mermaid"[^>]*>(.*?)</pre>', m.group(0), re.S)
        return f'<pre class="mermaid">{pre.group(1)}</pre>' if pre else m.group(0)
    return re.sub(r'<section class="js-render-needs-enrichment.*?</section>', rep, body, flags=re.S)


def fix_links(body, src):
    base = os.path.dirname(src)          # "" or "docs"
    out_dir = os.path.dirname(PAGE_OF[src])
    def resolve(url):
        if re.match(r"^(https?:|mailto:|#)", url) or not url:
            return url
        path, _, frag = url.partition("#")
        target = os.path.normpath(os.path.join(base, path)) if path else src
        if target in PAGE_OF:
            new = os.path.relpath(PAGE_OF[target], out_dir or ".")
        elif target.startswith("assets/"):
            new = os.path.relpath(target, out_dir or ".")
        elif os.path.isdir(os.path.join(SRC, target)):
            new = f"{GH}/tree/main/{target}"
        else:
            new = f"{GH}/blob/main/{target}"
        return new + ("#" + frag if frag else "")
    body = re.sub(r'(href|src)="([^"]*)"', lambda m: f'{m.group(1)}="{resolve(html.unescape(m.group(2)))}"', body)
    return body


NAV = [("home", "index.html", "Overview"), ("guides", "docs/index.html", "Guides"), ("benchmarks", "benchmarks.html", "Benchmarks"),
       ("reference", "docs/reference.html", "Reference")]


def page(title, section, body, out):
    up = os.path.relpath(".", os.path.dirname(out) or ".")
    up = "" if up == "." else up + "/"
    nav = "".join(f'<a class="docnav__a{" is-on" if k == section else ""}" href="{up}{h}">{t}</a>' for k, h, t in NAV)
    mermaid = ('<script type="module">import mermaid from "https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.esm.min.mjs";'
               'mermaid.initialize({startOnLoad:true, theme: document.documentElement.dataset.theme==="dark"?"dark":"neutral"});</script>'
               if 'class="mermaid"' in body else "")
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)} · KoshaDB</title>
<meta name="description" content="KoshaDB: tables, vectors, a property graph and UTF-8 text in one engine written in Sassembly, over the PostgreSQL wire protocol.">
<link rel="preconnect" href="https://fonts.googleapis.com"><link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Spectral:ital,wght@0,300;0,400;0,600;0,700;1,400&family=Tiro+Devanagari+Sanskrit&family=IBM+Plex+Mono:wght@400;500;600&display=swap">
<link rel="stylesheet" href="{up}assets/site.css">
<link rel="stylesheet" href="{up}assets/docs.css">
<script src="{up}assets/theme.js"></script>
{mermaid}
</head>
<body>
<header class="masthead">
  <div class="wrap masthead__in">
    <a class="brand" href="{up}index.html"><span class="brand__deva">कोषDB</span><span class="brand__latin">KoshaDB</span></a>
    <span class="mark" aria-hidden="true">॥</span>
    <nav class="docnav">{nav}</nav>
    <span class="foot__spacer"></span>
    <button class="themetoggle" type="button" aria-pressed="false" aria-label="Switch to dark theme">
      <svg class="i-moon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/></svg>
      <svg class="i-sun" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>
    </button>
    <a class="btn btn--sm" href="{GH}" rel="noopener">GitHub</a>
  </div>
</header>
<main class="wrap md">
{body}
</main>
<footer class="foot">
  <div class="wrap foot__in">
    <span class="foot__deva">कोषDB</span>
    <span class="foot__spacer">Part of <a href="https://paramtatv.github.io/">Paramtatv</a> · written in <a href="https://paramtatv.github.io/sassembly/">Sassembly</a> · MIT licence</span>
    <a href="{GH}" rel="noopener">GitHub</a>
    <a href="https://discord.gg/XvYvXR8HAh" rel="noopener">Study group</a>
  </div>
</footer>
</body>
</html>
"""


def main():
    os.makedirs(os.path.join(OUT, "assets", "readme"), exist_ok=True)
    os.makedirs(os.path.join(OUT, "docs"), exist_ok=True)
    shutil.copy(SITE_CSS, os.path.join(OUT, "assets", "site.css"))
    shutil.copy(THEME_JS, os.path.join(OUT, "assets", "theme.js"))
    shutil.copy(os.path.join(os.path.dirname(os.path.abspath(__file__)), "docs.css"), os.path.join(OUT, "assets", "docs.css"))
    for f in os.listdir(os.path.join(SRC, "assets", "readme")):
        shutil.copy(os.path.join(SRC, "assets", "readme", f), os.path.join(OUT, "assets", "readme", f))
    for src, out, title, section in PAGES:
        body = render(open(os.path.join(SRC, src), encoding="utf-8").read())
        body = fix_links(fix_mermaid(fix_headings(body)), src)
        open(os.path.join(OUT, out), "w", encoding="utf-8").write(page(title, section, body, out))
        print(out, len(body))
    open(os.path.join(OUT, ".nojekyll"), "w").close()


if __name__ == "__main__":
    main()
