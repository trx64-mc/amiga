#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# T388: the driver disk on a system without Devs/DOSDrivers, by itself in an emulator (the image share-emu, build.sh): old.sh WORK
#   WORK            a fresh folder with two files of a person's own, which are only read: kick.rom, a Kickstart 1.3 or 2.04, and wb.adf, a Workbench disk 1.2, 1.3 or 2.04
# The files of the Workbench disk become a hard disk, and its own Startup-Sequence runs. The machine is an Amiga 600 (68000, and the window's address is free there) with hard disks at the
# emulator's own controller, which every Kickstart takes. First start: everything Install has to refuse, on disks that take the place of SYS: (t2.hdf), then Install, the file commands, Install again,
# long names. Second start: the lines in the startup file have mounted it; a system with S:User-Startup; Remove. Third start: nothing is left. A last start, of the disk with
# the driver and its lines on it, on a machine without the window: nothing is loaded and nothing written there.
# The proof is in the disks, compared with their copies from before, and in the commands' words (WORK/out). The dialogs are in WORK/*.png. KEEP=1 leaves the machine running
# before the last start; LAST=1 on the folder of such a run does only the last start and looks at everything again.
# shellcheck disable=SC2016
set -e
here=$(cd "$(dirname "$0")" && pwd)
W=$(cd "$1" && pwd); N=old$$; H=$W/host; O=$W/other; L=$W/long
[ -n "$LAST" ] || [ ! -e "$W/t.hdf" ] || { echo "old.sh: $W is not a fresh folder"; exit 2; }
export MODEL=${MODEL:-A600}
E() { local what=$1; shift; sh "$here/emu.sh" "$what" $N "$W" "$@"; }
in_image() { docker run --rm --user "$(id -u):$(id -g)" -v "$W:/w" -w /w -e HOME=/tmp share-emu sh -c "$1"; }
bad=0
ok() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; bad=1; fi; }

if [ -z "$LAST" ]; then
mkdir -p "$H/many/sub" "$H/drawer" "$O" "$L" "$W/s" "$W/home" "$W/out"
echo "from the host" > "$H/hello.txt"; echo "inside" > "$H/drawer/letter"; echo "the other folder" > "$O/where"
head -c 300000 /dev/urandom > "$H/big.bin"; for i in 1 2 3 4 5 6 7 8 9; do echo $i > "$H/many/f$i"; echo $i > "$H/many/sub/g$i"; done
echo 30 > "$L/a name of thirty characters.tx"; echo 31 > "$L/a name of thirty-one characters"; echo 52 > "$L/a name that is a good deal longer than thirty chars.t"; echo short > "$L/short"
echo /w/host > "$W/ctl"
python3 -I "$here/../../../tools/share_disk.py" disk "$W/s.adf"

# the test's own commands: `Execute S:t` stands before the EndCLI of the disk's Startup-Sequence (an old shell has no >>, so every command has its own file)
cat > "$W/s/t" <<'A'
Failat 30
If NOT EXISTS SYS:b1
  Echo >SYS:b1 "1"
  Execute S:t1
  Skip end
EndIf
If NOT EXISTS SYS:b2
  Echo >SYS:b2 "2"
  Execute S:t2
  Skip end
