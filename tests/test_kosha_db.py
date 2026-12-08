#!/usr/bin/env python3
"""Automated integration test suite for KoshaDB (RV64I Sassembly Relational Engine)."""
import asyncio
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))

from kosha_repl import execute_ssql
from link_and_run import link_kosha_db

def test_mvcc_commit_update_rollback_resurrection_vacuum():
    script = """
    आरम्भः
    निवेशः 101 पाणिनि 25000 1
    निवेशः 102 आर्यभट 22000 1
    निवेशः 103 लीलावती 24000 2
    स्थिरीकरणम्

    -- MVCC Update on 102 -> 26500
    आरम्भः
    संशोधनम् 102 26500
    स्थिरीकरणम्

    -- Rolled-back tx: inserts 999 AND deletes 101 -> neither must take effect!
    आरम्भः
    निवेशः 999 दोषयुक्त 50000 9
    उन्मूलनम् 101
    प्रत्यावर्तनम्

    अन्वेषणम् >= 25000
    गणना
    स्थितिः
    शोधनम्
    स्थितिः
    """
    out, elf = execute_ssql(script)

    # 1. Genuine 64-bit RISC-V ELF64 header
    assert elf[:4] == b"\x7fELF", f"Bad ELF magic: {elf[:4]}"

    # 2. Rolled-back insert (999) is invisible; resurrected row (101) IS visible!
    assert "999" not in out and "दोषयुक्त" not in out, "Aborted INSERT leaked!"
    assert "101 | पाणिनि | 25000 | 1 | 1" in out, "Aborted DELETE was not resurrected!"

    # 3. MVCC UPDATE created new tuple version with xmin=2
    assert "102 | आर्यभट | 26500 | 1 | 2" in out, "MVCC UPDATE version missing!"

    # 4. WHERE >= 25000 excluded लीलावती (24000), while COUNT/SUM includes all 3 live rows (25000+26500+24000=75500)
    assert "लीलावती" not in out, "WHERE filter failed to exclude 24000!"
    assert "COUNT: 3  |  SUM(मानम्१): 75500" in out, f"Wrong aggregates:\n{out}"

    # 5. Pre-VACUUM had 5 slots (3 live + 1 superseded 102 + 1 aborted 999), VACUUM reclaimed 2 -> 3 slots!
    assert "Heap Slots: 5" in out, f"Expected 5 pre-vacuum slots:\n{out}"
    assert "Reclaimed dead tuples: 2" in out, f"Expected 2 reclaimed tuples:\n{out}"
    assert "Heap Slots: 3" in out, f"Expected 3 post-vacuum slots:\n{out}"
    print("✓ test_mvcc_commit_update_rollback_resurrection_vacuum PASSED")

def test_committed_delete_and_mcp_verify():
    from sanskrit.mcp_server import handle_call_tool
    full_sas = link_kosha_db()
    res = asyncio.run(handle_call_tool("verify_sassembly", {"code": full_sas, "kind": "boot-proof"}))[0].text
    assert res.startswith("Assembled OK. Ran OK."), f"MCP verify failed:\n{res}"
    assert "COUNT: 3  |  SUM(मानम्१): 39500" in res
    assert "Reclaimed dead tuples: 3" in res
    print("✓ test_committed_delete_and_mcp_verify PASSED")

if __name__ == "__main__":
    test_mvcc_commit_update_rollback_resurrection_vacuum()
    test_committed_delete_and_mcp_verify()
    print("\nALL KOSHADB TESTS PASSED!")
