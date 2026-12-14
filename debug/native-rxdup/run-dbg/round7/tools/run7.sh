#!/bin/bash
# round 7: interleaved A/B. Each copy alternates arms every block of 10 runs; odd copies start with fix,
# even copies with ctl, so both arms always run side by side. Phase A: 3 copies x 10 blocks (150+150).
# Phase B: 4 copies x 8 blocks (160+160) if phase A's control had 0-1 failures, else 3 copies x 10 blocks.
B=~/SassemblyDemo/kosha_work/r7; S=$B/../sansos-main/tools/native-spike/rtprobe/sockq.sh
copy() {   # copy PHASE C NBLOCKS
  local ph=$1 c=$2 n=$3 k arm
  for k in $(seq 1 $n); do
    if [ $(( (c + k) % 2 )) -eq 0 ]; then arm=fix; else arm=ctl; fi
    local t0=$(date -u +%H:%M:%SZ)
    KOSHA_NATIVE_LIB=$B/../r6/pkg$arm/lib WORK=$B/$ph bash $B/m7.sh 10 on $c $arm $ph.$c.$k >> $B/$ph/m.$c.txt 2>&1
    echo "$ph copy$c block$k $arm $t0-$(date -u +%H:%M:%SZ) ok=$(grep -c "^$arm b$ph.$c.$k copy$c run [0-9]*: 2100/2100" $B/$ph/m.$c.txt)/10" >> $B/blocks.txt
  done
}
sockq() {  # 3 runs per translator, alternating, beside the Kosha load
  mkdir -p $B/sockq; local i arm
  for i in 1 2 3; do for arm in fix ctl; do
    SASSEMBLY_NATIVE_CACHE=$B/cache bash $S $B/sock $B/../r6/pkg$arm/bin/sassembly-run yantra-run > $B/sockq/$arm.$i.txt 2>&1
    echo "sockq $arm run$i rc=$? $(date -u +%H:%M:%SZ)" >> $B/sockq/rc.txt; sleep 30
  done; done
}
mkdir -p $B/A; for c in 1 2 3; do copy A $c 10 & done; wait
cf=$(grep -c "^ctl .*run [0-9]*: " $B/A/m.?.txt | awk -F: '{s+=$2} END {print s}')
cbad=$(cat $B/A/m.?.txt | grep "^ctl " | grep -vc ": 2100/2100$")
echo "phase A control failures: $cbad" >> $B/blocks.txt
mkdir -p $B/B
if [ "$cbad" -le 1 ]; then echo "phase B: 4 copies" >> $B/blocks.txt; for c in 1 2 3 4; do copy B $c 8 & done
else echo "phase B: 3 copies" >> $B/blocks.txt; for c in 1 2 3; do copy B $c 10 & done; fi
sleep 20; sockq & wait
echo DONE >> $B/blocks.txt
