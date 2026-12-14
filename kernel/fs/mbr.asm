; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
; SPDX-FileCopyrightText: 2025 Zeal 8-bit Computer <contact@zeal8bit.com>
;
; SPDX-License-Identifier: Apache-2.0

    INCLUDE "osconfig.asm"
    INCLUDE "errors_h.asm"
    INCLUDE "disks_h.asm"
    INCLUDE "utils_h.asm"
    INCLUDE "fs/volume_h.asm"
  IF CONFIG_KERNEL_RAW_DISKS
    INCLUDE "rawdisk_h.asm"
    EXTERN raw_find
  ENDIF

    SECTION KERNEL_BSS
    ; Limit advertised by the current partition during a mount probe.
    ; A direct volume has no MBR and uses zero.
    PUBLIC mbr_partition_blocks
mbr_partition_blocks: DEFS 4

  IF CONFIG_TARGET_ENABLE_COMPACTFLASH || CONFIG_TARGET_ENABLE_TFCARD
    PUBLIC partition_table
    ; Keep the table outside the shared VFS buffer while each filesystem
    ; probes its own header. The first four bytes of each copied entry
    ; hold its exclusive ending LBA after validation.
    SECTION KERNEL_BSS
partition_table: DEFS 66
partition_limit: DEFS 4
    SECTION KERNEL_FS_TEXT

    ; Read the primary table, validating all extents before overlap checks.
        ; Parameters:
        ;       IX - Physical driver
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_INVALID_FILESYSTEM or disk error
        ; Alters:
        ;       AF, BC, DE, HL, IX, partition table and device capacity
    PUBLIC mbr_read_table
mbr_read_table:
    ld hl, 0
    push hl
    ld hl, 446
    push hl
    ld de, partition_table
    ld bc, 66
    push ix
    pop hl
    call zos_disk_read_exact
    pop hl
    pop hl
    or a
    ret nz
    ld hl, (partition_table + 64)
    ld de, 0xaa55
    or a
    sbc hl, de
    ld a, ERR_INVALID_FILESYSTEM
    ret nz
    ld hl, 0xffff
    ld (partition_limit), hl
    ld (partition_limit + 2), hl
  IF CONFIG_KERNEL_RAW_DISKS
    push ix
    pop hl
    call raw_find
    jr nz, @unknown
    ; Whole volumes need no capacity query. A raw open has already
    ; refreshed the count. At boot query it only after finding an MBR.
    push hl
    pop ix
    ld a, (ix + raw_sectors_t)
    or (ix + raw_sectors_t + 1)
    or (ix + raw_sectors_t + 2)
    or (ix + raw_sectors_t + 3)
    jr nz, @known
    ld hl, (ix + raw_capacity_t)
    CALL_HL()
    or a
    jr z, @known
    ; Keep the device available for a later raw open, but never publish
    ; partitions whose physical bounds we could not check.
    ld a, ERR_INVALID_FILESYSTEM
    ret
@known:
    push ix
    pop hl
    ld de, raw_sectors_t
    add hl, de
    ld de, partition_limit
    ld bc, 4
    ldir
@unknown:
  ENDIF
    ld ix, partition_table
    ld b, VOLUME_COUNT
@validate:
    push bc
    call validate_extent
    ld bc, 16
    add ix, bc
    pop bc
    djnz @validate
    xor a
    ret

    ; Reject invalid status, zero start/length, wrap and out-of-device extents.
        ; Parameters:
        ;       IX - Copied MBR entry
        ; Returns:
        ;       Entry type cleared on failure, end LBA stored on success
        ; Alters:
        ;       AF, DE, HL, copied entry
validate_extent:
    ld a, (ix + 0)
    and 0x7f
    jr nz, @bad
    ld hl, (ix + 8)
    ld de, (ix + 10)
    ld a, h
    or l
    or d
    or e
    jr z, @bad
    ld a, (ix + 12)
    or (ix + 13)
    or (ix + 14)
    or (ix + 15)
    jr z, @bad
    ld de, (ix + 12)
    add hl, de
    ld (ix + 0), hl
    ld hl, (ix + 10)
    ld de, (ix + 14)
    adc hl, de
    jr c, @bad
    ld (ix + 2), hl
    ld hl, (partition_limit)
    ld de, (ix + 0)
    or a
    sbc hl, de
    ld hl, (partition_limit + 2)
    ld de, (ix + 2)
    sbc hl, de
    ret nc
@bad:
    ld (ix + 4), 0
    ret

    ; Protect other partitions, including filesystems unknown to ZOS.
        ; Parameters:
        ;       IX - Valid candidate
        ; Returns:
        ;       Carry set if another extent intersects the candidate
        ; Alters:
        ;       AF, B, DE, HL
    PUBLIC mbr_check_overlap
mbr_check_overlap:
    push iy
    ld iy, partition_table
    ld b, VOLUME_COUNT
@entry:
    push ix
    pop hl
    push iy
    pop de
    or a
    sbc hl, de
    jr z, @advance
    ld a, (iy + 4)
    or a
    jr z, @advance
    ld hl, (ix + 8)
    ld de, (iy + 0)
    sbc hl, de
    ld hl, (ix + 10)
    ld de, (iy + 2)
    sbc hl, de
    jr nc, @advance
    ld hl, (iy + 8)
    ld de, (ix + 0)
    or a
    sbc hl, de
    ld hl, (iy + 10)
    ld de, (ix + 2)
    sbc hl, de
    jr c, @done
@advance:
    ld de, 16
    add iy, de
    djnz @entry
    or a
@done:
    pop iy
    ret
  ENDIF