EndIf
Execute S:t3
Lab end
A
{ echo 'Failat 30'; echo 'CD DF0:'
  for d in "full FULL:" "prot PROT:" "half HALF:" "lock LOCK:" "flop DF1:"; do printf 'Echo >DH0:go-%s "x"\nAssign SYS: %s\nInstall\nAssign SYS: DH0:\n' "${d% *}" "${d#* }"; done
  cat <<'A'
Echo >DH0:go-install "x"
Install
CD SYS:
Assign >SYS:o1-assign
Info >SYS:o1-info
Dir >SYS:o1-dir Shared:
List >SYS:o1-list Shared:
Type >SYS:o1-type Shared:hello.txt
Type >SYS:o1-mister MiSTer:hello.txt
Copy Shared:big.bin SYS:big.bin
Copy SYS:big.bin Shared:back.bin
Copy C:Copy Shared:drawer/Copy
MakeDir Shared:new
Copy S:t1 Shared:new/one
Rename Shared:new/one Shared:new/two
Rename Shared:drawer Shared:drawer2
Delete >SYS:o1-delete Shared:many ALL
Delete >SYS:o1-deldir Shared:drawer2
Echo >Shared:swap "x"
Wait 12
Dir >SYS:o1-other Shared:
Echo >Shared:back "x"
Wait 12
Echo >DH0:go-again "x"
CD DF0:
Install
CD SYS:
Echo >Shared:longnames "x"
Wait 12
Dir >SYS:o1-longdir Shared:
List >SYS:o1-longlist Shared:
MakeDir SYS:longs
Copy Shared: SYS:longs
Echo >Shared:done1 "x"
A
} > "$W/s/t1"
cat > "$W/s/t2" <<'A'
Failat 30
Dir >SYS:o2-dir Shared:
Type >SYS:o2-type Shared:hello.txt
CD DF0:
Assign SYS: USER:
FileNote USER:S/User-Startup "a note of my own"
Echo >DH0:go-user "x"
Install
Copy USER:S/User-Startup DH0:o2-user
Echo >DH0:go-userout "x"
Remove
List >DH0:o2-note USER:S
Assign SYS: DH0:
Echo >DH0:go-remove "x"
Remove
Echo >DH0:go-notthere "x"
Remove
Echo >Shared:done2 "x"
A
cat > "$W/s/t3" <<'A'
Failat 30
Wait 8
Assign >SYS:o3-assign
Info >SYS:o3-info
Echo >SYS:done3 "x"
A
printf 'Echo "a disk of its own"\nEcho "no end of line"' > "$W/s/plain"
printf ';BEGIN TRX64 shared folder\nEcho "half a block"\n' > "$W/s/half"
printf 'FailAt 21\nIf EXISTS S:User-Startup\n  Execute S:User-Startup\nEndIf\nEndCLI\n' > "$W/s/user20"
printf 'Assign WORK: SYS:\nQuit\n' > "$W/s/user"
# the disks: t.hdf the system; t2.hdf small ones, each with one thing Install has to notice; t3.hdf write protected; f.adf a floppy
cat > "$W/s/mk.sh" <<'A'
set -e
mkdir wb; xdftool wb.adf unpack wb; mv wb/*/ wb/x
python3 - <<P
import os, re
d = "wb/x"
s = next(os.path.join(d, x) for x in os.listdir(d) if x.lower() == "s")
f = next(os.path.join(s, x) for x in os.listdir(s) if x.lower() == "startup-sequence")
t = open(f, "rb").read()
at = [m.start() for m in re.finditer(rb"(?im)^[ \t]*end(cli|shell)\b", t)]
at = at[-1] if at else len(t)
open("s/startup", "wb").write(t[:at] + b"Execute S:t\n" + t[at:])
os.remove(f)
P
rdbtool t.hdf create size=30Mi + init + add size=100% name=DH0 dostype=ofs bootable=true pri=10
xdftool t.hdf open part=0 + format System ofs
S=$(ls wb/x | grep -ix s)
for f in wb/x/*; do xdftool t.hdf open part=0 + write "$f"; done
xdftool t.hdf open part=0 + write s/startup $S/Startup-Sequence + write s/t $S/t + write s/t1 $S/t1 + write s/t2 $S/t2 + write s/t3 $S/t3
rdbtool t2.hdf create size=20Mi + init + add size=20% name=FULL dostype=ofs + add size=20% name=HALF dostype=ofs + add size=20% name=LOCK dostype=ofs + add size=20% name=USER dostype=ofs
small() { xdftool $1 open part=$2 + format $3 ofs + makedir S + makedir L + makedir C + write "$4" S/Startup-Sequence; }
small t2.hdf 0 Full s/plain; small t2.hdf 1 Half s/half; small t2.hdf 2 Lock s/plain; small t2.hdf 3 User s/user20
xdftool t2.hdf open part=2 + protect S/Startup-Sequence r; xdftool t2.hdf open part=3 + write s/user S/User-Startup + protect S/User-Startup srwed
free=$(xdftool t2.hdf open part=0 + info | sed -n "s/^free: *\([0-9]*\).*/\1/p"); head -c $(( (free - free / 60 + 5) * 488 )) /dev/zero > s/fill; xdftool t2.hdf open part=0 + write s/fill fill + info
rdbtool t3.hdf create size=4Mi + init + add size=100% name=PROT dostype=ofs; small t3.hdf 0 Prot s/plain
xdftool f.adf create + format Floppy ofs + makedir S + makedir L + write s/plain S/Startup-Sequence
A
in_image 'sh s/mk.sh' > "$W/mk.log" 2>&1 || { tail -20 "$W/mk.log"; exit 1; }
for f in t t2 t3; do cp "$W/$f.hdf" "$W/$f.before"; done; cp "$W/f.adf" "$W/f.before"

