# Benches of the Amiga 1200 core

Each directory is one bench with a `run.sh`; run it from anywhere:

    sh cores/amiga1200/sim/memstall/run.sh

- Tools: iverilog, Verilator (`memfuzz`, `memstall`, `wide`) and GHDL (`sd_spi`); the CI images of `ci/images.env` have them (`SIM_IMAGE`).
- The RTL a bench reads is the core's **stage**: `tools/build_core.sh amiga1200 --stage-only` writes `build/amiga1200/stage` (MultiCore's tree shape; `host/X`
  for the host files, `vendor/gideon/`). `stage.sh <id>` prints it and stages it when missing (the first stage fetches the pinned foundation: network).
  `fifo` and `floppybuf` compare the A1200's copy with the unmodified Minimig file, which they read from the foundation's block through `tools/blocks_pin.py fetch`.
- Models that are not in the foundation are in `models/` (see the A500's `cores/amiga/sim/README.md`). `motorpath` runs the A500's `run_l2.sh` with `TG68K=1`
  (the 68020 build); the A500's `run_cpu020.sh`, `run_cfg.sh` and `run_sdc.sh a1200` run the A1200 too.
- `floppybuf/synth_check.sh` needs Vivado and is run by hand (header of the script).
- `app_regs.txt` is the byte contract of the A1200's application for `cores/amiga/sim/run_cfg.sh`.
