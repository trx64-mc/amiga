#!/bin/sh
# T344: the DBLPAL test picture of gen_dblpal.py (640 x 432, one 28 MHz tick a pixel) through the whole machine of the Amiga 1200 core: every pixel of the frame buffer is the picture's,
# in the middle of 720 x 540. The same code is on the test disk for the board (gen_dblpal.py adf).
here=$(cd "$(dirname "$0")" && pwd)
MODE=dblpal TG68K=1 NOPIC=1 CHS_INIT=16 MEM_INIT=3 HDF_SECT=1 WINCHK=4 FRAMES=${FRAMES:-13} OUT_SUFFIX=dblpal sh "$here/run_l2.sh" > "$here/build/dblpal.log" 2>&1
grep "^dblpal" "$here/build/dblpal.log"
python3 "$here/gen_dblpal.py" check "$here/build/l2dblpal/img_344.ppm"
