#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# T362: ordinary commands of a real AmigaOS on the shared folder, by themselves in an emulator (the image share-emu, build.sh): safe.sh WORK
#   WORK/kick.rom   a Kickstart 3.1 of the A1200, WORK/os.hdf a hard disk image with AmigaOS 3.1 in its first partition, named DH0 (a person's own files; the image is only read by the scripts)
# With MODEL=A600 CTRL=uae and a Kickstart 2.04 as kick.rom: the way of a Workbench 2.1 on it (T388, #537), with the commands of 3.1; C:Mount finds Devs/DOSDrivers there.
# The machine starts from a small disk made here (WORK/t.hdf) and uses the commands of DH0:. Three starts: Install over another driver's SHARE, the file commands, another folder, a file held open;
# a warm reset with that file open; Remove that fails, and once more; a start without the driver. What the commands said is in WORK/o1, o2, o3; the requests are in WORK/ctl.log.
set -e
here=$(cd "$(dirname "$0")" && pwd)
W=$(cd "$1" && pwd); N=safe$$; H=$W/host; O=$W/other
E() { local what=$1; shift; sh "$here/emu.sh" "$what" $N "$W" "$@"; }
in_image() { docker run --rm --user "$(id -u):$(id -g)" -v "$W:/w" -w /w share-emu sh -c "$1"; }
bad=0
ok() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; bad=1; fi; }

