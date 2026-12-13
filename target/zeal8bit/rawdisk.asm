; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        INCLUDE "osconfig.asm"
        INCLUDE "errors_h.asm"
        INCLUDE "utils_h.asm"
        INCLUDE "disks_h.asm"
        INCLUDE "rawdisk_h.asm"
    IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
        INCLUDE "fs/volume_h.asm"
    ENDIF
        EXTERN zos_disks_check_detach
        EXTERN zos_disks_clear
        EXTERN _disk_file_slot
        EXTERN _stack_entries
        EXTERN zos_check_buffer_size
        EXTERN zos_sys_remap_de_page_2
    IF CONFIG_KERNEL_ENABLE_FAT16_SUPPORT
        EXTERN zos_fat16_invalidate
    ENDIF
    IF CONFIG_TARGET_ENABLE_COMPACTFLASH
        EXTERN _cf_driver
        EXTERN cf_raw
        EXTERN cf_sync
    ENDIF
    IF CONFIG_TARGET_ENABLE_TFCARD
        EXTERN _tf_driver
        EXTERN tf_raw
        EXTERN tf_invalidate
    ENDIF

        SECTION KERNEL_DRV_TEXT

        ; Resolve a physical driver, including opens via a drive-letter alias.
        ; Parameters:
        ;       HL - Driver or file address
        ; Returns:
        ;       Z and HL pointing to raw state, or NZ and HL unchanged
        ; Alters:
        ;       AF, HL
        PUBLIC raw_find
raw_find:
        push de
        push hl
    IF CONFIG_TARGET_ENABLE_COMPACTFLASH
        ld de, _cf_driver
        or a
        sbc hl, de
        ld hl, cf_raw
        jr z, @found
        pop hl
        push hl
    ENDIF
    IF CONFIG_TARGET_ENABLE_TFCARD
        ld de, _tf_driver
        or a
        sbc hl, de
        ld hl, tf_raw
        jr z, @found
    ENDIF
        pop hl
        pop de
        ret
@found:
        pop de
        pop de
        ret

        ; A suspended caller retains sole access to its raw descriptor.
        ; Parameters:
        ;       HL - Open driver or file address
        ; Returns:
        ;       A - ERR_SUCCESS with Z set, ERR_ALREADY_OPENED with NZ otherwise
        ; Alters:
        ;       AF
        PUBLIC raw_check_owner
raw_check_owner:
        push hl
        call raw_find
        jr nz, @allowed
        push de
        ld de, raw_owner_t
        add hl, de
        pop de
        ld a, (_stack_entries)
        cp (hl)
        jr z, @allowed
        pop hl
        ld a, ERR_ALREADY_OPENED
        or a
        ret
@allowed:
        pop hl
        xor a
        ret

        ; Publish one slot and retain the first mounted volume for older
        ; DISK_GET_INFO clients. A whole device uses slot zero internally.
        ; Parameters:
        ;       DE - Volume driver, B - Drive index, C - Filesystem
        ; Returns:
        ;       None
        ; Alters:
        ;       AF and device state
        PUBLIC raw_mounted
raw_mounted:
        push hl
        push ix
        push bc
        push de
        ld hl, de
    IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
        call volume_physical
    ENDIF
        call raw_find
        jr nz, @done
        push hl
        pop ix
        ld a, b
        add a, 'A'
        ld b, a
        ld hl, de
    IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
        call volume_physical
        jr c, @partition
    ENDIF
        ld (ix + raw_first_t), b
        ld (ix + raw_letters_t), b
        jr @save
    IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
@partition:
        ex de, hl
        ld e, (hl)
        inc hl
        ld d, (hl)
        inc hl
        ld a, b
        sub (hl)
        ld (ix + raw_first_t), a
        ld a, (hl)
        ld hl, raw_letters_t
        push de
        push ix
        pop de
        add hl, de
        pop de
        ADD_HL_A()
        ld (hl), b
        ld a, (ix + raw_letter_t)
        or a
        jr nz, @done
        push bc
        ex de, hl
        inc hl
        inc hl
        push ix
        pop de
        ld bc, 8
        ldir
        pop bc
    ENDIF
