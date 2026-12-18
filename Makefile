# =============================================================================
# verilog-dp — VCS + UVM verification flow
#
#   make test                     run the UVM regression list
#   make run TEST=<name>          run one UVM test (+UVM_TESTNAME)
#   make regression               run tb/uvm/top/tests.list
#   make cov                      regression with VCS coverage + urg report
#   make run TEST=... DUMP=1      single test with FSDB waveform (VERDI_HOME required)
#   make wave TEST=<name>         run one test and open its FSDB in Verdi
#   make clean
#
# Active verification environment (best-practice UVM layout):
#   tb/uvm/interfaces/   SV interfaces
#   tb/uvm/common/       shared base classes + environment config
#   tb/uvm/agents/       reusable agents (axis_video, link)
#   tb/uvm/env/          environment, scoreboard, coverage
#   tb/uvm/sequences/    sequences
#   tb/uvm/tests/        tests (selected by +UVM_TESTNAME)
#   tb/uvm/top/          top harness only (interfaces + DUT + run_test)
# Some VCS releases on glibc >= 2.34 need a pthread_yield shim; see
# scripts/vcs_pthread_yield_shim.c.  UVM 1.2 DPI source is patched by
# scripts/vcs_setup.sh (idempotent).
# =============================================================================
SHELL := /bin/bash
ROOT  := $(CURDIR)
BUILD ?= build

VCS       ?= vcs
SEED      ?=
DEBUG     ?= 0
DUMP      ?= 0
COV       ?= 0
UVM_OPTS  ?= -ntb_opts uvm-1.2
VCS_BASE  := -full64 -sverilog -timescale=1ns/1ps

VERDI_HOME ?=
ifeq ($(filter 1,$(DUMP)),1)
ifeq ($(strip $(VERDI_HOME)),)
$(error DUMP=1 requires VERDI_HOME pointing to the Verdi installation)
endif
endif
DUMP_FLAGS := $(if $(filter 1,$(DUMP)),+define+DUMP_FSDB -debug_access+all -kdb \
              -P $(VERDI_HOME)/share/PLI/VCS/LINUX64/novas.tab \
              $(VERDI_HOME)/share/PLI/VCS/LINUX64/pli.a,)
DEBUG_FLAGS := $(if $(filter 1,$(DEBUG)),-debug_access+all,)

SHIM_SRC  := scripts/vcs_pthread_yield_shim.c
SHIM_OBJ  := $(BUILD)/vcs_pthread_yield_shim.o

# -----------------------------------------------------------------------------
# UVM source layout (compile order matters)
# -----------------------------------------------------------------------------
UVM_INC := +incdir+$(abspath tb/uvm/common) \
           +incdir+$(abspath tb/uvm/interfaces) \
           +incdir+$(abspath tb/uvm/agents/axis_video) \
           +incdir+$(abspath tb/uvm/agents/vga) \
           +incdir+$(abspath tb/uvm/agents/link) \
           +incdir+$(abspath tb/uvm/env) \
           +incdir+$(abspath tb/uvm/sequences) \
           +incdir+$(abspath tb/uvm/tests)

UVM_INTERFACES := tb/uvm/interfaces/dp_axis_video_if.sv \
                  tb/uvm/interfaces/dp_vga_video_if.sv \
                  tb/uvm/interfaces/dp_link_status_if.sv
UVM_COMMON     := tb/uvm/common/dp_uvm_pkg.sv
UVM_VGA_PKG    := tb/uvm/agents/vga/dp_vga_pkg.sv
UVM_AXIS_PKG   := tb/uvm/agents/axis_video/dp_axis_video_pkg.sv
UVM_LINK_PKG   := tb/uvm/agents/link/dp_link_pkg.sv
UVM_ENV_PKG    := tb/uvm/env/dp_env_pkg.sv
UVM_SEQ_PKG    := tb/uvm/sequences/dp_sequences_pkg.sv
UVM_TESTS_PKG  := tb/uvm/tests/dp_tests_pkg.sv
UVM_TOP        := tb/uvm/top/tb_dp_loopback_top.sv

UVM_SRC := $(UVM_INTERFACES) $(UVM_COMMON) $(UVM_VGA_PKG) $(UVM_AXIS_PKG) \
           $(UVM_LINK_PKG) $(UVM_ENV_PKG) $(UVM_SEQ_PKG) $(UVM_TESTS_PKG) $(UVM_TOP)

# -----------------------------------------------------------------------------
# RTL used by the user-facing TX/RX/loopback top
# -----------------------------------------------------------------------------
RTL_DEFS = rtl/common/dp_defs_pkg.sv rtl/coding/dp_kcodes_pkg.sv

