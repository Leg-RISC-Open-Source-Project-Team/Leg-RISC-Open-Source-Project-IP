# ==============================================================================
# Leg RISC Open Source Project — Top-Level Portable Build, Lint & Smoke Sim
# Zero hardcoded local paths: all tools are discovered from PATH.
# ==============================================================================

VERILATOR ?= verilator
CORE      ?= radix-embedded0
BUILD_DIR ?= build

# Common shared RTL packages/units
E3_RTL    := cores/radix-embedded3/rtl
SCU_RTL   := cores/leg-scu/rtl
M9_RTL    := cores/radix-max9/rtl

COMMON_SV := \
	$(E3_RTL)/legv7_pkg.sv \
	$(E3_RTL)/legv7_alu_shifter.sv \
	$(E3_RTL)/legv7_a32_decoder.sv \
	$(E3_RTL)/legv7_t32_decoder.sv

# Per-IP RTL lists, top modules & testbenches
RTL_leg-scu := \
	$(SCU_RTL)/leg_scu.sv
TOP_leg-scu := leg_scu
TB_leg-scu  := cores/leg-scu/tb/tb_leg_scu.sv
TBTOP_leg-scu := tb_leg_scu

RTL_leg-fabric-mc := \
	$(COMMON_SV) \
	$(E3_RTL)/embedded3_core.sv \
	$(E3_RTL)/radix_embedded3_core.sv \
	cores/leg-fabric-mc/rtl/leg_fabric_mc.sv \
	cores/leg-fabric-mc/rtl/radix_embedded3_mc_cluster.sv
TOP_leg-fabric-mc := radix_embedded3_mc_cluster
TB_leg-fabric-mc  := cores/leg-fabric-mc/tb/tb_e3_multicore.sv
TBTOP_leg-fabric-mc := tb_e3_multicore

RTL_radix-embedded0 := \
	$(COMMON_SV) \
	cores/radix-embedded0/rtl/radix_embedded0_core.sv \
	cores/radix-embedded0/rtl/radix_embedded0_mcu_soc.sv
TOP_radix-embedded0 := radix_embedded0_mcu_soc
TB_radix-embedded0  := cores/radix-embedded0/tb/tb_radix_embedded0.sv
TBTOP_radix-embedded0 := tb_radix_embedded0

RTL_radix-embedded0plus := \
	$(COMMON_SV) \
	cores/leg-fabric-mc/rtl/leg_fabric_mc.sv \
	cores/radix-embedded0plus/rtl/radix_embedded0plus_core.sv \
	cores/radix-embedded0plus/rtl/radix_embedded0plus_dual_mcu_soc.sv
TOP_radix-embedded0plus := radix_embedded0plus_dual_mcu_soc
TB_radix-embedded0plus  := cores/radix-embedded0plus/tb/tb_radix_embedded0plus.sv
TBTOP_radix-embedded0plus := tb_radix_embedded0plus

RTL_radix-embedded3 := \
	$(COMMON_SV) \
	$(E3_RTL)/embedded3_core.sv \
	$(E3_RTL)/radix_embedded3_core.sv \
	$(E3_RTL)/embedded3_soc.sv \
	$(E3_RTL)/embedded3_mcu_soc.sv
TOP_radix-embedded3 := embedded3_mcu_soc
TB_radix-embedded3  := cores/radix-embedded3/tb/tb_embedded3.sv
TBTOP_radix-embedded3 := tb_embedded3

RTL_radix-rt4 := \
	cores/radix-rt4/rtl/legv7_pkg.sv \
	cores/radix-rt4/rtl/legv7_alu_shifter.sv \
	cores/radix-rt4/rtl/legv7_a32_decoder.sv \
	cores/radix-rt4/rtl/legv7_t32_decoder.sv \
	cores/radix-rt4/rtl/rt4_core.sv \
	cores/radix-rt4/rtl/radix_rt4_core.sv \
	cores/radix-rt4/rtl/rt4_soc.sv