@save:
        ld (ix + raw_letter_t), b
        ld (ix + raw_fs_t), c
@done:
        pop de
        pop bc
        pop ix
        pop hl
        ret

        ; Mount through the sole read-only control descriptor. Never change
        ; the partition base of a device already mounted under another letter.
        ; Parameters:
        ;       HL - Device state, D - Letter, E - Filesystem or FS_AUTO
        ; Returns:
        ;       A - ERR_SUCCESS or mount error
        ; Alters:
        ;       AF, HL and mount state
        PUBLIC raw_mount
raw_mount:
        push ix
        push hl
        pop ix
        push de
        push bc
        call @mount
        pop bc
        pop de
        pop ix
        ret
@mount:
        ld a, (ix + raw_letter_t)
        or a
        ld a, ERR_ALREADY_MOUNTED
        ret nz
        ld a, (ix + raw_mode_t)
        cp O_RDONLY + 1
        ld a, ERR_BAD_MODE
        ret nz
        ld hl, (ix + raw_driver_t)
        ld a, e
        cp FS_AUTO
        jr z, @auto
        cp FS_ZEALFS
        jr z, @explicit
        cp FS_FAT16
        ld a, ERR_INVALID_FILESYSTEM
        ret nz
@explicit:
        ld a, d
        jp zos_disks_mount
@auto:
        ; Reject an occupied base before probing any following letters.
        ld a, d
        push de
        call zos_disks_get_driver_and_fs
        pop de
        or a
        ld a, ERR_ALREADY_MOUNTED
        ret z
        ld a, d
        ld de, (ix + raw_vectors_t)
        jp zos_disks_mount_auto

        ; Flush and detach only after every open file and directory is gone.
        ; Parameters:
        ;       DE - Mounted driver
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_NOT_SUPPORTED, ERR_ALREADY_OPENED or sync error
        ; Alters:
        ;       AF, BC, DE, HL and cached device state
        PUBLIC raw_detach
raw_detach:
        ld hl, de
    IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
        call volume_physical
    ENDIF
        call raw_find
        ld a, ERR_NOT_SUPPORTED
        ret nz
        push ix
        push hl
        pop ix
        call @detach
        pop ix
        ret
@detach:
        ld a, (ix + raw_mode_t)
        or a
        ld a, ERR_ALREADY_OPENED
        ret nz
        push bc
        call raw_check_files
        or a
        call z, raw_sync
        pop bc
        or a
        ret nz
        ld a, b
        sub (ix + raw_first_t)
        ld hl, raw_letters_t
        push ix
        pop de
        add hl, de
        ADD_HL_A()
        ld (hl), 0
        call raw_clear_info
        ld b, 4
        ld hl, raw_letters_t
        push ix
        pop de
        add hl, de
@remaining:
        ld a, (hl)
        or a
        jr nz, @publish
        inc hl
        djnz @remaining
        jp raw_invalidate
@publish:
        push af
        call zos_disks_get_driver_and_fs
        pop af
        sub 'A'
        ld b, a
        call raw_mounted
        jp raw_invalidate

        ; Check every file and directory referencing a logical volume.
        ; Parameters:
        ;       DE - Volume driver
        ; Returns:
        ;       A - ERR_SUCCESS or ERR_ALREADY_OPENED
        ; Alters:
        ;       AF, BC, HL
raw_check_files:
        ld hl, _disk_file_slot
        ld b, CONFIG_KERNEL_MAX_OPENED_FILES
@slot:
        ld a, (hl)
        and DISKS_OPN_ENTITY_REF
        jr z, @next
        push hl
        inc hl
        inc hl
        ld a, (hl)
        inc hl
        cp e
        ld a, (hl)
        pop hl
        jr nz, @next
        cp d
        jr z, @busy