rm -rf "$H" "$O" "$W/s" "$W"/o[123] "$W"/ctl* "$W"/t.hdf "$W"/user "$W"/*.png; mkdir -p "$H/many/sub1" "$H/many/sub2/deep" "$H/drawer" "$O" "$W/s" "$W/home"
echo "from the host" > "$H/hello.txt"; echo "inside" > "$H/drawer/letter"; echo "the other folder" > "$O/where"
head -c 1500000 /dev/urandom > "$H/big.bin"
for i in $(seq 1 60); do echo $i > "$H/many/file$i"; done; for i in $(seq 1 12); do echo $i > "$H/many/sub1/a$i"; echo $i > "$H/many/sub2/b$i"; echo $i > "$H/many/sub2/deep/c$i"; done
echo /w/host > "$W/ctl"
python3 -I "$here/../../../tools/share_disk.py" disk "$W/s.adf"

cat > "$W/s/startup-sequence" <<'A'
DH0:C/Failat 30
DH0:C/Assign C: DH0:C
Assign LIBS: DH0:Libs ADD
MakeDir RAM:T RAM:ENV
Assign T: RAM:T
Assign ENV: RAM:ENV
If EXISTS DEVS:DOSDrivers/SHARE
  C:Mount >NIL: DEVS:DOSDrivers/SHARE
EndIf
LoadWB
If NOT EXISTS SYS:st1
  Echo >SYS:st1 "1"
  Execute S:boot1
Else
  If NOT EXISTS SYS:st2
    Echo >SYS:st2 "2"
    Execute S:boot2
  Else
    Execute S:boot3
  EndIf
EndIf
A
echo "/* another driver */" > "$W/s/other"
cat > "$W/s/boot1" <<'A'
Failat 30
Copy S:other DEVS:DOSDrivers/SHARE
Copy S:other DEVS:DOSDrivers/SHARE.info
CD DF0:
DH0:C/Assign C: RAM:T
Install
DH0:C/Assign C: DH0:C
Echo >SYS:o1 "== without C:Mount"
List >>SYS:o1 DEVS:DOSDrivers NOHEAD
List >>SYS:o1 L: NOHEAD
Install
CD SYS:
Echo >>SYS:o1 "== installed"
List >>SYS:o1 DEVS:DOSDrivers NOHEAD
List >>SYS:o1 L: NOHEAD
Echo >>SYS:o1 "== copy"
Type >>SYS:o1 Shared:hello.txt
Copy >>SYS:o1 Shared:big.bin RAM:big.bin
Copy >>SYS:o1 RAM:big.bin Shared:back.bin
Copy >>SYS:o1 C:Copy Shared:drawer/Copy
Delete >>SYS:o1 RAM:big.bin
Echo >>SYS:o1 "== delete all"
Delete >NIL: Shared:many/#? ALL
Delete >>SYS:o1 Shared:many
Echo >>SYS:o1 "== rename"
Rename >>SYS:o1 Shared:hello.txt Shared:HELLO.txt
Rename >>SYS:o1 Shared:drawer Shared:drawer/x
Rename >>SYS:o1 Shared:drawer Shared:drawer2
List >>SYS:o1 Shared: NOHEAD
Echo >>SYS:o1 "== another folder"
CD Shared:drawer2
Echo >Shared:swap "x"
Wait 15
List >>SYS:o1 NOHEAD
CD SYS:
List >>SYS:o1 Shared: NOHEAD
Echo >Shared:back "x"
Wait 15
Type >>SYS:o1 Shared:drawer2/letter
Echo >>SYS:o1 "== held"
Run >NIL: Wait >Shared:held.txt 900
Wait 3
Copy >>SYS:o1 S:other Shared:held.txt
Delete >>SYS:o1 Shared:held.txt
Rename >>SYS:o1 Shared:held.txt Shared:free.txt
Copy SYS:o1 Shared:o1
Echo >Shared:done1 "x"
A
cat > "$W/s/boot2" <<'A'
Failat 30
Wait 5
Echo >SYS:o2 "== after the reset"
Copy >>SYS:o2 S:other Shared:held.txt
Type >>SYS:o2 Shared:held.txt
Delete >>SYS:o2 Shared:held.txt
Info >>SYS:o2 SHARE:
Echo >>SYS:o2 "== remove"
Protect DEVS:DOSDrivers/SHARE.info SUB d
CD DF0:
Remove
List >>SYS:o2 DEVS:DOSDrivers NOHEAD
List >>SYS:o2 L: NOHEAD
Protect DEVS:DOSDrivers/SHARE.info ADD d
Echo >>SYS:o2 "== remove again"
Remove
CD SYS:
List >>SYS:o2 DEVS:DOSDrivers NOHEAD
List >>SYS:o2 L: NOHEAD
Type >>SYS:o2 DEVS:DOSDrivers/SHARE
Copy SYS:o2 Shared:o2
Echo >Shared:done2 "x"
A
cat > "$W/s/boot3" <<'A'
Failat 30
Wait 3
Echo >SYS:o3 "== without the driver"
Assign >>SYS:o3 EXISTS Shared:
Assign >>SYS:o3 EXISTS MiSTer:
Echo >>SYS:o3 "== end"
A
# the system was an older one when the driver came (T388): its lines are in a startup file, and Install takes them out when it writes the entry
printf 'Echo "mine"\n' > "$W/s/user"
{ printf ';BEGIN TRX64 shared folder\nIf EXISTS SYS:L/trxshare-handler\n  SYS:L/trxshare-handler\nEndIf\n;END TRX64 shared folder\n'; cat "$W/s/user"; } > "$W/s/user-lines"
in_image 'rdbtool t.hdf create size=30Mi + init + add size=100% name=TB dostype=ffs bootable=true pri=5 && xdftool t.hdf open part=0 + format TestBoot ffs + makedir S + makedir L + makedir Devs + makedir Devs/DOSDrivers \
    + write s/startup-sequence S/startup-sequence + write s/boot1 S/boot1 + write s/boot2 S/boot2 + write s/boot3 S/boot3 + write s/other S/other + write s/user-lines S/User-Startup' > "$W/mk.log" 2>&1 || { cat "$W/mk.log"; exit 1; }

# the dialogs of Install and Remove: left Amiga and V is their left button. Until the host sees FILE; at most SECONDS
answer() { local t=0; while [ ! -e "$1" ] && [ $t -lt "$2" ]; do E do "hold 102" "wait 3" "key 52" "wait 3" "free 102" > /dev/null; sleep 3; t=$((t + 4)); [ ! -e "$H/swap" ] || { rm -f "$H/swap"; echo /w/other > "$W/ctl"; }
    [ ! -e "$O/back" ] || { rm -f "$O/back"; echo /w/host > "$W/ctl"; }; done; [ -e "$1" ]; }
