# कोषDB (KoshaDB) v0.4 — 100% Pure Sassembly v1.2.1 (.t1)
# 8-Page Buffer Pool, Castagnoli CRC-32C WAL, 3-Pass ARIES, Persistent B+Tree,
# Secondary Index, Hash JOIN, GROUP BY, ORDER BY & Native SQL Batch Engine

T1_SRCS  := src/crc32c.t1 src/btree.t1 src/kosha.t1
T1_ELF   := build/kosha_t1.elf
DATA_DIR := data

# Legacy T0 (.sas) modules
T0_SRCS  := src/main.sas src/io.sas src/wal.sas src/mvcc.sas src/parser.sas src/data_layout.sas
T0_FULL  := build/kosha_db_full.sas
T0_ELF   := build/kosha_db.elf

.PHONY: all build run cli reset test bench build-t0 run-t0 query clean

all: build

build: $(T1_ELF)

$(T1_ELF): $(T1_SRCS)
	@mkdir -p build
	sassembly-build --entry कोषः मुख्यम् -o $(T1_ELF) $(T1_SRCS)

run: $(T1_ELF)
	@mkdir -p $(DATA_DIR)
	YANTRA_STEPS=10000000 YANTRA_FILES=$(PWD)/$(DATA_DIR) sassembly-run $(T1_ELF)

cli: $(T1_ELF)
	@mkdir -p $(DATA_DIR)
	YANTRA_STEPS=10000000 YANTRA_FILES=$(PWD)/$(DATA_DIR) sassembly-run $(T1_ELF) $(ARGS)

reset:
	rm -rf $(DATA_DIR)

test: $(T1_ELF)
	./tests/run_tests.sh

bench: $(T1_ELF)
	./tests/bench.sh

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
