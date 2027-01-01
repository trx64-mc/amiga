# Benches of the Amiga 500 core

MultiCore's benches, rewritten to read this repository. One bench is one script; run it from anywhere:

    sh cores/amiga/sim/run_fb.sh

- Tools: iverilog (most benches), Verilator (`run_cpuport`, `run_mem`, `run_fuzz`, `run_l2`, `run_aga`, `run_ideal`, `run_wide`, `run_audio`, `run_pause`, `stall/run.sh`), GHDL (A1200 `sd_spi`).
  The CI images of `ci/images.env` have them (`SIM_IMAGE`); on a machine without them nothing here runs.
- The RTL a bench reads is the core's **stage**: `tools/build_core.sh amiga --stage-only` writes `build/amiga/stage` in MultiCore's tree shape
  (`cores/amiga/rtl/src/...` `host/X` for the host files, `vendor/gideon/`). `stage.sh <id>` prints it and stages it when
  missing. The benches that also build the A1200 use `cores/amiga1200/sim/stage.sh`.
- Models that are not in the foundation are in `models/`: `mig_ui_model.v` (the DDR2 controller's UI), `ddr2_model.v` and `xilinx_models.v` (DRAM and primitives),
  `avrgb/` (the A/V scan-out bench behind `run_avscan.sh`).
- Output goes to `build/` beside the script (not tracked).
- `run_fb.sh` tests the frame writer of both cores: against the one of release 0.8.0 (`fb/ref_*`), and in its loop with the registers, the flip and a slow DDR2. `fbload/run.sh` runs it on the real DDR2 controller
  and arbiter under the chip bus load of the board, `run_fbdbl.sh` behind the real beam counter in the doubled modes.
- `stall/run.sh amiga1200|amiga` (T381) measures how long the DDR2 holds the machine and why, with the whole core, the real arbiter and controller logic and the
  picture's reads and writes, under a program that works like a scrolling game (`stall/gen_game.py`, a model, not a title). It fails above 8 % and on any wrong read.
  `MEM=<file>` runs another `amiga_mem.v` under the same load.
- `run_cpuport.sh [s1|s2|s3]` (T409) checks the 68000's memory port of the A500 with a made-up program, no ROM image: 12 bells of the shared folder give 12 toggles and
  12 answers (s1); one memory request per bus cycle for reads, writes and TAS (s2); no wrong word in 2 and 4 MB fast RAM beside 4 bitplanes (s3).
  `CPU_WRAPPER=<file>` benches another `cpu_wrapper.v`; the one of v0.11.0 fails all three. The A1200 has a wrapper of its own and is not in this bench.
- `run_cfg.sh` reads the A1200's register bytes from `cores/amiga1200/sim/app_regs.txt`; nothing checks that file against the app's code.
- `run_l2.sh` with `BOOT=1 KICK=<rom> ADF=<adf>` boots a real Kickstart: you bring the files. From hard disk images, with the driver ROM: `tests/hd/run.sh`.
