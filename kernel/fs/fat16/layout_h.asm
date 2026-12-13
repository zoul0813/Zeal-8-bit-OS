; SPDX-FileCopyrightText: 2024-2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

;   DEFC's
        DEFC FILENAME_LEN           = 8
        DEFC EXTENSION_LEN          = 3
        DEFC MAX_BUFFER_SIZE        = 512

        ; File Attributes
        DEFC FILE_ATTR_READONLY     = 0
        DEFC FILE_ATTR_HIDDEN       = 1
        DEFC FILE_ATTR_VOLUME       = 3
        DEFC FILE_ATTR_DIRECTORY    = 4
        DEFC FILE_ATTR_ARCHIVE      = 5
        ; Bits 6 and 7 are reserved.

        ; struct_bootSector - FAT16 Boot Sector
        DEFC BOOTSECTOR_BYTESPERSECTOR            = 0x000B  ; Bytes per Sector
        DEFC BOOTSECTOR_SECTORSPERCLUSTER         = 0x000D  ; Logical sectors per cluster
        DEFC BOOTSECTOR_RESERVEDSECTORS           = 0x000E  ; Reserved sectors from the start of the volume.
        DEFC BOOTSECTOR_NUMBEROFFAT               = 0x0010  ; Number of FAT copies
        DEFC BOOTSECTOR_NUMBEROFROOT              = 0x0011  ; Number of records in the fixed root directory
        DEFC BOOTSECTOR_SMALLSECTORS              = 0x0013  ; 16-bit total sector count, zero selects the 32-bit field
        DEFC BOOTSECTOR_SECTORSPERFAT             = 0x0016  ; Sectors per FAT
        DEFC BOOTSECTOR_LARGESECTORS              = 0x0020  ; 32-bit total sector count
        DEFC BOOTSECTOR_BOOTSECTORSIGNATURE       = 0x01FE  ; Boot sector signature - This is the AA55h signature.
        ; /struct_bootSector
;
        ; struct_directoryEntry - FAT16 Directory Entry
        ; Offsets within the 32-byte short record in FAT16_ENTRY_BUFFER.
        DEFC DIRECTORYENTRY_ATTRIBUTES            = 0x0B    ; 1 byte  - Attribute bits (FILE_ATTR_*)
        DEFC DIRECTORYENTRY_RESERVED              = 0x0C    ; 1 byte  - Reserved for Windows NT
        DEFC DIRECTORYENTRY_CREATEDMS             = 0x0D    ; 1 byte  - Creation time in hundredths of a second
        DEFC DIRECTORYENTRY_CREATEDTIME           = 0x0E    ; 2 bytes - Creation time
        DEFC DIRECTORYENTRY_CREATEDDATE           = 0x10    ; 2 bytes - Creation date
        DEFC DIRECTORYENTRY_LASTACCESSDATE        = 0x12    ; 2 bytes - Last access date
        DEFC DIRECTORYENTRY_LASTWRITETIME         = 0x16    ; 2 bytes - Last write time
        DEFC DIRECTORYENTRY_LASTWRITEDATE         = 0x18    ; 2 bytes - Last write date
        DEFC DIRECTORYENTRY_STARTINGCLUSTER       = 0x1A    ; 2 bytes - Starting cluster
        DEFC DIRECTORYENTRY_FILESIZE              = 0x1C    ; 4 bytes - File size in bytes
        DEFC DIRECTORYENTRY_SIZE                  = 0x20    ; Size of one directory entry
        ; /struct_directoryEntry
;

        ; The VFS serializes filesystem calls. Place temporary state in its
        ; work buffer. The first eight bytes match the descriptor fields.
        DEFC fat16_file_size   = _vfs_work_buffer
        DEFC fat16_file_offset = fat16_file_size + 4
        DEFC fat16_file_first  = fat16_file_offset + 4
        DEFC fat16_path        = fat16_file_first + 2
        DEFC fat16_filename    = fat16_path + 2
        DEFC FAT16_ENTRY_BUFFER = fat16_filename + FILENAME_LEN + EXTENSION_LEN
        ASSERT(12 + FILENAME_LEN + EXTENSION_LEN + DIRECTORYENTRY_SIZE <= VFS_WORK_BUFFER_SIZE)

        SECTION KERNEL_BSS
fat16_disk_link:             DEFS 2
record_address:              DEFS 4

        ; Keep geometry, allocation hint and both walks together. A copy
        ; between two volumes alternates between these two cache entries.
fat16_disk_driver:           DEFS 2
fat16_disk_fats:             DEFS 1
fat16_disk_fatAddress:       DEFS 4
fat_bytes:                   DEFS 4
root_entries:                DEFS 2
fat16_disk_rootAddress:      DEFS 4
fat16_disk_dataAddress:      DEFS 4
fat16_disk_blocksPerCluster: DEFS 2
cluster_shift:               DEFS 1
cluster_mask:                DEFS 2
fat16_disk_maxCluster:       DEFS 2
next_free:                   DEFS 2

        ; The active and previous walks are keyed by their starting cluster.
        ; A zero key invalidates a walk. Keep the five fields contiguous.
fat16_disk_first:            DEFS 2
fat16_disk_index:            DEFS 2
fat16_disk_cluster:          DEFS 2
fat16_disk_fast:             DEFS 2
fat16_disk_cycle:            DEFS 2
        DEFC CHAIN_SIZE = 10
other_chain:                 DEFS CHAIN_SIZE
        DEFC VOLUME_CACHE_SIZE = $ - fat16_disk_driver
        ASSERT(VOLUME_CACHE_SIZE < 256)
other_volume:                DEFS VOLUME_CACHE_SIZE