# Pure synthesizable RTL (no testbench models or TB-only tops).
RTL_SRC = $(RTL_DEFS) rtl/coding/dp_scrambler_pkg.sv rtl/coding/dp_scrambler.sv \
              rtl/coding/dp_descrambler.sv rtl/coding/dp_8b10b_enc.sv rtl/coding/dp_8b10b_dec.sv rtl/coding/dp_8b10b_enc_lanes.sv rtl/coding/dp_8b10b_dec_lanes.sv \
              rtl/common/dp_fifo.sv rtl/common/dp_async_fifo.sv rtl/common/dp_reset_sync.sv rtl/common/dp_sync_bus.sv \
              rtl/link/dp_tps_pkg.sv rtl/link/dp_tx_training.sv rtl/link/dp_rx_training.sv \
              rtl/link/dp_link_train_tx.sv rtl/link/dp_link_policy.sv rtl/link/dp_rx_link_train.sv \
              rtl/aux/dp_aux_phy.sv rtl/aux/dp_dpcd_slave.sv rtl/aux/dp_edid_rom.sv \
              rtl/aux/dp_aux_slave.sv rtl/aux/dp_aux_master.sv rtl/aux/dp_hpd.sv \
              rtl/aux/dp_edid_reader.sv rtl/aux/dp_irq_status_reader.sv \
              rtl/aux/dp_caps_reader.sv rtl/aux/dp_dpcd_wr_inject.sv \
              rtl/video/dp_color_pkg.sv rtl/video/dp_tx_pixel_pack.sv rtl/video/dp_tx_msa.sv \
              rtl/video/dp_tx_tu_pack.sv rtl/video/dp_tx_blank.sv rtl/video/dp_tx_vbid.sv rtl/video/dp_tx_frame_ctrl.sv \
              rtl/video/dp_rx_line_unpack_ml.sv rtl/video/dp_rx_pixel_unpack_ml.sv \
              rtl/video/dp_rx_blank.sv rtl/video/dp_rx_timing_gen.sv rtl/phy/dp_phy_adapter.sv rtl/phy/dp_phy_amd.sv rtl/phy/dp_phy_intel.sv rtl/phy/dp_phy_lsc.sv rtl/phy/dp_phy_top.sv \
              rtl/video/dp_rx_clk_rec.sv rtl/video/dp_rx_frame_ctrl.sv \
              rtl/video/dp_axis_adapter.sv rtl/video/dp_vga_in.sv \
              rtl/top/dp_tx_video_core.sv rtl/top/dp_rx_video_core.sv \
              rtl/top/dp_tx_top.sv rtl/top/dp_rx_top.sv

# Verification-only models and the loopback integration top.
TB_SRC = tb/models/dp_gt_model.sv tb/top/dp_loopback_top.sv \
         tb/models/dp_8b10b_golden_pkg.sv tb/models/dp_coding_check.sv


# Optional feature modules (not instantiated by the default top).  They are
# compiled so their syntax and package dependencies stay verified.
OPTIONAL_SRC = rtl/audio/dp_audio_pkg.sv rtl/audio/dp_audio_clk_rec.sv \
               rtl/audio/dp_rx_audio_sdp.sv rtl/audio/dp_rx_audio_sdp_1lane.sv \
               rtl/audio/dp_rx_audio_sdp_2lane.sv rtl/audio/dp_tx_audio_infoframe.sv \
               rtl/audio/dp_tx_audio_sdp.sv rtl/audio/dp_tx_audio_sdp_1lane.sv \
               rtl/audio/dp_tx_audio_sdp_2lane.sv rtl/audio/dp_tx_audio_stream.sv \
               rtl/audio/dp_tx_audio_timestamp.sv \
               rtl/video/dp_video_timing_pkg.sv rtl/video/dp_vtg.sv \
               rtl/video/dp_rx_deskew.sv rtl/video/dp_rx_line_unpack.sv \
               rtl/video/dp_rx_pixel_unpack.sv rtl/video/dp_rx_vsc_sdp.sv \
               rtl/video/dp_rx_ycbcr420_combine.sv rtl/video/dp_rx_ycbcr420_unpack_ml.sv \
               rtl/video/dp_rx_ycbcr422_unpack_ml.sv rtl/video/dp_ssc_model.sv \
               rtl/video/dp_tx_skew.sv rtl/video/dp_tx_tu_pack_dyn.sv \
               rtl/video/dp_tx_vsc_sdp.sv rtl/video/dp_tx_ycbcr420_pack.sv \
               rtl/video/dp_tx_ycbcr422_pack.sv