@next:
        push de
        ld de, DISKS_OPN_FILE_STRUCT_SIZE
        add hl, de
        pop de
        djnz @slot
        xor a
        ret
@busy:
        ld a, ERR_ALREADY_OPENED
        ret

        ; Clear the legacy summary before publishing the next mounted slot.
        ; Parameters:
        ;       IX - Physical device state
        ; Returns:
        ;       None
        ; Alters:
        ;       AF, HL and device state
raw_clear_info:
        ld hl, 0
        ld (ix + raw_base_t), hl
        ld (ix + raw_base_t + 2), hl
        ld (ix + raw_length_t), hl
        ld (ix + raw_length_t + 2), hl
        ld (ix + raw_letter_t), l
        ld (ix + raw_fs_t), l
        ret

        ; Under the sole read-only control handle, validate all siblings
        ; before clearing any letter. A busy volume leaves the group intact.
        ; Parameters:
        ;       IX - Physical device state
        ; Returns:
        ;       A - Status
        ; Alters:
        ;       AF, BC, DE, HL, mount tables and caches
raw_detach_all:
        ld a, (ix + raw_mode_t)
        cp O_RDONLY + 1
        ld a, ERR_BAD_MODE
        ret nz
        ld b, 4
        call @letters
@check:
        ld a, (hl)
        or a
        jr z, @next
        push bc
        push hl
        call zos_disks_check_detach
        or a
        call z, raw_check_files
        pop hl
        pop bc
        or a
        ret nz
@next:
        inc hl
        djnz @check
        call raw_sync
        or a
        ret nz
        ld b, 4
        call @letters
@clear:
        ld a, (hl)
        or a
        jr z, @skip
        ld (hl), 0
        push hl
        call zos_disks_clear
        pop hl
@skip:
        inc hl
        djnz @clear
        call raw_clear_info
        jp raw_invalidate
@letters:
        ld hl, raw_letters_t
        push ix
        pop de
        add hl, de
        ret

        ; Discard cached FAT16 geometry and TF sector data at a media boundary.
        ; Parameters:
        ;       IX - Device state
        ; Returns:
        ;       A - ERR_SUCCESS
        ; Alters:
        ;       AF, HL and disk caches
raw_invalidate:
    IF CONFIG_KERNEL_ENABLE_FAT16_SUPPORT
        call zos_fat16_invalidate
    ENDIF
    IF CONFIG_TARGET_ENABLE_TFCARD
        call tf_invalidate
    ENDIF
        xor a
        ret

        ; Claim one physical cursor and refresh the physical sector count.
        ; Parameters:
        ;       HL - Device state, A - Open flags
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_BAD_MODE, ERR_ALREADY_OPENED or ERR_ALREADY_MOUNTED
        ; Alters:
        ;       AF, BC, DE, HL and device state
        PUBLIC raw_open
raw_open:
        push ix
        push hl
        pop ix
        call @open
        pop ix
        ret
@open:
        cp O_RDWR + 1
        jr c, @flags
        ld a, ERR_BAD_MODE
        ret
@flags:
        ld b, a
        ld a, (ix + raw_mode_t)
        or a
        ld a, ERR_ALREADY_OPENED
        ret nz
        ld a, b
        or a
        jr z, @claim
        ld a, (ix + raw_letter_t)
        or a
        ld a, ERR_ALREADY_MOUNTED
        ret nz
@claim:
        ; Check the media only after rejecting competing or invalid opens.
        push bc
        ld hl, (ix + raw_capacity_t)
        CALL_HL()
        pop bc
        or a
        ret nz
        ld hl, (ix + raw_sectors_t)
        ld de, (ix + raw_sectors_t + 2)
        ld a, d
        or e
        or h
        or l
        ld a, ERR_NOT_SUPPORTED
        ret z
        ; A 32-bit cursor must also represent EOF. Expose the largest
        ; complete sector range that fits and keep the real sector count.
        ld a, d
        or a
        jr nz, @limit
        bit 7, e
        jr z, @bytes
