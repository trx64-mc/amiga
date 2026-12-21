# Benches of the Amiga 500 core

MultiCore's benches, rewritten to read this repository. One bench is one script; run it from anywhere:

    sh cores/amiga/sim/run_fbstall.sh

- Tools: iverilog (most benches), Verilator (`run_mem`, `run_fuzz`, `run_l2`, `run_aga`, `run_ideal`, `run_wide`, `run_audio`, `run_pause`), GHDL (A1200 `sd_spi`).
  The CI images of `ci/images.env` have them (`SIM_IMAGE`); on a machine without them nothing here runs.
- The RTL a bench reads is the core's **stage**: `tools/build_core.sh amiga --stage-only` writes `build/amiga/stage` in MultiCore's tree shape
  (`cores/amiga/rtl/src/...` from the foundation's blocks, `host/X` for the host files, `vendor/gideon/`). `stage.sh <id>` prints it and stages it when
  missing (the first stage fetches the pinned foundation, so it needs the network). The benches that also build the A1200 use `cores/amiga1200/sim/stage.sh`.
- Models that are not in the foundation are in `models/`: `mig_ui_model.v` (the DDR2 controller's UI), `ddr2_model.v` and `xilinx_models.v` (DRAM and primitives),
  `avrgb/` (the A/V scan-out bench behind `run_avscan.sh`).
- Output goes to `build/` beside the script (not tracked). `run_fbeq.sh` compares the frame writer with `fbeq_base/`, MultiCore's file before the motion-adaptive weave.
- `run_cfg.sh` reads the A1200's register bytes from `cores/amiga1200/sim/app_regs.txt`; nothing checks that file against the app's code.
- `run_l2.sh` with `BOOT=1 KICK=<rom> ADF=<adf>` boots a real Kickstart: you bring the files.
