# Test group "image" (v0.9.8): the server image and the compiler's size limit.
# sassembly-build v1.2.1 refuses an image above 1 MiB (status 1024; the largest accepted in measurement was
# 1,047,213 octets, the smallest refused 1,049,437) and keeps every routine it is given. The Makefile
# therefore builds the server from copies of the sources without the routines the server never calls
# (tools/build/shake, a Sassembly program). This group checks that step and warns early when the image nears the limit.
IMG_SRCS=$(sed -n 's/^PG_SRCS  *:= *//p' Makefile)
[ -n "$IMG_SRCS" ]
IMG_D="$TEST_DIR/img_src"
# shellcheck disable=SC2086
tools/build/shake --entry पोजालम् मुख्यम् --out "$IMG_D" $IMG_SRCS 2> "$TEST_DIR/img_shake.err"
grep -q "routines (.*lines) not reached" "$TEST_DIR/img_shake.err"
IMG_DROPPED=$(sed -n 's/^shake: \([0-9]*\) routines.*/\1/p' "$TEST_DIR/img_shake.err")
[ "$IMG_DROPPED" -gt 0 ]
for f in $IMG_SRCS; do
    # same number of lines, so compiler messages point at the right line of the real source
    [ "$(wc -l < "$f")" -eq "$(wc -l < "$IMG_D/$(basename "$f")")" ]
    # a module whose name has an ASCII digit is silently left out of the image by sassembly-build
    if head -n 1 "$f" | grep -q '[0-9]'; then echo "FAIL: module name with an ASCII digit in $f"; exit 1; fi
done
# the entry routine and a routine it certainly calls are kept; a routine only the CLI calls is not
grep -q '^वृत्तिः मुख्यसत्रम्' "$IMG_D/pgwire.t1"
grep -q 'वृत्तिः गुप्तपुनर्बन्धः' src/security.t1
if grep -q 'वृत्तिः गुप्तपुनर्बन्धः' "$IMG_D/security.t1"; then echo "FAIL: CLI-only routine kept in the server sources"; exit 1; fi
# a routine that is needed but missing must stop the build, not produce a different server
IMG_BAD="$TEST_DIR/img_bad"; mkdir -p "$IMG_BAD"
for f in $IMG_SRCS; do cp "$IMG_D/$(basename "$f")" "$IMG_BAD/"; done
python3 - "$IMG_BAD/crc32c.t1" <<'IMG_PY'
import re, sys
p = sys.argv[1]; t = open(p, encoding='utf-8').read().split('\n')
out = []; skip = False
for l in t:
    if re.match(r'^\s*(?:सार्वजनिक\s+)?वृत्तिः\s+चक्रपरीक्षा\s', l): skip = True
    out.append('' if skip else l)
    if skip and l.rstrip() == 'इति': skip = False
open(p, 'w', encoding='utf-8').write('\n'.join(out))
IMG_PY
IMG_BAD_SRCS=""; for f in $IMG_SRCS; do IMG_BAD_SRCS="$IMG_BAD_SRCS $IMG_BAD/$(basename "$f")"; done
# shellcheck disable=SC2086
if sassembly-build --entry पोजालम् मुख्यम् -o "$TEST_DIR/img_bad.elf" $IMG_BAD_SRCS > "$TEST_DIR/img_bad.log" 2>&1; then
    echo "FAIL: a server built without a routine it calls was accepted"; exit 1
fi
grep -q "status 1601" "$TEST_DIR/img_bad.log"
IMG_SIZE=$(wc -c < build/kosha_pg.elf | tr -d ' ')
if [ "$IMG_SIZE" -gt 1030000 ]; then
    echo "FAIL: build/kosha_pg.elf is $IMG_SIZE octets; sassembly-build refuses images above 1 MiB, keep it under 1,030,000"
    exit 1
fi
echo "✓ Test 45 (image): server built without the $IMG_DROPPED routines it never calls (same line numbers; a missing routine stops the build with status 1601); image $IMG_SIZE octets, limit 1,048,576!"
