; SPDX-FileCopyrightText: 2024-2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

    INCLUDE "osconfig.asm"
    INCLUDE "errors_h.asm"
    INCLUDE "disks_h.asm"
    INCLUDE "drivers_h.asm"
    INCLUDE "fat16_h.asm"

    EXTERN _vfs_work_buffer
    EXTERN fat16_mount
    EXTERN fat16_lookup
    EXTERN fat16_open_file
    EXTERN fat16_open_directory
    EXTERN fat16_read_at
    EXTERN fat16_readdir
    EXTERN fat16_stat

    ; The VFS owns size and offset. Store the absolute byte address of the
    ; directory entry in the four private bytes. This also identifies empty
    ; files (cluster zero) unambiguously for dstat. Zero denotes the root.
    ASSERT(opn_file_end_t - opn_file_usr_t == 4)
    ASSERT(opn_file_usr_t - opn_file_size_t == fat16_file_first)
    ASSERT(FAT16_LOOKUP_SIZE <= VFS_WORK_BUFFER_SIZE)
    DEFC FAT16_ENTRY_BUFFER = _vfs_work_buffer + fat16_entry

    SECTION KERNEL_BSS
    ; One geometry cache shared by serial VFS calls. A drive change causes
    ; a fresh mount. Handles always retain their own driver and offset.
disk:
    DEFS FAT16_DISK_SIZE
last_read:
    DEFS 4

    SECTION KERNEL_FS_TEXT

    ; Validate a volume before the disk layer assigns it a drive letter.
        ; Parameters:
        ;       DE - Disk driver
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_INVALID_FILESYSTEM or disk error
        ; Alters:
        ;       AF, BC, DE, HL and cached volume
    PUBLIC zos_fat16_mount
zos_fat16_mount:
    push ix
    ld ix, disk
    call mount_disk
    pop ix
    ret
;

    ; Select the disk associated with the current VFS request.
        ; Parameters:
        ;       IX - Volume cache
        ;       DE - Disk driver
        ; Returns:
        ;       A - ERR_SUCCESS or mount error
        ; Alters:
        ;       AF, BC, DE, HL and cached volume
select_disk:
    ld hl, (ix + fat16_disk_driver)
    or a
    sbc hl, de
    jr nz, mount_disk
    xor a
    ret
;

    ; Read the BPB even on a remount of the same driver. Never reuse a
    ; partially initialized disk after a failed probe.
        ; Parameters:
        ;       IX - Volume cache
        ;       DE - Disk driver
        ; Returns:
        ;       A - ERR_SUCCESS or mount error
        ; Alters:
        ;       AF, BC, DE, HL and cached volume
mount_disk:
    ld (ix + fat16_disk_driver), de
    call fat16_mount
    ret z
    ld hl, 0
    ld (ix + fat16_disk_driver), hl
    ret
;

    ; Translate the reader's caller-owned offset to the ZOS driver stack.
        ; Parameters:
        ;       IX - Mounted disk
        ;       BC - Exact count
        ;       DE - Destination
        ;       (SP + 2) - Byte offset, low word first, removed by the caller
        ; Returns:
        ;       A - ERR_SUCCESS, driver error or ERR_FAILURE for a short read
        ; Alters:
        ;       AF, BC, DE, HL, last_read and destination
    PUBLIC fat16_disk_read
fat16_disk_read:
    ld hl, 2
    add hl, sp
    push bc
    push de
    ld de, last_read
    ld bc, 4
    ldir
    pop de
    pop bc
    ld hl, (ix + fat16_disk_driver)
    jp zos_disk_read_exact
;

    ; Open a file or directory for reading. ZOS stat also uses open on dirs.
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
    and O_WRONLY | O_RDWR | O_CREAT | O_TRUNC | O_APPEND
    jp nz, zos_fat16_write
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
    ld c, 1
;

    ; Resolve and validate the path before allocating a kernel slot.
        ; Parameters:
        ;       C - Nonzero if a directory is required
        ;       DE - Disk driver
        ;       HL - Absolute path
        ; Returns:
        ;       A - Zeal status
        ;       HL - Open descriptor on success
        ; Alters:
        ;       AF, BC, DE, HL, VFS scratch, disk cache and descriptor
open_path:
    push ix
    push iy
    ld ix, disk
    ld iy, _vfs_work_buffer
    push bc
    push hl
    call select_disk
    pop hl
    call z, fat16_lookup
    pop bc
    jp nz, restore_indexes
    ; HL is zero for root. The last disk read for any other lookup was
    ; the matching 32-byte record. Neither open routine performs disk I/O.
    ld a, h
    or l
    jr nz, @entry
    ld (last_read), hl
    ld (last_read + 2), hl
    jr @directory