TOP_radix-rt4 := rt4_soc
TB_radix-rt4  := cores/radix-rt4/tb/tb_rt4.sv
TBTOP_radix-rt4 := tb_rt4

RTL_radix-max0 := \
	$(COMMON_SV) \
	$(M9_RTL)/legv7_vfp_unit.sv \
	cores/radix-max0/rtl/radix_max0_a32_decoder.sv \
	cores/radix-max0/rtl/radix_max0_core.sv \
	cores/radix-max0/rtl/radix_max0_cluster.sv
TOP_radix-max0 := radix_max0_cluster
TB_radix-max0  := cores/radix-max0/tb/tb_radix_max0.sv
TBTOP_radix-max0 := tb_radix_max0

RTL_radix-max0-performance := \
	$(COMMON_SV) \
	$(SCU_RTL)/leg_scu.sv \
	cores/radix-max0-performance/rtl/radix_max0_perf_vfp.sv \
	cores/radix-max0-performance/rtl/radix_max0_perf_dual_decoder.sv \
	cores/radix-max0-performance/rtl/radix_max0_perf_core.sv \
	cores/radix-max0-performance/rtl/radix_max0_perf_cluster.sv
TOP_radix-max0-performance := radix_max0_perf_cluster
TB_radix-max0-performance  := cores/radix-max0-performance/tb/tb_radix_max0_perf_dual.sv
TBTOP_radix-max0-performance := tb_radix_max0_perf_dual

RTL_radix-max9 := \
	$(M9_RTL)/legv7_pkg.sv \
	$(M9_RTL)/legv7_alu_shifter.sv \
	$(M9_RTL)/legv7_a32_decoder.sv \
	$(M9_RTL)/legv7_t32_decoder.sv \
	$(M9_RTL)/legv7_vfp_unit.sv \
	$(M9_RTL)/max9_core.sv \
	$(M9_RTL)/radix_max9_core.sv \
	$(M9_RTL)/max9_soc.sv
TOP_radix-max9 := max9_soc
TB_radix-max9  := cores/radix-max9/tb/tb_max9.sv
TBTOP_radix-max9 := tb_max9

RTL_leg-soc-rt4-e3 := \
	$(COMMON_SV) \
	$(E3_RTL)/embedded3_core.sv \
	$(E3_RTL)/radix_embedded3_core.sv \
	cores/radix-rt4/rtl/rt4_core.sv \
	cores/radix-rt4/rtl/radix_rt4_core.sv \
	cores/leg-soc-rt4-e3/rtl/leg_soc_rt4_e3.sv
TOP_leg-soc-rt4-e3 := leg_soc_rt4_e3
TB_leg-soc-rt4-e3  := cores/leg-soc-rt4-e3/tb/tb_leg_soc_rt4_e3.sv
TBTOP_leg-soc-rt4-e3 := tb_leg_soc_rt4_e3

RTL_leg-soc-biglittle := \
	$(COMMON_SV) \
	$(SCU_RTL)/leg_scu.sv \
	cores/radix-max0-performance/rtl/radix_max0_perf_vfp.sv \
	cores/radix-max0-performance/rtl/radix_max0_perf_dual_decoder.sv \
	cores/radix-max0-performance/rtl/radix_max0_perf_core.sv \
	cores/leg-soc-biglittle/rtl/leg_soc_biglittle.sv
TOP_leg-soc-biglittle := leg_soc_biglittle
TB_leg-soc-biglittle  := cores/leg-soc-biglittle/tb/tb_leg_soc_biglittle.sv
TBTOP_leg-soc-biglittle := tb_leg_soc_biglittle

ALL_CORES := \
	leg-scu \
	leg-fabric-mc \
	radix-embedded0 \
	radix-embedded0plus \
	radix-embedded3 \
	radix-rt4 \
	radix-max0 \
	radix-max0-performance \
	radix-max9 \
	leg-soc-rt4-e3 \
	leg-soc-biglittle

