# T362: FS-UAE with the shared folder's window at $DD4000, served by the real cores/amiga/app/lib/amiga_share.cc. Build it with build.sh (the context holds the sources it copies).
FROM debian:trixie-slim
RUN echo "deb-src http://deb.debian.org/debian trixie main contrib" > /etc/apt/sources.list.d/src.list && apt-get update && apt-get install -y --no-install-recommends gcc-m68k-linux-gnu python3 ca-certificates xvfb x11-apps imagemagick xdotool build-essential dpkg-dev && apt-get build-dep -y fs-uae && mkdir /src && cd /src && apt-get source fs-uae
RUN apt-get install -y --no-install-recommends python3-pip && pip install --break-system-packages amitools==0.8.1
WORKDIR /src/fs-uae-3.1.66
RUN ./configure --disable-jit > /tmp/configure.log 2>&1 || (tail -40 /tmp/configure.log; exit 1)
RUN nice -n 15 make -j12 > /tmp/make.log 2>&1 || (tail -40 /tmp/make.log; exit 1)
COPY patch.py uae_hook.cpp share_window.h /emu/
COPY sdk /emu/sdk
COPY lib share_window.cc /emu/lib/
RUN python3 /emu/patch.py . && cp /emu/uae_hook.cpp /emu/share_window.h src/ \
 && for f in amiga_share share_window; do g++ -std=gnu++11 -O1 -Wall -Wno-unused-function -I/emu/lib -I/emu/sdk/inc/coreapp/src -I/emu/sdk/inc/uicore -I/emu/sdk/tests -c /emu/lib/$f.cc -o /emu/$f.o || exit 1; done \
 && for f in folderhd folderhd_fold amiga_ffs; do g++ -std=gnu++11 -O1 -w -I/emu/sdk/inc/coreapp/src -I/emu/sdk/inc/uicore -c /emu/sdk/src/$f.cc -o /emu/$f.o || exit 1; done \
 && echo '#include "uae_hook.cpp"' >> src/keybuf.cpp \
 && echo 'fs_uae_LDADD += /emu/share_window.o /emu/amiga_share.o /emu/folderhd.o /emu/folderhd_fold.o /emu/amiga_ffs.o' >> Makefile \
 && (nice -n 15 make -j12 > /tmp/make2.log 2>&1 || (tail -40 /tmp/make2.log; exit 1))