@entry:
    ; DE holds the starting cluster. Test the attribute in the raw entry.
    bit FILE_ATTR_DIRECTORY, (iy + fat16_entry + DIRECTORYENTRY_ATTRIBUTES)
    jr nz, @directory
    ld a, c
    or a
    ld a, ERR_NOT_A_DIR
    jp nz, restore_indexes
    call fat16_open_file
    jp nz, restore_indexes
    ld hl, (iy + fat16_file_size)
    ld de, (iy + fat16_file_size + 2)
    ld bc, (ix + fat16_disk_driver)
    ld a, FS_FAT16
    call zos_disk_allocate_opnfile
    jr @allocated
@directory:
    ex de, hl
    call fat16_open_directory
    jp nz, restore_indexes
    ld bc, (ix + fat16_disk_driver)
    ld a, FS_FAT16
    call zos_disk_allocate_opndir
    or a
    jp nz, restore_indexes
    push hl
    ; Directory allocation returns DE at the size field. Copy the
    ; directory limit and offset before writing its private entry address.
    ld hl, _vfs_work_buffer
    ld bc, fat16_file_first
    ldir
    pop hl
@allocated:
    or a
    jp nz, restore_indexes
    push hl
    ld hl, last_read
    ld bc, 4
    ldir
    pop hl
    xor a
;

    ; Restore the caller's index registers after a VFS operation.
        ; Parameters:
        ;       Saved IY and IX on the stack, followed by the return address
        ; Returns:
        ;       A and HL - Unmodified callback result
        ; Alters:
        ;       IX, IY and SP
restore_indexes:
    pop iy
    pop ix
    ret
;

    ; Reconstruct the reader cursor from VFS state and the saved record.
        ; Parameters:
        ;       IX - Volume cache
        ;       IY - Lookup scratch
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
    ld bc, fat16_file_first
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
    ld (iy + fat16_file_first), hl
    ret
@entry:
    push bc
    push de
    ld de, FAT16_ENTRY_BUFFER
    ld bc, DIRECTORYENTRY_SIZE
    call fat16_disk_read
    pop hl
    pop hl
    or a
    ret nz
    ld hl, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_STARTINGCLUSTER)
    ld (iy + fat16_file_first), hl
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
    push ix
    push iy
    ld ix, disk
    ld iy, _vfs_work_buffer
    push de
    push bc
    ld bc, opn_file_size_t
    add hl, bc
    call load_cursor
    pop bc
    pop de
    call z, fat16_read_at
    jp restore_indexes
;

    ; Fill the complete stat record, including the fields set by disks.asm.
        ; Parameters:
        ;       HL - File private bytes or directory size field
        ;       DE - File date field or directory size field in the destination
        ; Returns:
        ;       A - Zeal status
        ; Alters:
        ;       AF, BC, DE, HL, VFS scratch, disk cache and destination
    PUBLIC zos_fat16_stat
zos_fat16_stat:
    push ix
    push iy
    ld ix, disk
    ld iy, _vfs_work_buffer
    call zos_disk_stat_is_dir
    jr nz, @directory
    ld bc, opn_file_size_t - opn_file_usr_t
    add hl, bc
    ex de, hl
    ld bc, file_size_t - file_date_t
    add hl, bc
    ex de, hl
@directory:
    dec de
    push de
    call load_cursor
    pop de
    call z, fat16_stat
    jp restore_indexes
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
    push ix
    push iy
    ld ix, disk
    ld iy, _vfs_work_buffer
    push hl
    push de
    call load_cursor
    pop de
    pop bc
    jp nz, restore_indexes
    push bc
    ld hl, FAT16_ENTRY_BUFFER
    call fat16_readdir
    pop de
    ld hl, _vfs_work_buffer
    ld bc, fat16_file_first
    ldir
    jp restore_indexes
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

    ; Reject all mutations before issuing any disk commands.
        ; Parameters:
        ;       None
        ; Returns:
        ;       A - ERR_READ_ONLY
        ; Alters:
        ;       A
    PUBLIC zos_fat16_write
    PUBLIC zos_fat16_mkdir
    PUBLIC zos_fat16_rm
zos_fat16_write:
zos_fat16_mkdir:
zos_fat16_rm:
    ld a, ERR_READ_ONLY
    ret
;
