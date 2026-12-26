# T370: the image share-emu (tests/share/emu/build.sh) with the cores' hard disk hardware (patch.py). docker build -t hd-emu tests/hd/emu
FROM share-emu
COPY patch.py /emu/hd_patch.py
RUN python3 /emu/hd_patch.py . && (nice -n 15 make -j12 > /tmp/make3.log 2>&1 || (tail -40 /tmp/make3.log; exit 1))
