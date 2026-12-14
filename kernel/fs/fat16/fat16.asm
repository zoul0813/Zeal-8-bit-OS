; SPDX-FileCopyrightText: 2024-2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        ; FAT16 filesystem for the ZOS disk layer. Assemble the modules together
        ; so only the zos_fat16_* entry points are visible outside this file.
        ; Offsets passed to the driver are relative to the mounted volume.
        ; The disk layer adds the partition start after converting to sectors.
        INCLUDE "osconfig.asm"
        INCLUDE "errors_h.asm"
        INCLUDE "disks_h.asm"
        IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
        INCLUDE "fs/mbr_h.asm"
        ENDIF

        EXTERN _vfs_work_buffer
        INCLUDE "layout_h.asm"
        EXTERN _disk_file_slot
        EXTERN zos_date_getdate_kernel

        ; The VFS owns size and offset. Store the volume-relative byte address of the
        ; directory entry in the four private bytes. This also identifies empty
        ; files (cluster zero) unambiguously for dstat. Zero denotes the root.
        ASSERT(opn_file_end_t - opn_file_usr_t == 4)
        ASSERT(opn_file_off_t - opn_file_size_t == 4)
        ASSERT(opn_file_usr_t - opn_file_size_t == 8)

        SECTION KERNEL_FS_TEXT

    IF CONFIG_KERNEL_RAW_DISKS
        ; Discard both cached volumes before the next filesystem call.
        ; Parameters:
        ;       None
        ; Returns:
        ;       None
        ; Alters:
        ;       HL and both volume keys
        PUBLIC zos_fat16_invalidate
zos_fat16_invalidate:
        ld hl, 0
        ld (fat16_disk_driver), hl
        ld (other_volume), hl
        ret
    ENDIF

        ; Exchange two cached volumes or chain walks.
        ; Parameters:
        ;       HL, DE - Cache entries
        ;       B - Entry size in bytes, nonzero
        ; Returns:
        ;       None
        ; Alters:
        ;       AF, BC, DE, HL and both entries
swap_cache:
@swap:
        ld a, (de)
        ld c, (hl)
        ld (hl), a
        ld a, c
        ld (de), a
        inc hl
        inc de
        djnz @swap
        ret
;

        ; Select the disk associated with the current VFS request.
        ; Parameters:
        ;       DE - Disk driver
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_INVALID_FILESYSTEM or disk error
        ; Alters:
        ;       AF, BC, DE, HL and cached volume
select_disk:
        ld hl, (fat16_disk_driver)
        or a
        sbc hl, de
        ld a, ERR_SUCCESS
        ret z
        push de
        ld hl, fat16_disk_driver
        ld de, other_volume
        ld b, VOLUME_CACHE_SIZE
        call swap_cache
        pop de
        ; Only one sector buffer is shared across all volumes.
        ld hl, block_address
        set 0, (hl)
        ld hl, (fat16_disk_driver)
        or a
        sbc hl, de
        jr nz, load_geometry
        xor a
        ret
;

        ; Validate the volume before assigning a drive letter.
        ; Read the BPB even on a remount of the same driver. Never reuse a
        ; partially initialized disk after a failed probe.
        ; Parameters:
        ;       DE - Disk driver
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_INVALID_FILESYSTEM or disk error
        ; Alters:
        ;       AF, BC, DE, HL and cached volume
        PUBLIC zos_fat16_mount
zos_fat16_mount:
        ld hl, 0
        ld (other_volume), hl

        ; Load the requested driver on a cache miss or explicit mount.
        ; Parameters:
        ;       DE - Disk driver
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_INVALID_FILESYSTEM or disk error
        ; Alters:
        ;       AF, BC, DE, HL, volume geometry and sector buffer
load_geometry:
        ld (fat16_disk_driver), de
        call read_volume
        ret z
        ld hl, 0
        ld (fat16_disk_driver), hl
        ret
;

        ; Open or create a file. ZOS stat also uses a read-only open on dirs.
        ; Parameters:
        ;       B - Open flags
        ;       DE - Disk driver
        ;       HL - Absolute path without the drive letter
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_READ_ONLY, lookup or allocation error
        ;       HL - Open descriptor on success
        ; Alters:
        ;       AF, BC, DE, HL, VFS scratch, disk cache and descriptor
        PUBLIC zos_fat16_open
