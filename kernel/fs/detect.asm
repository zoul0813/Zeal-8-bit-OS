; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

    INCLUDE "osconfig.asm"
    INCLUDE "errors_h.asm"
    INCLUDE "strutils_h.asm"
    INCLUDE "disks_h.asm"
    INCLUDE "fs/mbr_h.asm"
    INCLUDE "fs/volume_h.asm"

    SECTION KERNEL_FS_TEXT

    ; Probe a removable disk at sector zero, then check primary partitions
    ; if MBR support is enabled. Rawtable requires an explicit mount.
        ; Parameters:
        ;       A - Drive letter assigned by the device
        ;       HL - Disk driver
        ;       DE - First logical volume vector when MBR support is enabled
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_INVALID_FILESYSTEM, driver or mount error
        ; Alters:
        ;       AF, BC, DE, HL, volume records, VFS scratch and disk cache
    PUBLIC zos_disks_mount_auto
zos_disks_mount_auto:
    push ix
    push iy
    push hl
    pop ix
    push de
    pop iy
    call to_upper
    jr nc, @valid
    ld a, ERR_INVALID_PARAMETER
    jr @done
@valid:
    push af
    call mount_volume
    pop bc
  IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
    ; Only a format mismatch permits another probe. Do not hide I/O errors.
    cp ERR_INVALID_FILESYSTEM
    jr nz, @done
    ld a, b
    call mount_partition
  ENDIF
@done:
    pop iy
    pop ix
    or a
    ret
;

    ; Mount a validated volume at the driver's current base sector.
        ; Parameters:
        ;       A - Drive letter
        ;       IX - Driver structure
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_INVALID_FILESYSTEM, driver or mount error
        ; Alters:
        ;       AF, BC, DE, HL, VFS scratch and disk cache
mount_volume:
  IF CONFIG_KERNEL_ENABLE_FAT16_SUPPORT
    ; Try the next filesystem only if this one did not recognize the volume.
    push af
    push ix
    pop hl
    ld e, FS_FAT16
    call zos_disks_mount
    pop bc
    cp ERR_INVALID_FILESYSTEM
    ret nz
    ld a, b
  ENDIF
  IF CONFIG_KERNEL_ENABLE_ZEALFS_SUPPORT
    ld e, FS_ZEALFS
    push ix
    pop hl
    jp zos_disks_mount
  ELSE
    ld a, ERR_INVALID_FILESYSTEM
    ret
  ENDIF
;

  IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
    SECTION KERNEL_BSS
partition_device: DEFS 2
    SECTION KERNEL_FS_TEXT

    ; Probe all four primary slots in disk order. Unsupported filesystems,
    ; missing slots and failed probes leave holes in the drive-letter range.
        ; Parameters:
        ;       A - First drive letter, IX - Physical driver, IY - First vector
        ; Returns:
        ;       A - Success if any mounted, otherwise probe error
        ; Alters:
        ;       AF, BC, DE, HL, IX, IY, table, volume records and disk caches
mount_partition:
    ld (partition_device), ix
    push af
    call mbr_read_table
    pop bc
    or a
    ret nz
    ; Resolve overlaps before filtering unsupported entries. Check
    ; every requested letter before publishing the first partition.
    ld ix, partition_table
    push bc
    ld c, VOLUME_COUNT
@preflight:
    ld a, (ix + 4)
  IF CONFIG_KERNEL_ENABLE_ZEALFS_SUPPORT
    cp 0x5a
    jr z, @candidate
  ENDIF
  IF CONFIG_KERNEL_ENABLE_FAT16_SUPPORT
    cp 4
    jr z, @candidate
    cp 6
    jr z, @candidate
    cp 14
    jr z, @candidate
  ENDIF
    jr @advance
@candidate:
    push bc
    call mbr_check_overlap
    pop bc
    jr c, @advance
    ld a, b
    cp 'Z' + 1
    ld a, ERR_INVALID_PARAMETER
    jp nc, @conflict
    ld a, b
    push bc
    call zos_disks_get_driver_and_fs
    pop bc
    or a
    ld a, ERR_ALREADY_MOUNTED
    jp z, @conflict
    ; Byte 5 is unused CHS data. Mark this slot for probing.
    ld (ix + 5), 1
    jr @step
@advance:
    ld (ix + 5), 0
@step:
    inc b
    ld de, 16
    add ix, de
    dec c
    jr nz, @preflight
    pop bc
    ld c, ERR_INVALID_FILESYSTEM
    ld ix, partition_table
@slot:
    ld a, (ix + 5)
    or a
    jr z, @next
    push bc
    ld de, (iy + 0)
    ld hl, (partition_device)
    ex de, hl
    ld (hl), e
    inc hl
    ld (hl), d
    inc hl
    ex de, hl
    push ix
    pop hl
    ld bc, 8
    add hl, bc
    ldir
    ld hl, (ix + 12)
    ld (mbr_partition_blocks), hl
    ld hl, (ix + 14)
    ld (mbr_partition_blocks + 2), hl
    pop bc
    push bc
    push ix
    push iy
    push iy
    pop ix
    ld a, b
    call mount_volume
    pop iy
    pop ix
    pop bc
    ; Preserve success across later empty or invalid slots.
    inc c
    dec c
    jr z, @next
    cp ERR_INVALID_FILESYSTEM
    jr z, @next
    ld c, a
@next:
    inc b
    ld de, VOLUME_VECTOR_SIZE
    add iy, de
    ld de, 16
    add ix, de
    ld hl, partition_table + 64
    push ix
    pop de
    or a
    sbc hl, de
    jp nz, @slot
    ld hl, 0
    ld (mbr_partition_blocks), hl
    ld (mbr_partition_blocks + 2), hl
    ld a, c
    ret

@conflict:
    pop bc
    ret

  ENDIF