RTL_TOP_SRC = $(RTL_SRC) $(TB_SRC) $(OPTIONAL_SRC)

# -----------------------------------------------------------------------------
# Build/run
# -----------------------------------------------------------------------------
UVM_TOP_DIR := $(BUILD)/uvm_top
UVM_COV_COMPILE := $(if $(filter 1,$(COV)),-cm line+cond+fsm+tgl+branch -cm_dir $(abspath $(UVM_TOP_DIR))/cov.vdb -cm_hier $(abspath scripts/cov_exclude.cfg),)
UVM_COV_RUN     := $(if $(filter 1,$(COV)),-cm line+cond+fsm+tgl+branch -cm_dir $(abspath $(UVM_TOP_DIR))/cov.vdb,)

# RTL elaboration parameters (build config, not test scenarios)
LANES      ?= 4
BPC        ?= 8
PPC        ?= 1
MISC0      ?= 0
H_ACTIVE   ?= 640
V_ACTIVE   ?= 480
H_TOTAL    ?= 800
V_TOTAL    ?= 525
H_FP       ?= 16
H_SYNC     ?= 96
H_BP       ?= 48
V_FP       ?= 10
V_SYNC     ?= 2
V_BP       ?= 33
CLKS_PER_PIXEL ?= 4
TU_SIZE    ?= 64
VALID_ROWS ?= 48
FIFO_DEPTH ?= 16384
RXFC_DEPTH ?= 16384
TIMEOUT_NS ?= 200000000

TOP_PARAMS := -pvalue+tb_dp_loopback_top.LANES=$(LANES) \
              -pvalue+tb_dp_loopback_top.BPC=$(BPC) \
              -pvalue+tb_dp_loopback_top.PPC=$(PPC) \
              -pvalue+tb_dp_loopback_top.MISC0=$(MISC0) \
              -pvalue+tb_dp_loopback_top.H_ACTIVE=$(H_ACTIVE) \
              -pvalue+tb_dp_loopback_top.V_ACTIVE=$(V_ACTIVE) \
              -pvalue+tb_dp_loopback_top.H_TOTAL=$(H_TOTAL) \
              -pvalue+tb_dp_loopback_top.V_TOTAL=$(V_TOTAL) \
              -pvalue+tb_dp_loopback_top.H_FP=$(H_FP) \
              -pvalue+tb_dp_loopback_top.H_SYNC=$(H_SYNC) \
              -pvalue+tb_dp_loopback_top.H_BP=$(H_BP) \
              -pvalue+tb_dp_loopback_top.V_FP=$(V_FP) \
              -pvalue+tb_dp_loopback_top.V_SYNC=$(V_SYNC) \
              -pvalue+tb_dp_loopback_top.V_BP=$(V_BP) \
              -pvalue+tb_dp_loopback_top.CLKS_PER_PIXEL=$(CLKS_PER_PIXEL) \
              -pvalue+tb_dp_loopback_top.TU_SIZE=$(TU_SIZE) \
              -pvalue+tb_dp_loopback_top.VALID_ROWS=$(VALID_ROWS) \
              -pvalue+tb_dp_loopback_top.FIFO_DEPTH=$(FIFO_DEPTH) \
              -pvalue+tb_dp_loopback_top.RXFC_DEPTH=$(RXFC_DEPTH) \
              -pvalue+tb_dp_loopback_top.TIMEOUT_NS=$(TIMEOUT_NS)

TEST ?= dp_smoke_test

.PHONY: all test run wave regression clean vcs_setup uvm_build cov cov_report cov_check cov_ci cov_matrix cov_matrix_check cov_matrix_ci list_tests test_1080p test_1080p_12bpc test_10bpc test_12bpc test_16bpc test_ppc2 test_ppc4 test_lanes2 test_lanes1 test_reg_lanes2 test_reg_lanes1 test_ycbcr444 full random_seeds
all: test

$(SHIM_OBJ): $(SHIM_SRC)
	@mkdir -p $(BUILD)
	gcc -c -fPIC $< -o $@

vcs_setup:
	@bash scripts/vcs_setup.sh

uvm_build: $(SHIM_OBJ)
	@mkdir -p $(UVM_TOP_DIR)
	@echo "=== VCS/UVM: uvm_top ==="
	cd $(UVM_TOP_DIR) && $(VCS) $(VCS_BASE) $(DEBUG_FLAGS) $(DUMP_FLAGS) $(UVM_OPTS) $(UVM_INC) $(UVM_COV_COMPILE) \
		-LDFLAGS "$(abspath $(SHIM_OBJ))" -o simv \
		$(TOP_PARAMS) $(abspath $(RTL_TOP_SRC)) $(abspath $(UVM_SRC)) -l vcs.log