trap 'E stop > /dev/null 2>&1 || true' EXIT
E start --hard_drive_0=/w/os.hdf --hard_drive_0_type=rdb --hard_drive_0_controller=${CTRL:-ide0} --hard_drive_1=/w/t.hdf --hard_drive_1_type=rdb --hard_drive_1_controller=${CTRL:-ide1} --fast_memory=8192 --floppy_drive_0=/w/s.adf > /dev/null
sleep 20
answer "$H/done1" 400 || { E shot stuck1; echo "FAIL the first start did not come to its end"; exit 1; }
sleep 3; E shot first; cp "$H/o1" "$W/o1"
E do reset > /dev/null
answer "$H/done2" 300 || { E shot stuck2; echo "FAIL the second start did not come to its end"; exit 1; }
sleep 3; E shot second; cp "$H/o2" "$W/o2"
E do reset > /dev/null; sleep 45; E shot third
E stop; trap - EXIT
in_image 'xdftool t.hdf open part=0 + read o3 o3 + read S/User-Startup user' > /dev/null

part() { sed -n "/^== $2\$/,/^== /p" "$W/$1"; }
ok "Install without C:Mount changes nothing (T388)" 'part o1 "without C:Mount" | grep -q "^SHARE.info" && ! part o1 "without C:Mount" | grep -q "trxshare-handler\|SHARE.old"'
ok "Install takes the lines of an older system out of the startup file (T388)" 'cmp "$W/user" "$W/s/user"'
ok "Install keeps another driver's SHARE" 'part o1 installed | grep -q "^SHARE.old" && part o1 installed | grep -q "^trxshare-handler"'
ok "a file of the host is read, 1.5 MB go there and back" 'part o1 copy | grep -q "from the host" && cmp "$H/big.bin" "$H/back.bin"'
ok "a file of the Amiga arrives" 'in_image "test \$(stat -c %s host/drawer2/Copy) -gt 1000"'
ok "delete ALL leaves nothing, and the drawer goes" '[ ! -e "$H/many" ]'
ok "rename: only the case" '[ -e "$H/HELLO.txt" ] && ! ls "$H" | grep -qx hello.txt'
ok "rename: a drawer into itself is refused, to another name not" 'part o1 rename | grep -qi "object is in use" && [ "$(cat "$H/drawer2/letter")" = inside ]'
ok "another folder: Shared: is the new one, the old drawer is an error" 'part o1 "another folder" | grep -q "^where" && part o1 "another folder" | grep -qi "invalid\|not found\|not valid" && part o1 "another folder" | grep -q "^inside"'
ok "an open file is not emptied, deleted or renamed" '[ "$(part o1 held | grep -ci "object is in use")" = 3 ]'
ok "after a warm reset nothing holds it" 'sed -n "/1007 /,\$p" "$W/ctl.log" | sed -n "/^warm reset/,\$p" | grep -q ": 1414682673 .*-> 1 0" && part o2 "after the reset" | grep -q "another driver" && [ ! -e "$H/held.txt" ]'
ok "Remove that fails leaves the handler and SHARE.old" 'part o2 remove | grep -q "^SHARE.info" && part o2 remove | grep -q "^SHARE.old" && part o2 remove | grep -q "^trxshare-handler"'
ok "Remove once more puts the other SHARE back" 'part o2 "remove again" | grep -q "another driver" && part o2 "remove again" | grep -q "^SHARE.info" && ! part o2 "remove again" | grep -q "trxshare-handler\|SHARE.old\|info.old"'
ok "the next start has no Shared:" 'grep -q "^== end" "$W/o3" && ! grep -q "Shared.*SHARE\|MiSTer.*SHARE" "$W/o3" && [ "$(tail -1 "$W/ctl.log")" = "warm reset" ]'
[ $bad = 0 ] && echo "PASS safe.sh" || { echo "FAIL safe.sh"; exit 1; }
