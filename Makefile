# कोषDB (KoshaDB) — 100% Pure Sassembly v1.2.1 (.t1). The release number lives in the file VERSION.
# Unified Relational (Dynamic CREATE TABLE + 8 PG Types + JSONB) + pgvector + Apache AGE
# + Hybrid GraphRAG + SCRAM-SHA-256 / .pem Auth / IPv4 Ringfence / TDE + Extended Query pgwire v3.0

T1_SRCS  := src/crc32c.t1 src/crypto.t1 src/ed25519.t1 src/btree.t1 src/locks.t1 src/security.t1 src/tde_admin.t1 src/auth_catalog.t1 src/ha_raft.t1 src/complex_bench.t1 src/text_store.t1 src/vector_store.t1 src/graph_store.t1 src/schema_catalog.t1 src/dyn_admin.t1 src/kosha.t1
T1_ELF   := build/kosha_t1.elf
SHAKE_ELF := build/shake.elf
T1_SHAKEN_DIR := build/t1_src
T1_SHAKEN := $(addprefix $(T1_SHAKEN_DIR)/,$(notdir $(T1_SRCS)))
PG_SRCS  := src/crc32c.t1 src/crypto.t1 src/ed25519.t1 src/tls13.t1 src/security.t1 src/auth_catalog.t1 src/text_store.t1 src/vector_store.t1 src/graph_store.t1 src/schema_catalog.t1 src/dyn_sql.t1 src/pgwire.t1
PG_ELF   := build/kosha_pg.elf
PG_SHAKEN_DIR := build/pg_src
PG_SHAKEN := $(addprefix $(PG_SHAKEN_DIR)/,$(notdir $(PG_SRCS)))
DATA_DIR := data
PGPORT   ?= 5432
# Step ceilings (a safety limit, not a cost: a run stops early when it is done).
# pgwire server: an authenticated login costs 15-30M instructions, and each CREATE ROLE .. PASSWORD derives a
# 4096-iteration PBKDF2 verifier (~250M), so a session that creates several roles needs room.
# Empty = the launcher's default: 4000000000 for one server process, the front end's 10^12 per session with
# --sessions (a session process lives as long as its client's connection).
PG_STEPS ?=
# CLI: `auth-init` at the default 4096 iterations needs ~300M; everything else is far below that.
CLI_STEPS ?= 1000000000

# Legacy T0 (.sas) modules
T0_SRCS  := src/main.sas src/io.sas src/wal.sas src/mvcc.sas src/parser.sas src/data_layout.sas
T0_FULL  := build/kosha_db_full.sas
T0_ELF   := build/kosha_db.elf

.PHONY: all build run cli serve-pg replay-pg reset test bench bench-complex bench-vec-graph postgresbench build-t0 run-t0 query clean

all: build

build: $(T1_ELF) $(PG_ELF)

# The build step (tools/build/shake, a Sassembly program: tools/build/shake.t1 -> build/shake.elf) writes copies of
# the sources without the routines the image never calls. build/shake.elf is committed, so a build needs only the
# Sassembly package; it is rebuilt here when tools/build/shake.t1 changes.
$(SHAKE_ELF): tools/build/shake.t1
	@mkdir -p build
	sassembly-build --entry झटकः मुख्यम् -o $(SHAKE_ELF) tools/build/shake.t1

# v0.9.9: the CLI image is built the same way, without the routines only the server calls. sassembly-run
# translates the image into the native Mach-O binary it caches in ~/.cache/sassembly-native (about 21 octets of
# native code per octet of image), and every CLI start maps that binary.
$(T1_ELF): $(T1_SRCS) $(SHAKE_ELF) tools/build/shake
	@mkdir -p build
	tools/build/shake --entry कोषः मुख्यम् --out $(T1_SHAKEN_DIR) $(T1_SRCS)
	sassembly-build --entry कोषः मुख्यम् -o $(T1_ELF) $(T1_SHAKEN)

# The server image is built from copies of the sources in which the routines the server never calls are
# blanked out (tools/build/shake): sassembly-build keeps every routine it is given and refuses an image
# above 1 MiB of code, and the modules shared with the CLI hold routines only the CLI uses.
# v0.9.11: --short-names gives the server's module-private routines short names in those copies. sassembly-build
# also refuses (status 1024) when the routine names it keeps pass a size it does not report; the image itself is
# the same octets with or without short names. v0.9.19: globals no other module uses bare get short names too;
# v0.9.20: with their qualified uses (मण्डलॱनाम) in every module.
$(PG_ELF): $(PG_SRCS) $(SHAKE_ELF) tools/build/shake
	@mkdir -p build
	tools/build/shake --short-names --entry पोजालम् मुख्यम् --out $(PG_SHAKEN_DIR) $(PG_SRCS)
	sassembly-build --entry पोजालम् मुख्यम् -o $(PG_ELF) $(PG_SHAKEN)

run: $(T1_ELF)
	@mkdir -p $(DATA_DIR)
	YANTRA_STEPS=$(CLI_STEPS) YANTRA_FILES=$(PWD)/$(DATA_DIR) sassembly-run $(T1_ELF)

cli: $(T1_ELF)
	@mkdir -p $(DATA_DIR)
	YANTRA_STEPS=$(CLI_STEPS) YANTRA_FILES=$(PWD)/$(DATA_DIR) sassembly-run $(T1_ELF) $(ARGS)

# Live PostgreSQL pgwire v3.0 TCP Server (pure Sassembly — zero Python!) + deterministic replay log.
# scripts/kosha-serve supplies what the machine lacks: the .clock file, the .entropy pool, and optionally a
# master key kept outside the data directory (KOSHA_KEY_FILE=...) and an audit anchor (KOSHA_AUDIT_ANCHOR=...).
# KOSHA_LOOP=1 serves one client after another.
serve-pg: $(PG_ELF) $(T1_ELF)
	@./scripts/kosha-serve --data $(PWD)/$(DATA_DIR) --port $(PGPORT) $(if $(PG_STEPS),--steps $(PG_STEPS))

replay-pg: $(PG_ELF)
	YANTRA_STEPS=$(or $(PG_STEPS),4000000000) yantra-run --files $(PWD)/$(DATA_DIR) --events $(DATA_DIR)/pg.log $(PG_ELF)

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
