SHARED FOLDER DRIVER FOR THE AMIGA
==================================

These files are MiSTer's file system driver (MiSTer-devel/Minimig-AGA_MiSTer, extra/MiSTer_share.lha), unchanged. The core answers it, so
a folder of the SD card, a USB stick or a network drive shows up on the Amiga as the volume MiSTer: (SHARE:). A file that arrives in
the folder later (FTP, a PC) is in the next listing, no reset needed.

Install once:
 1. In the core's menu, mount this folder (cores/<core>/share-driver on the medium the core was started from) as a hard disk:
    "Mount folder as HD0" (HD1, HD2). Boot the Amiga from another disk and open the new volume in Workbench.
 2. Copy  L/MiSTerFileSystem  to  SYS:L/
    Copy  DEVS/dummy.device  to  SYS:DEVS/
    Copy  DEVS/MountList  to  SYS:DEVS/MountList  (or append its text to the MountList you have)
    Copy  DEVS/DOSDrivers/SHARE and SHARE.info  to  SYS:DEVS/DOSDrivers/
 3. Reboot the Amiga. The icon SHARE: appears on the Workbench (or type  mount share:  in a shell).

Use: in the core's menu the task "Choose shared folder" picks the folder to show; "Eject shared folder" ends it and the volume answers with an error.
Limits: file names are Latin-1 on the Amiga (a name that is not stays out of the listing), at most 2048 entries of a folder are listed, 24 locks and
8 open files at a time, protection bits and comments are not stored.
