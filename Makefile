# कोषDB (KoshaDB) — 100% Pure Sanskrit-Native Makefile (ZERO Python!)
# Requires only native `sadhana` and `yantra-run` binaries.

SADHANA    ?= sadhana
YANTRA     ?= yantra-run
QUERY_FILE ?= examples/company_payroll.ssql

BUILD_DIR  := build
FULL_SAS   := $(BUILD_DIR)/kosha_db_full.sas
ELF_OUT    := $(BUILD_DIR)/kosha_db.elf
QUERY_SAS  := $(BUILD_DIR)/query_buf.sas

.PHONY: all build run query test bench clean

all: build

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

build: $(QUERY_SAS)
	@mkdir -p $(BUILD_DIR)
	@cat src/main.sas src/io.sas src/wal.sas src/mvcc.sas src/parser.sas src/data_layout.sas $(QUERY_SAS) > $(FULL_SAS)
	@$(SADHANA) $(FULL_SAS) $(ELF_OUT)

run: build
	@$(YANTRA) $(ELF_OUT)

query:
	@$(MAKE) build QUERY_FILE="$(FILE)"
	@$(YANTRA) $(ELF_OUT)

test: build
	@sh tests/run_tests.sh

bench: build
	@sh tests/bench.sh

clean:
	@rm -f $(QUERY_SAS) $(FULL_SAS) $(ELF_OUT)