@limit:
        ld hl, 0xffff
        ld e, 0x7f
@bytes:
        add hl, hl
        rl e
        ld (ix + raw_limit_t), 0
        ld (ix + raw_limit_t + 1), hl
        ld (ix + raw_limit_t + 3), e
        ld hl, DISK_SECTOR_SIZE
        ld (ix + raw_sector_size_t), hl
        ld hl, 0
        ld (ix + raw_cursor_t), hl
        ld (ix + raw_cursor_t + 2), hl
        ld a, (_stack_entries)
        ld (ix + raw_owner_t), a
        inc b
        ld (ix + raw_mode_t), b
        xor a
        ret

        ; Release the claim even if final synchronization fails. A raw
        ; writer never remounts a possibly incomplete volume on close.
        ; Parameters:
        ;       HL - Device state
        ; Returns:
        ;       A - ERR_SUCCESS or device error
        ; Alters:
        ;       AF, BC, DE, HL, cursor ownership and disk caches
        PUBLIC raw_close
raw_close:
        push ix
        push hl
        pop ix
        ld a, (ix + raw_mode_t)
        ld (ix + raw_mode_t), 0
        cp O_RDONLY + 1
        ld a, 0
        jr z, @done
        call raw_sync
        push af
        call raw_invalidate
        pop af
@done:
        pop ix
        ret

        ; Seek in physical bytes. Relative offsets are signed. Reject
        ; wraparound and leave the previous cursor untouched on failure.
        ; Parameters:
        ;       HL - Device state, A - Whence, BCDE - Offset
        ; Returns:
        ;       A - ERR_SUCCESS or ERR_INVALID_OFFSET, BCDE - New position on success
        ; Alters:
        ;       AF, BC, DE, HL and cursor
        PUBLIC raw_seek
raw_seek:
        push ix
        push hl
        pop ix
        call @seek
        pop ix
        ret
@seek:
        or a
        jr z, @check
        cp SEEK_CUR
        ld hl, raw_cursor_t
        jr z, @relative
        ld hl, raw_limit_t
@relative:
        ; Use HL to select the origin without changing the device pointer.
        push bc
        push ix
        pop bc
        add hl, bc
        pop bc
        ld a, b
        and 0x80
        push af
        ld a, (hl)
        add a, e
        ld e, a
        inc hl
        ld a, (hl)
        adc a, d
        ld d, a
        inc hl
        ld a, (hl)
        adc a, c
        ld c, a
        inc hl
        ld a, (hl)
        adc a, b
        ld b, a
        ; A negative displacement must carry, a positive one must not.
        pop hl
        ld a, 0
        rra
        cp h
        jr nz, @bad
@check:
        ld hl, (ix + raw_limit_t)
        or a
        sbc hl, de
        ld hl, (ix + raw_limit_t + 2)
        sbc hl, bc
        jr c, @bad
        ld (ix + raw_cursor_t), de
        ld (ix + raw_cursor_t + 2), bc
        xor a
        ret
@bad:
        ld a, ERR_INVALID_OFFSET
        ret

        ; Read physical media, including sector zero of partitioned cards.
        ; Parameters:
        ;       HL - Device state, DE - Destination, BC - Requested size
        ; Returns:
        ;       A - Status, BC - Bytes transferred, zero at EOF
        ; Alters:
        ;       AF, BC, DE, HL, cursor and destination
        PUBLIC raw_read
raw_read:
        xor a
        jr raw_transfer

        ; Write a physical range only on an exclusively opened card.
        ; Parameters:
        ;       HL - Device state, DE - Source, BC - Requested size
        ; Returns:
        ;       A - Status, BC - Bytes transferred
        ; Alters:
        ;       AF, BC, DE, HL, cursor and media
        PUBLIC raw_write