run: uvm_build
	cd $(UVM_TOP_DIR) && ./simv +UVM_TESTNAME=$(TEST) +FSDB_NAME=wave_$(TEST).fsdb $(UVM_COV_RUN) \
		$(if $(filter 1,$(COV)),-cm_name $(TEST),) \
		$(if $(SEED),+ntb_random_seed=$(SEED),) -l sim_$(TEST).log

wave:
	@if [ ! -f $(UVM_TOP_DIR)/wave_$(TEST).fsdb ]; then \
		echo "No FSDB for $(TEST). Run first:"; \
		echo "  make run TEST=$(TEST) DUMP=1"; \
		exit 1; \
	fi
	@if [ -n "$$DISPLAY" ] || [ -n "$$WAYLAND_DISPLAY" ]; then \
		echo "Launching Verdi: $(UVM_TOP_DIR)/wave_$(TEST).fsdb"; \
		(cd $(UVM_TOP_DIR) && nohup verdi -ssf wave_$(TEST).fsdb >/dev/null 2>&1 &) ; \
	else \
		echo "FSDB: $(UVM_TOP_DIR)/wave_$(TEST).fsdb"; \
		echo "No display; open with: verdi -ssf $(UVM_TOP_DIR)/wave_$(TEST).fsdb"; \
	fi

regression: uvm_build
	BUILD=$(BUILD) COV=$(COV) SEED="$(SEED)" bash scripts/run_uvm_regression.sh

cov:
	rm -rf $(UVM_TOP_DIR)/cov.vdb $(UVM_TOP_DIR)/cov_report
	$(MAKE) COV=1 regression
	urg -dir $(UVM_TOP_DIR)/cov.vdb -report $(UVM_TOP_DIR)/cov_report -format both

cov_report:
	urg -dir $(UVM_TOP_DIR)/cov.vdb -report $(UVM_TOP_DIR)/cov_report -format both

# Enforce minimum coverage on an existing report (run `make cov` first).
cov_check:
	python3 scripts/check_coverage.py $(UVM_TOP_DIR)/cov_report

# Full coverage run + threshold gate.
cov_ci: cov cov_check

# Parameter-matrix coverage: merge the default 24-test regression with smoke
# runs of the LANES=1/2, PPC=2/4, BPC=10/12/16 and YCbCr(MISC0) builds.  Parameterised RTL
# branches (e.g. dp_tx_msa's 1/2-lane sequence builders) are only reachable in
# those builds, so a single-build report under-reports them.
COV_MATRIX_DIRS := build/cm_default build/cm_l1 build/cm_l2 \
                   build/cm_ppc2 build/cm_ppc4 \
                   build/cm_b10 build/cm_b12 build/cm_b16 build/cm_y444
COV_MATRIX_VDBS := $(addsuffix /uvm_top/cov.vdb,$(COV_MATRIX_DIRS))

cov_matrix:
	rm -rf $(COV_MATRIX_VDBS) build/cov_matrix_report
	$(MAKE) BUILD=build/cm_default COV=1 regression
	$(MAKE) BUILD=build/cm_l1  COV=1 run TEST=dp_smoke_test LANES=1
	$(MAKE) BUILD=build/cm_l2  COV=1 run TEST=dp_smoke_test LANES=2
	$(MAKE) BUILD=build/cm_ppc2 COV=1 run TEST=dp_smoke_test PPC=2
	$(MAKE) BUILD=build/cm_ppc4 COV=1 run TEST=dp_smoke_test PPC=4
	$(MAKE) BUILD=build/cm_b10 COV=1 run TEST=dp_smoke_test BPC=10 CLKS_PER_PIXEL=6
	$(MAKE) BUILD=build/cm_b12 COV=1 run TEST=dp_smoke_test BPC=12 CLKS_PER_PIXEL=8
	$(MAKE) BUILD=build/cm_b16 COV=1 run TEST=dp_smoke_test BPC=16 CLKS_PER_PIXEL=8
	$(MAKE) BUILD=build/cm_y444 COV=1 run TEST=dp_smoke_test MISC0=28
	urg -dir $(COV_MATRIX_VDBS) -report build/cov_matrix_report -format both

cov_matrix_check:
	python3 scripts/check_coverage.py build/cov_matrix_report

# Parameter-matrix coverage run + threshold gate.
cov_matrix_ci: cov_matrix cov_matrix_check

test: regression

