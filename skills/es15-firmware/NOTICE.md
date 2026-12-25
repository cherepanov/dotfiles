# Notice: ES15 / ES15S firmware copy

If the HEX file turns into `.ERR` on the DFU disk, leave the screwdriver plugged in and leave that `.ERR` file where it is. Copy the same HEX again. The first copy often fails this way. The next copy is the one that becomes `.RDY`.

Stay in DFU. After each copy, eject or unmount the disk, wait a moment, then check the filename. `.RDY` means the flash worked. `.ERR` means copy again. If the file is still `.HEX`, wait and check again.

On Linux, mount the DFU disk as `msdos` and copy the HEX with a short uppercase name such as `ES15APP.HEX`.

If `.ERR` keeps coming back, confirm the HEX matches the tool (ES15 or ES15S). If it still fails, do the same DFU copy on Windows.