fi
IMG=t.hdf; have() { in_image "xdftool $IMG open part=0 + read $1 out/$1" > /dev/null 2>&1; }          # the Amiga is at that place: its file is in the image
at() { local t=0; until have "$1"; do sleep 2; t=$((t + 1)); [ $t -lt 90 ] || { E shot "stuck-$1"; echo "FAIL the Amiga did not come to $1"; exit 1; }; done; sleep 6; }
yes() { E do "hold 102" "wait 3" "key 52" "wait 3" "free 102" > /dev/null; }                   # left Amiga and V: the left button; and B: the right one, or the only one
no() { E do "hold 102" "wait 3" "key 53" "wait 3" "free 102" > /dev/null; }
until_host() { local t=0; while [ ! -e "$1" ] && [ $t -lt "$2" ]; do sleep 1; t=$((t + 1)); done; [ -e "$1" ] || { E shot stuck; echo "FAIL the Amiga did not write $1"; exit 1; }; }
if [ -z "$LAST" ]; then
trap '[ -n "$KEEP" ] || E stop > /dev/null 2>&1 || true' EXIT
E start --hard_drive_0=/w/t.hdf --hard_drive_0_type=rdb --hard_drive_0_controller=uae --hard_drive_1=/w/t2.hdf --hard_drive_1_type=rdb --hard_drive_1_controller=uae \
  --hard_drive_2=/w/t3.hdf --hard_drive_2_type=rdb --hard_drive_2_controller=uae --hard_drive_2_read_only=1 --fast_memory=4096 --floppy_drive_count=2 > /dev/null
sleep 12; E do "df 0 /w/s.adf" "df 1 /w/f.adf" > /dev/null
for d in full prot half lock flop; do at "go-$d"; E shot "refuse-$d"; no; done
at go-install; E shot install1; yes; sleep 12; E shot install2; no
until_host "$H/swap" 300; echo /w/other > "$W/ctl"; until_host "$O/back" 120; echo /w/host > "$W/ctl"
at go-again; E shot again1; yes; sleep 10; E shot again2; no
until_host "$H/longnames" 120; echo /w/long > "$W/ctl"; until_host "$L/done1" 200; echo /w/host > "$W/ctl"
sleep 4; E shot first; E do "df 0" "df 1" reset > /dev/null; sleep 12; E do "df 0 /w/s.adf" > /dev/null
at go-user; E shot user1; yes; sleep 10; E shot user2; no; at go-userout; E shot userout1; yes; sleep 10; no
at go-remove; E shot remove1; yes; sleep 10; E shot remove2; no; at go-notthere; E shot notthere; no
until_host "$H/done2" 120; sleep 4; E do "df 0" reset > /dev/null
at done3; E shot third
[ -n "$KEEP" ] && { echo "the machine $N runs on"; exit 0; }
E stop; trap - EXIT; mv "$W/ctl.log" "$W/ctl-1.log"
fi
cp "$W/t.hdf" "$W/t4.hdf"; IMG=t4.hdf; trap 'E stop > /dev/null 2>&1 || true' EXIT
printf ';BEGIN TRX64 shared folder\nIf EXISTS SYS:L/trxshare-handler\n  SYS:L/trxshare-handler\nEndIf\n;END TRX64 shared folder\n' > "$W/s/lines"
in_image 'set -e; xdftool s.adf read Files/trxshare-handler s/handler; S=$(ls wb/x | grep -ix s); L=$(ls wb/x | grep -ix l); cat s/lines s/startup > s/startup2
xdftool t4.hdf open part=0 + delete done3 + delete o3-assign + delete $S/Startup-Sequence + write s/startup2 $S/Startup-Sequence + write s/handler $L/trxshare-handler' > /dev/null
SHARE_OFF=1 E start --hard_drive_0=/w/t4.hdf --hard_drive_0_type=rdb --hard_drive_0_controller=uae --fast_memory=4096 > /dev/null
at done3; E shot another; E stop; trap - EXIT

