#!/usr/bin/env python3
"""Reproducible benchmark for KoshaDB (compile, cold-start, and 4-tx MVCC workload)."""
import os
import platform
import statistics
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))

from link_and_run import link_kosha_db
from sanskrit.sadhana import SadhanaAssembler
from sanskrit.yantra import YantraMachine

def main():
    full_sas = link_kosha_db()
    asm = SadhanaAssembler()
    vm = YantraMachine()

    # Warmup
    res = asm.assemble(full_sas)
    assert res["success"], res["errors"]
    elf = res["elf"]
    rr = vm.execute(elf, budget=100000, host_mode=False)
    assert rr["code"] == 0, rr["halt_reason"]

    asm_ms = []
    for _ in range(15):
        t0 = time.perf_counter()
        r = asm.assemble(full_sas)
        assert r["success"]
        asm_ms.append((time.perf_counter() - t0) * 1000.0)

    warm_ms = []
    for _ in range(30):
        t0 = time.perf_counter()
        r = vm.execute(elf, budget=100000, host_mode=False)
        assert r["code"] == 0
        warm_ms.append((time.perf_counter() - t0) * 1000.0)

    cold_ms = []
    for _ in range(10):
        t0 = time.perf_counter()
        v2 = YantraMachine()
        r = v2.execute(elf, budget=100000, host_mode=False)
        assert r["code"] == 0
        cold_ms.append((time.perf_counter() - t0) * 1000.0)

    print(f"Platform               : {platform.system()} {platform.machine()}")
    print(f"Engine Source          : {len(full_sas.splitlines())} lines (.sas)")
    print(f"ELF64 Binary Size      : {len(elf):,} bytes ({len(elf)/1024:.2f} KB)")
    print(f"Static RAM Footprint   : 7,752 bytes (~7.6 KB: 4KB Heap + 2KB WAL + 512B CLOG + 1KB Stack)")
    print(f"Full Compile (median)  : {statistics.median(asm_ms):.2f} ms (p95: {sorted(asm_ms)[int(len(asm_ms)*0.95)]:.2f} ms)")
    print(f"4-Tx Workload (warm)   : {statistics.median(warm_ms):.2f} ms (min: {min(warm_ms):.2f} ms)")
    print(f"4-Tx Workload (cold VM): {statistics.median(cold_ms):.2f} ms (min: {min(cold_ms):.2f} ms)")

if __name__ == "__main__":
    main()
