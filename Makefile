# कोषDB (KoshaDB) v0.2 — 100% Sanskrit-Native Makefile (Sassembly v1.2.1 .t1 + T0 .sas)
# Zero Python! Uses native `sassembly-build` + `sassembly-run` (arm64 Mach-O, no emulator!)

SAS_BUILD  ?= sassembly-build
SAS_RUN    ?= sassembly-run
SADHANA    ?= sadhana
YANTRA     ?= yantra-run
DATA_DIR   ?= data
QUERY_FILE ?= examples/company_payroll.ssql

BUILD_DIR  := build
T1_ELF     := $(BUILD_DIR)/kosha_t1.elf
T0_SAS     := $(BUILD_DIR)/kosha_db_full.sas
T0_ELF     := $(BUILD_DIR)/kosha_db.elf
QUERY_SAS  := $(BUILD_DIR)/query_buf.sas

.PHONY: all build run reset test bench build-t0 run-t0 test-t0 clean

all: build

# --- Primary Native Sassembly v1.2.1 (.t1) Target (Apple Silicon / x86_64 Native, Real SSD Persistence) ---
build:
	@mkdir -p $(BUILD_DIR)
	@$(SAS_BUILD) -o $(T1_ELF) src/kosha.t1

run: build
	@mkdir -p $(DATA_DIR)
	@YANTRA_FILES=$(CURDIR)/$(DATA_DIR) $(SAS_RUN) $(T1_ELF)

reset:
	@rm -rf $(DATA_DIR)

test: build
	@sh tests/run_tests.sh

bench: build
	@sh tests/bench.sh

# --- T0 Bare-Metal RV64I Assembly (.sas) Target (with Native SSQL Parser) ---
$(QUERY_SAS): $(QUERY_FILE)
	@mkdir -p $(BUILD_DIR)
	@printf 'पृच्छापत्रम्ॱॱ\n' > $(QUERY_SAS)
	@od -An -tu1 -v $(QUERY_FILE) | tr -s ' \n' '\n' | awk ' \
	  BEGIN { split("० १ २ ३ ४ ५ ६ ७ ८ ९", d, " "); n=0; line="" } \
	  /^[0-9]+$$/ { \
	    s = $$1; out = ""; \
	    for (i=1; i<=length(s); i++) out = out d[substr(s,i,1)+1]; \
	    line = (n==0 ? out : line " " out); n++; \
	    if (n==24) { print "॥ अष्टकाः " line " ॥"; n=0; line="" } \
	  } \
	  END { \
	    if (n>0) print "॥ अष्टकाः " line " ० ॥"; \
	    else print "॥ अष्टकाः ० ॥"; \
	  }' >> $(QUERY_SAS)

build-t0: $(QUERY_SAS)
	@mkdir -p $(BUILD_DIR)
	@cat src/main.sas src/io.sas src/wal.sas src/mvcc.sas src/parser.sas src/data_layout.sas $(QUERY_SAS) > $(T0_SAS)
	@$(SADHANA) $(T0_SAS) $(T0_ELF)

run-t0: build-t0
	@$(YANTRA) $(T0_ELF)

clean:
	@rm -rf $(DATA_DIR) $(QUERY_SAS) $(T1_ELF) $(T0_SAS) $(T0_ELF)