in_image 'xdftool t4.hdf open part=0 + read o3-assign out/o4-assign + read L/trxshare-handler out/o4-handler; for f in o1-assign o1-info o1-dir o1-list o1-type o1-mister o1-delete o1-deldir o1-other o1-longdir o1-longlist o2-dir o2-type o2-user o2-note o3-assign o3-info big.bin; do xdftool t.hdf open part=0 + read $f out/$f; done
rm -rf ./before ./after
for i in t t2 t3; do for w in before after; do f=$i.before; [ $w = after ] && f=$i.hdf; for p in 0 1 2 3; do mkdir -p $w; xdftool $f open part=$p + unpack $w/$i-$p; done; done; done' > "$W/read.log" 2>&1 || true
# the files of an unpacked partition with their sums and, from amitools' list beside it, their protection bits and comments; without what the test itself and Execute (T/Command-...) write
tree() { (cd "$W/$1" && find . -type f | grep -vE '/o[123]-|/go-|/b[12]$|/done3$|/big\.bin$|/longs/|/[tT]/Command-' | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$(shasum < "$f" | cut -c1-40)" "$f"; done
  grep -hi "startup" "../${1#*/}.xdfmeta" | sed 's/,.*//' | LC_ALL=C sort); }
block=$(printf ';BEGIN TRX64 shared folder\nIf EXISTS SYS:L/trxshare-handler\n  SYS:L/trxshare-handler\nEndIf\n;END TRX64 shared folder\nx')
ok "full, write protected, half a block, a protected startup file: nothing on these disks changed" '[ -s "$W/before/t2-0/S/Startup-Sequence" ] && (for p in t2-0 t2-1 t2-2 t3-0; do diff <(tree before/$p) <(tree after/$p) || exit 1; done)'
ok "a floppy as the system disk: nothing changed" 'cmp "$W/f.adf" "$W/f.before"'
ok "Install: the volume is there at once" 'grep -qi "hello.txt" "$W/out/o1-dir" && grep -q "from the host" "$W/out/o1-type" && grep -q "from the host" "$W/out/o1-mister"'
ok "300 KB there and back" 'cmp "$H/big.bin" "$H/back.bin" && cmp "$H/big.bin" "$W/out/big.bin"'
ok "make, copy, rename, delete with a drawer full of files" '[ -s "$H/new/two" ] && [ ! -e "$H/new/one" ] && [ ! -e "$H/many" ] && [ -s "$H/drawer2/letter" ] && [ -s "$H/drawer2/Copy" ]'
ok "another folder without a reset" 'grep -q where "$W/out/o1-other"'
ok "the second start: mounted by the startup file" 'grep -qi "hello.txt" "$W/out/o2-dir" && grep -q "from the host" "$W/out/o2-type"'
ok "a system that runs S:User-Startup: the lines are in there, on top" '[ "$(cat "$W/out/o2-user"; echo x)" = "${block%x}$(cat "$W/s/user")
x" ]'
ok "Remove: every file of the system disk as before, no other one" 'diff <(tree before/t-0) <(tree after/t-0) && [ "$(tree before/t-0 | wc -l)" -gt 60 ]'
ok "Remove: S:User-Startup and its disk as before, its protection bits and its comment too" 'grep -q "a note of my own" "$W/out/o2-note" && diff <(tree before/t2-3) <(tree after/t2-3)'
ok "the third start knows no SHARE:, Shared: or MiSTer:" '[ -s "$W/out/o3-assign" ] && ! grep -qi "share\|mister" "$W/out/o3-assign" "$W/out/o3-info"'
ok "another machine with the driver on its disk: it starts, no SHARE:, not one write to the window" '[ -s "$W/out/o4-handler" ] && [ -s "$W/out/o4-assign" ] && ! grep -qi "share\|mister" "$W/out/o4-assign" && [ -e "$W/ctl.log" ] && ! grep -q write "$W/ctl.log"'
if [ $bad = 0 ]; then echo "PASS old.sh"; else echo "FAIL old.sh"; exit 1; fi