# Non-fatal style warnings suppressed so lint strictly catches syntax/elaboration/type errors
VERILATOR_LINT_FLAGS ?= --lint-only --sv -Wno-lint -Wno-TIMESCALEMOD -Wno-UNOPTFLAT
VERILATOR_SIM_FLAGS  ?= --binary --timing --sv -j 0 -Wno-lint -Wno-TIMESCALEMOD -Wno-UNOPTFLAT

.PHONY: help check-verilator lint sim clean

help:
	@echo "Leg RISC Open Source Project — Portable Build & Verification Makefile"
	@echo ""
	@echo "Targets:"
	@echo "  make help                 Show this help message"
	@echo "  make lint                 Run Verilator syntax/elaboration lint on all IP modules"
	@echo "  make sim [CORE=<name>]    Run Verilator smoke simulation (default: CORE=radix-embedded0)"
	@echo "  make clean                Remove build and simulation artifacts"
	@echo ""
	@echo "Supported CORE values:"
	@for c in $(ALL_CORES); do echo "  - $$c"; done
	@echo ""
	@echo "Examples:"
	@echo "  make lint"
	@echo "  make sim"
	@echo "  make sim CORE=leg-scu"
	@echo "  make sim CORE=leg-soc-biglittle"

check-verilator:
	@command -v $(VERILATOR) >/dev/null 2>&1 || { \
		echo "[ERROR] '$(VERILATOR)' not found in PATH."; \
		echo "  Ubuntu/Debian : sudo apt-get update && sudo apt-get install -y verilator"; \
		echo "  macOS         : brew install verilator"; \
		echo "  Windows       : install via WSL2 Ubuntu or MSYS2 (pacman -S mingw-w64-ucrt-x86_64-verilator)"; \
		exit 1; \
	}

lint: check-verilator
	@set -e; \
	for c in $(ALL_CORES); do \
		echo "=== [LINT] $$c ==="; \
		$(MAKE) --no-print-directory _lint-one CORE=$$c; \
	done; \
	echo "[PASS] All $(words $(ALL_CORES)) IP modules passed Verilator lint!"

_lint-one:
	@if [ -z "$(RTL_$(CORE))" ]; then \
		echo "[ERROR] Unknown CORE='$(CORE)'. Run 'make help' to list supported cores."; \
		exit 1; \
	fi
	@$(VERILATOR) $(VERILATOR_LINT_FLAGS) --top-module $(TOP_$(CORE)) $(RTL_$(CORE))

sim: check-verilator
	@if [ -z "$(RTL_$(CORE))" ]; then \
		echo "[ERROR] Unknown CORE='$(CORE)'. Run 'make help' to list supported cores."; \
		exit 1; \
	fi
	@echo "=== [SIM] Building $(CORE) ($(TBTOP_$(CORE))) with Verilator ==="
	@mkdir -p $(BUILD_DIR)/$(CORE)
	@$(VERILATOR) $(VERILATOR_SIM_FLAGS) \
		--Mdir $(BUILD_DIR)/$(CORE)/obj_dir \
		--top-module $(TBTOP_$(CORE)) \
		-o V$(TBTOP_$(CORE)) \
		$(RTL_$(CORE)) $(TB_$(CORE))
	@echo "=== [SIM] Running $(CORE) smoke test ==="
	@cd cores/$(CORE) && ../../$(BUILD_DIR)/$(CORE)/obj_dir/V$(TBTOP_$(CORE))

clean:
	@rm -rf $(BUILD_DIR)
	@find cores -maxdepth 3 \( -name "xsim.dir" -o -name "*.pb" -o -name "*.jou" -o -name "*.log" -o -name "obj_dir" \) -exec rm -rf {} + 2>/dev/null || true
	@echo "[OK] Cleaned build and simulation artifacts."
