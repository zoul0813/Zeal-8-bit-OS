# SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
#
# SPDX-License-Identifier: Apache-2.0

"""Package the resident ROM and a complete initial image of kernel RAM."""
from pathlib import Path
import sys

PAGE_SIZE = 0x4000
RAM_START = 0xC000
FS_START = 0xCC00
MIN_STACK = 2048


def pack_kernel(name, stack):
    resident = Path(name + '_RST_VECTORS.bin').read_bytes()
    data = Path(name + '_KERNEL_DATA.bin').read_bytes()
    filesystems = Path(name + '_KERNEL_FS_TEXT.bin').read_bytes()
    if len(resident) > PAGE_SIZE:
        raise SystemExit('Resident kernel exceeds 16 KiB')
    if len(data) > FS_START - RAM_START:
        raise SystemExit('Kernel data overlaps filesystem code at $CC00')
    if not filesystems or stack > 0xffff or stack - (FS_START + len(filesystems)) < MIN_STACK:
        raise SystemExit('Invalid filesystem image or less than 2 KiB of kernel stack')

    # Each byte in the second page has the same offset as in virtual page 3.
    ram = data.ljust(FS_START - RAM_START, b'\0') + filesystems
    Path(name + '.bin').write_bytes(resident.ljust(PAGE_SIZE, b'\0') + ram.ljust(PAGE_SIZE, b'\0'))


if __name__ == '__main__':
    pack_kernel(sys.argv[1], int(sys.argv[2], 0))