zos_fat16_open:
        ld a, b
        and O_WRONLY | O_RDWR
        jr nz, @file
        ld a, b
        and O_TRUNC | O_APPEND
        ld a, ERR_BAD_MODE
        ret nz
@file:
        ld c, 0
        jr open_path
;

        ; Open a directory, rejecting a regular file at the end of the path.
        ; Parameters:
        ;       DE - Disk driver
        ;       HL - Absolute path without the drive letter
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_NOT_A_DIR, lookup or allocation error
        ;       HL - Open descriptor on success
        ; Alters:
        ;       AF, BC, DE, HL, VFS scratch, disk cache and descriptor
        PUBLIC zos_fat16_opendir
zos_fat16_opendir:
        ld bc, 1
;

        ; Resolve and validate the path before allocating a kernel slot.
        ; Parameters:
        ;       B - Open flags
        ;       C - Nonzero if a directory is required
        ;       DE - Disk driver
        ;       HL - Absolute path
        ; Returns:
        ;       A - Zeal status
        ;       HL - Open descriptor on success
        ; Alters:
        ;       AF, BC, DE, HL, VFS scratch, disk cache and descriptor
open_path:
        ld a, b
        ld (open_flags), a
        push bc
        push hl
        call select_disk
        pop hl
        pop bc
        ret nz
        push bc
        call fat16_lookup
        pop bc
        jr z, @found
        cp ERR_NO_SUCH_ENTRY
        ret nz
        bit 4, b                         ; O_CREAT
        ret z
        ld a, 1 << FILE_ATTR_ARCHIVE
        call create_entry
        ret nz
        jr @file
@found:
        ; A zero address denotes the fixed root, which has no short record.
        ld a, h
        or l
        jr nz, @entry
        ld (entry_address), hl
        ld (entry_address + 2), hl
        jr @directory
@entry:
        call remember_entry
        ld a, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_ATTRIBUTES)
        bit FILE_ATTR_DIRECTORY, a
        jr nz, @directory
        ld a, c
        or a
        ld a, ERR_NOT_A_DIR
        ret nz
        call check_open
        ret nz
@file:
        ; Lookup already excluded volume labels and directories. Only empty
        ; files may lack a starting cluster. The VFS initializes its own offset.
        ld hl, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_STARTINGCLUSTER)
        ld (fat16_file_first), hl
        ld hl, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_FILESIZE)
        ld de, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_FILESIZE + 2)
        ld a, h
        or l
        or d
        or e
        jr z, @access
        ld hl, (fat16_file_first)
        call check_cluster
        ret nz
@access:
        ld a, (open_flags)
        and O_WRONLY | O_RDWR
        jr z, @allocate
        ld a, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_ATTRIBUTES)
        bit FILE_ATTR_READONLY, a
        jp nz, protected_entry
        call validate_chain
        ret nz
@allocate:
        ld hl, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_FILESIZE)
        ld de, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_FILESIZE + 2)
        ld bc, (fat16_disk_driver)
        ld a, (open_flags)
        and 0x0f
        rlca
        rlca
        rlca
        rlca
        or FS_FAT16
        call zos_disk_allocate_opnfile
        or a
        ret nz
        ld a, (open_flags)
        and O_TRUNC
        jr z, @allocated
        ; Reserve the descriptor before destructively truncating the file.
        push hl
        push de
        call truncate_file
        pop de
        pop hl
        jr z, @allocated
        dec (hl)                         ; Release the newly allocated slot
        ret
@directory:
        ld a, (open_flags)
        and O_WRONLY | O_RDWR | O_CREAT
        ld a, ERR_NOT_A_FILE
        ret nz
        ex de, hl
        call fat16_open_directory
        ret nz
        ld bc, (fat16_disk_driver)
        ld a, FS_FAT16
        call zos_disk_allocate_opndir
        or a
        ret nz
        push hl
        ; Directory allocation returns DE at the size field. Copy the
        ; directory limit and offset before writing its private entry address.
        ld hl, _vfs_work_buffer
        ld bc, opn_file_usr_t - opn_file_size_t
        ldir
        pop hl
@allocated:
        or a
        ret nz
        push hl
        ld hl, entry_address
        ld bc, 4
        ldir
        pop hl
        xor a
        ret
;

        ; Snapshot size and offset so the disk layer advances the descriptor
        ; exactly once. A directory saves its cursor explicitly after readdir.
        ; Parameters:
        ;       HL - Address of opn_file_size_t
        ; Returns:
        ;       A - ERR_SUCCESS or disk error
        ;       HL - Raw entry pointer on success, zero for root
        ; Alters:
        ;       AF, BC, DE, HL, VFS scratch and disk cache