# Optional full-frame 1920x1080 (power-on -> link training -> EDID -> one frame).
# This is a resolution build preset; the test itself is the same UVM test.
test_1080p:
	$(MAKE) run TEST=dp_smoke_test \
		H_ACTIVE=1920 V_ACTIVE=1080 H_TOTAL=2200 V_TOTAL=1125 \
		H_FP=88 H_SYNC=44 H_BP=148 V_FP=4 V_SYNC=5 V_BP=36 \
		CLKS_PER_PIXEL=4 TU_SIZE=64 VALID_ROWS=48 \
		FIFO_DEPTH=16384 RXFC_DEPTH=32768 TIMEOUT_NS=300000000

# Optional 1080p 12bpc: wide line bytes (1920*36 > 64K) exercise the MSA-driven
# line-bytes path; pixel clock slowed to satisfy the TU-pack load rate.
test_1080p_12bpc:
	$(MAKE) run TEST=dp_smoke_test \
		H_ACTIVE=1920 V_ACTIVE=1080 H_TOTAL=2200 V_TOTAL=1125 \
		H_FP=88 H_SYNC=44 H_BP=148 V_FP=4 V_SYNC=5 V_BP=36 \
		BPC=12 CLKS_PER_PIXEL=6 TU_SIZE=64 VALID_ROWS=48 \
		FIFO_DEPTH=32768 RXFC_DEPTH=32768 TIMEOUT_NS=400000000

# Optional higher-color-depth builds: exercise the 10/12/16bpc pixel
# pack/unpack paths.  The pixel clock is slowed because the pixel pack feeds
# the TU pack at one byte per core clock (1 + 3*BPC/8 clocks/pixel); the
# double-buffered TU pack does overlap line load with line emission.
test_10bpc:
	$(MAKE) run TEST=dp_smoke_test BPC=10 CLKS_PER_PIXEL=6 TIMEOUT_NS=200000000
test_12bpc:
	$(MAKE) run TEST=dp_smoke_test BPC=12 CLKS_PER_PIXEL=8 TIMEOUT_NS=200000000
test_16bpc:
	$(MAKE) run TEST=dp_smoke_test BPC=16 CLKS_PER_PIXEL=8 TIMEOUT_NS=200000000

# Randomized-test seed sweep (uses the current default build).
SEEDS ?= 1 2 3 4 5
random_seeds: uvm_build
	@for s in $(SEEDS); do \
		echo "=== dp_random_test seed $$s ==="; \
		(cd $(UVM_TOP_DIR) && ./simv +UVM_TESTNAME=dp_random_test +ntb_random_seed=$$s -l sim_random_$$s.log) || exit 1; \
		grep -q "\[DP_RESULT\] PASS" $(UVM_TOP_DIR)/sim_random_$$s.log || exit 1; \
	done

# Comprehensive validation: default 640x480 regression + 1080p(+12bpc) + 10/12/16bpc
# builds.  Each target re-elaborates with its own parameters.
full: regression test_lanes1 test_lanes2 test_ycbcr444 test_ppc2 test_ppc4 test_1080p test_1080p_12bpc test_10bpc test_12bpc test_16bpc

# MSA color-format variant: YCbCr 4:4:4, CEA range, BT.709 (MISC0[4:0]=0x1C).
# The pixel slots carry Cr,Y,Cb in this mode; only the MSA field changes.
test_ycbcr444:
	$(MAKE) run TEST=dp_smoke_test MISC0=28

# Full 24-test regression at a reduced lane count (checks the suite for
# hard-coded 4-lane assumptions).
test_reg_lanes2:
	$(MAKE) regression LANES=2
test_reg_lanes1:
	$(MAKE) regression LANES=1

# Lane-count variants: the same UVM smoke test with a 1/2-lane main link.
test_lanes2:
	$(MAKE) run TEST=dp_smoke_test LANES=2
test_lanes1:
	$(MAKE) run TEST=dp_smoke_test LANES=1

# PPC trade-off builds: 4/2 pixels per pixel clock (lower pixel clock, wider bus).
test_ppc2:
	$(MAKE) run TEST=dp_smoke_test PPC=2
test_ppc4:
	$(MAKE) run TEST=dp_smoke_test PPC=4

lint: $(SHIM_OBJ)
	@mkdir -p $(BUILD)/lint
	cd $(BUILD)/lint && $(VCS) -full64 -sverilog +lint=all -Mdir=csrc -o simv \
		-LDFLAGS "$(abspath $(SHIM_OBJ))" \
		-top dp_tx_top $(abspath $(RTL_SRC)) -l vcs.log

list_tests:
	@sed 's/^/  /' tb/uvm/top/tests.list

clean:
	rm -rf $(BUILD) build DVEfiles verdiLog vdCovLog novas.conf novas.rc
	rm -f *.log *.fsdb *.vpd *.vcd
