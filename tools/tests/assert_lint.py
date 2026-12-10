#!/usr/bin/env python3
"""Find or rewrite test assertions that `set -e` does not act on (KoshaDB v0.9.8).

  [ a ] && [ b ]        a false first test does not stop the script (only the LAST command of an && list does)
  ! grep -q x file      a command negated with ! never stops the script

Each part of an && chain becomes a statement of its own; a negated part becomes `if part; then false; fi`.
Only whole-line assertions are touched (lines that start with a test, a grep, cmp, ls or !), never the
conditions of if/while, never chains with || or ;, never lines that continue or are continued with a
backslash, never a chain whose last part is not a test (`[ -n "$X" ] && kill "$X"` is a guarded command).

Usage: assert_lint.py [--check] FILE...
  without --check the files are rewritten in place;
  with --check nothing is written, every such line is printed and the exit status is 1 when there is one
  (tests/groups/lint.sh runs this over the whole suite).
"""
import re
import sys

START = re.compile(r"^(\[ |! |grep |cmp |tde_hex_in |ls )")
TEST = re.compile(r"^(! )?(\[ |grep |cmp |tde_hex_in |ls |echo .*\| *grep |python3 |pgrep |strings |YANTRA_)")


def scan(text):
    """Split `text` at top-level ` && `; also return a trailing comment and whether the line holds anything
    that makes it something else than a plain && chain (a top-level || or ;, an open quote or bracket)."""
    parts, start, i, n = [], 0, 0, len(text)
    quote = None
    depth = 0
    comment = None
    other = False
    while i < n:
        c = text[i]
        if quote == "'":
            if c == "'":
                quote = None
        elif quote == '"':
            if c == "\\":
                i += 1
            elif c == '"':
                quote = None
            elif c == "$" and text[i + 1:i + 2] == "(":
                # command substitution inside double quotes: skip to its end (nesting counted)
                d = 0
                while i < n:
                    if text[i] == "(":
                        d += 1
                    elif text[i] == ")":
                        d -= 1
                        if d == 0:
                            break
                    i += 1
        elif c == "\\":
            i += 1
        elif c in "'\"":
            quote = c
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
        elif depth == 0:
            if c == "#" and (i == 0 or text[i - 1] in " \t"):
                comment = i
                break
            if text.startswith("&&", i):
                parts.append(text[start:i].strip())
                start = i + 2
                i += 1
            elif text.startswith("||", i) or c == ";":
                other = True
        i += 1
    end = comment if comment is not None else n
    parts.append(text[start:end].strip())
    return parts, (text[comment:] if comment is not None else ""), other or quote is not None or depth != 0


def rewrite(line, prev_continues):
    body = line.rstrip("\n")
    stripped = body.lstrip()
    indent = body[:len(body) - len(stripped)]
    if prev_continues or body.endswith("\\") or not START.match(stripped):
        return None
    parts, comment, other = scan(stripped)
    if other or any(not p for p in parts):
        return None
    if len(parts) == 1 and not parts[0].startswith("! "):
        return None
    if not TEST.match(parts[-1]):
        return None                               # `test && command`: the test guards the command
    out = []
    for k, part in enumerate(parts):
        if part.startswith("! "):
            text = "if %s; then false; fi" % part[2:].strip()
        else:
            text = part
        if k == 0 and comment:
            text += "   " + comment
        out.append(indent + text + "\n")
    return out


def main():
    check = "--check" in sys.argv
    files = [a for a in sys.argv[1:] if a != "--check"]
    total = 0
    for path in files:
        lines = open(path, encoding="utf-8").read().split("\n")
        if lines and lines[-1] == "":
            lines.pop()
        out = []
        changed = 0
        in_heredoc = None
        prev_continues = False
        for line in lines:
            if in_heredoc is not None:
                out.append(line + "\n")
                if line.strip() == in_heredoc:
                    in_heredoc = None
                continue
            m = re.search(r"<<-?\s*'?\"?([A-Za-z_]+)'?\"?", line)
            new = rewrite(line + "\n", prev_continues)
            if new is None:
                out.append(line + "\n")
            else:
                changed += 1
                if check:
                    print("%s: %s" % (path, line.strip()[:150]))
                    for text in new:
                        print("      -> %s" % text.strip()[:150])
                out.extend(new)
            prev_continues = line.endswith("\\")
            if m and "<<<" not in line:
                in_heredoc = m.group(1)
        total += changed
        if changed and not check:
            open(path, "w", encoding="utf-8").write("".join(out))
        print("%s: %d lines rewritten" % (path, changed))
    print("total %d" % total)
    if check and total:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