load_cursor:
        push hl
        dec hl
        ld d, (hl)
        dec hl
        ld e, (hl)
        call select_disk
        pop hl
        ret nz
        ld de, _vfs_work_buffer
        ld bc, opn_file_usr_t - opn_file_size_t
        ldir
        ; HL now points at the four private bytes, low word first.
        ld e, (hl)
        inc hl
        ld d, (hl)
        inc hl
        ld c, (hl)
        inc hl
        ld b, (hl)
        ld a, b
        or c
        or d
        or e
        jr nz, @entry
        ld hl, 0
        ld (fat16_file_first), hl
        ret
@entry:
        ld (entry_address), de
        ld (entry_address + 2), bc
        ld hl, de
        ld de, bc
        call read_record
        ret nz
        ld hl, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_STARTINGCLUSTER)
        ld (fat16_file_first), hl
        ld hl, FAT16_ENTRY_BUFFER
        ret
;

        ; Read into the user buffer. ZOS advances its own offset after success.
        ; Parameters:
        ;       HL - Open file descriptor
        ;       DE - Mapped destination
        ;       BC - Requested count
        ; Returns:
        ;       A - Zeal status
        ;       BC - Bytes read on success
        ; Alters:
        ;       AF, BC, DE, HL, VFS scratch, disk cache and destination
        PUBLIC zos_fat16_read
zos_fat16_read:
        push de
        push bc
        ld bc, opn_file_size_t
        add hl, bc
        call load_cursor
        pop bc
        pop de
        ret nz
        jp read_file
;

        ; The disk layer has set the type and copied the size for files.
        ; Directories have no file size. The root has no short entry or date.
        ; Parameters:
        ;       HL - File private bytes or directory size field
        ;       DE - Destination date field or directory size field
        ; Returns:
        ;       A - ERR_SUCCESS or disk error
        ; Alters:
        ;       AF, BC, DE, HL, VFS scratch, disk cache and destination
        PUBLIC zos_fat16_stat
zos_fat16_stat:
        call zos_disk_stat_is_dir
        jr nz, @load
        ld bc, opn_file_size_t - opn_file_usr_t
        add hl, bc
@load:
        push de
        call load_cursor
        pop de
        ret nz
        ld a, h
        or l
        jp z, zos_disk_stat_fill_root
        call zos_disk_stat_is_dir
        jr z, @date
        xor a
        REPT file_date_t - file_size_t
        ld (de), a
        inc de
        ENDR
@date:
        push de
        call fat16_date
        pop hl
        ld de, DATE_STRUCT_SIZE
        add hl, de
        ex de, hl
        jp fat16_short_name
;

        ; Return the next visible entry and save the directory's new position.
        ; Parameters:
        ;       HL - Directory size field
        ;       DE - Mapped ZOS directory entry
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_NO_MORE_ENTRIES or disk error
        ; Alters:
        ;       AF, BC, DE, HL, cursor, VFS scratch, disk cache and destination
        PUBLIC zos_fat16_readdir
zos_fat16_readdir:
        push hl
        push de
        call load_cursor
        pop de
        pop bc
        ret nz
        push bc
        call fat16_readdir
        pop de
        ld hl, _vfs_work_buffer
        ld bc, opn_file_usr_t - opn_file_size_t
        ldir
        ret
;

        ; No private resources remain once the VFS releases its descriptor.
        ; Parameters:
        ;       None
        ; Returns:
        ;       A - ERR_SUCCESS
        ; Alters:
        ;       AF
        PUBLIC zos_fat16_close
zos_fat16_close:
        xor a
        ret
;

        ; Reject an operation on a protected file or the fixed root.
        ; Parameters:
        ;       None
        ; Returns:
        ;       A - ERR_READ_ONLY
        ; Alters:
        ;       A
protected_entry:
        ld a, ERR_READ_ONLY
        ret
;

        INCLUDE "volume.asm"
        INCLUDE "math.asm"
        INCLUDE "cluster.asm"
        INCLUDE "path.asm"
        INCLUDE "directory.asm"
        INCLUDE "read.asm"
        INCLUDE "metadata.asm"
        INCLUDE "date.asm"
        INCLUDE "blocks.asm"
        INCLUDE "write.asm"
        INCLUDE "entries.asm"
        INCLUDE "time.asm"