raw_write:
        ld a, 1

        ; Limit reads at EOF and reject out-of-range writes in full.
        ; The physical driver always sees zero origin for raw transfers.
        ; Parameters:
        ;       A - Zero for read, one for write, other inputs as above
        ; Returns:
        ;       A - Status, BC - Bytes successfully transferred
        ; Alters:
        ;       AF, BC, DE, HL, cursor and transfer destination
raw_transfer:
        push ix
        push hl
        pop ix
        call @transfer
        pop ix
        or a
        ret z
        ld bc, 0
        ret
@transfer:
        ld h, a
        ld a, (ix + raw_mode_t)
        dec a
        bit 0, h
        jr z, @read
        or a
        ld a, ERR_READ_ONLY
        ret z
        ld a, (ix + raw_letter_t)
        or a
        ld a, ERR_ALREADY_MOUNTED
        ret nz
        jr @range
@read:
        cp O_WRONLY
        ld a, ERR_BAD_MODE
        ret z
@range:
        push de
        ld a, h
        ld hl, (ix + raw_limit_t)
        ld de, (ix + raw_cursor_t)
        or a
        sbc hl, de
        push hl
        ld hl, (ix + raw_limit_t + 2)
        ld de, (ix + raw_cursor_t + 2)
        sbc hl, de
        pop hl
        pop de
        jr nz, @ready
        sbc hl, bc
        jr nc, @ready
        or a
        ld a, ERR_INVALID_OFFSET
        ret nz
        add hl, bc
        ld bc, hl
        xor a
@ready:
        ld h, a
        ld a, b
        or c
        ret z
        ld a, h
        ld hl, (ix + raw_cursor_t + 2)
        push hl
        ld hl, (ix + raw_cursor_t)
        push hl
        ld hl, (ix + raw_driver_t)
        or a
        jr nz, @write
        call zos_disk_read_exact
        jr @restore
@write:
        call zos_disk_write_exact
@restore:
        pop hl
        pop hl
        or a
        ret nz
        ld hl, (ix + raw_cursor_t)
        add hl, bc
        ld (ix + raw_cursor_t), hl
        ret nc
        ld hl, (ix + raw_cursor_t + 2)
        inc hl
        ld (ix + raw_cursor_t + 2), hl
        ret

        ; Query geometry or mounts, synchronize or detach all volumes.
        ; Parameters:
        ;       HL - Device state, C - Command, DE - Result buffer for GET_INFO or GET_MOUNTS
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_INVALID_PARAMETER or device error
        ; Alters:
        ;       AF, BC, DE, HL, result buffer, mount tables and caches
        PUBLIC raw_ioctl
raw_ioctl:
        ld a, c
        cp DISK_SYNC
        jr z, @sync
        cp DISK_UNMOUNT_ALL
        jr z, @detach
        ld bc, DISK_INFO_SIZE
        or a
        jr z, @copy
        cp DISK_GET_MOUNTS
        jr nz, @invalid
        ld bc, raw_first_t
        add hl, bc
        ld bc, 5
@copy:
        ld a, d
        cp 0x40
        jr c, @invalid
        call zos_check_buffer_size
        or a
        ret nz
        push hl
        call zos_sys_remap_de_page_2
        pop hl
        ldir
        xor a
        ret
@invalid:
        ld a, ERR_INVALID_PARAMETER
        ret
@detach:
        push ix
        push hl
        pop ix
        call raw_detach_all
        pop ix
        ret
@sync:
        push ix
        push hl
        pop ix
        call raw_sync
        pop ix
        ret

        ; TF writes wait for programming to finish. Flush CF write-back
        ; storage when the device advertises support.
        ; Parameters:
        ;       IX - Device state
        ; Returns:
        ;       A - ERR_SUCCESS or device error
        ; Alters:
        ;       AF, BC, DE, HL
raw_sync:
    IF CONFIG_TARGET_ENABLE_COMPACTFLASH
        ld hl, (ix + raw_driver_t)
        ld bc, _cf_driver
        or a
        sbc hl, bc
        jp z, cf_sync
    ENDIF
        xor a
        ret
