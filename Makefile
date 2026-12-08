# कोषDB (KoshaDB) v0.9.2 — 100% Pure Sassembly v1.2.1 (.t1)
# Unified Relational (Dynamic CREATE TABLE + 8 PG Types + JSONB) + pgvector + Apache AGE
# + Hybrid GraphRAG + SCRAM-SHA-256 / .pem Auth / IPv4 Ringfence / TDE + Extended Query pgwire v3.0

T1_SRCS  := src/crc32c.t1 src/crypto.t1 src/btree.t1 src/locks.t1 src/security.t1 src/auth_catalog.t1 src/ha_raft.t1 src/complex_bench.t1 src/text_store.t1 src/vector_store.t1 src/graph_store.t1 src/schema_catalog.t1 src/kosha.t1
T1_ELF   := build/kosha_t1.elf
PG_SRCS  := src/crc32c.t1 src/crypto.t1 src/security.t1 src/auth_catalog.t1 src/text_store.t1 src/vector_store.t1 src/graph_store.t1 src/schema_catalog.t1 src/pgwire.t1
PG_ELF   := build/kosha_pg.elf
DATA_DIR := data
PGPORT   ?= 5432
# Step ceilings (a safety limit, not a cost: a run stops early when it is done).
# pgwire server: an authenticated login costs 15-30M instructions, and each CREATE ROLE .. PASSWORD derives a
# 4096-iteration PBKDF2 verifier (~250M), so a session that creates several roles needs room.
PG_STEPS ?= 4000000000
# CLI: `auth-init` at the default 4096 iterations needs ~300M; everything else is far below that.
CLI_STEPS ?= 1000000000

# Legacy T0 (.sas) modules
T0_SRCS  := src/main.sas src/io.sas src/wal.sas src/mvcc.sas src/parser.sas src/data_layout.sas
T0_FULL  := build/kosha_db_full.sas
T0_ELF   := build/kosha_db.elf

.PHONY: all build run cli serve-pg replay-pg reset test bench bench-complex bench-vec-graph postgresbench build-t0 run-t0 query clean

all: build

build: $(T1_ELF) $(PG_ELF)

$(T1_ELF): $(T1_SRCS)
	@mkdir -p build
	sassembly-build --entry कोषः मुख्यम् -o $(T1_ELF) $(T1_SRCS)

$(PG_ELF): $(PG_SRCS)
	@mkdir -p build
	sassembly-build --entry पोजालम् मुख्यम् -o $(PG_ELF) $(PG_SRCS)

run: $(T1_ELF)
	@mkdir -p $(DATA_DIR)
	YANTRA_STEPS=$(CLI_STEPS) YANTRA_FILES=$(PWD)/$(DATA_DIR) sassembly-run $(T1_ELF)

cli: $(T1_ELF)
	@mkdir -p $(DATA_DIR)
	YANTRA_STEPS=$(CLI_STEPS) YANTRA_FILES=$(PWD)/$(DATA_DIR) sassembly-run $(T1_ELF) $(ARGS)

# Live PostgreSQL pgwire v3.0 TCP Server (pure Sassembly — zero Python!) + deterministic replay log
serve-pg: $(PG_ELF)
	@mkdir -p $(DATA_DIR)
	@echo "KoshaDB pgwire v3.0 listening on 127.0.0.1:$(PGPORT) (data: $(DATA_DIR), log: $(DATA_DIR)/pg.log)..."
	@# The machine has no clock. The host writes epoch seconds to $(DATA_DIR)/.clock once a second while the
	@# server runs; the server reads it at login (auto-lock expiry, proxy-signature freshness).
	@( while :; do date +%s > $(DATA_DIR)/.clock.tmp && mv -f $(DATA_DIR)/.clock.tmp $(DATA_DIR)/.clock; sleep 1; done ) & \
	CLOCK_PID=$$!; trap 'kill $$CLOCK_PID 2>/dev/null; rm -f $(DATA_DIR)/.clock $(DATA_DIR)/.clock.tmp' EXIT INT TERM; \
	YANTRA_STEPS=$(PG_STEPS) yantra-run --files $(PWD)/$(DATA_DIR) --record-events $(DATA_DIR)/pg.log --listen 127.0.0.1:$(PGPORT) $(PG_ELF)

replay-pg: $(PG_ELF)
	YANTRA_STEPS=$(PG_STEPS) yantra-run --files $(PWD)/$(DATA_DIR) --events $(DATA_DIR)/pg.log $(PG_ELF)

reset:
	rm -rf $(DATA_DIR)

test: $(T1_ELF) $(PG_ELF)
	./tests/run_tests.sh

bench: $(T1_ELF)
	./tests/bench.sh

bench-complex: $(T1_ELF)
	./tests/bench_complex.sh

bench-vec-graph: $(T1_ELF)
	./tests/bench_vec_graph.sh

postgresbench: $(T1_ELF) $(PG_ELF)
	./tests/postgresbench.sh

build-t0: $(T0_ELF)

$(T0_ELF): $(T0_SRCS)
	@mkdir -p build
	cat $(T0_SRCS) > $(T0_FULL)
	sadhana $(T0_FULL) -o $(T0_ELF)

run-t0: $(T0_ELF)
	yantra-run $(T0_ELF)

query:
	@if [ -z "$(FILE)" ]; then echo "Usage: make query FILE=examples/company_payroll.ssql"; exit 1; fi
	@mkdir -p build
	@printf 'पृच्छापाठः:\n' > build/query_buf.sas
	@od -An -tx1 -v "$(FILE)" | tr -s ' \n' '\n' | sed '/^$$/d; s/^/    ॥ अष्टकाः 0x/; s/$$/ ॥/' >> build/query_buf.sas
	@printf '    ॥ अष्टकाः 0x00 ॥\n' >> build/query_buf.sas
	@sed '/^पृच्छापाठः:$$/,$$d' src/data_layout.sas > build/data_layout_custom.sas
	@cat build/query_buf.sas >> build/data_layout_custom.sas
	@cat src/main.sas src/io.sas src/wal.sas src/mvcc.sas src/parser.sas build/data_layout_custom.sas > build/kosha_query.sas
	@sadhana build/kosha_query.sas -o build/kosha_query.elf
	@yantra-run build/kosha_query.elf
	@rm -f build/query_buf.sas build/data_layout_custom.sas build/kosha_query.sas build/kosha_query.elf

clean:
	rm -rf $(DATA_DIR) build/query_buf.sas build/data_layout_custom.sas build/kosha_query.sas build/kosha_query.elf
