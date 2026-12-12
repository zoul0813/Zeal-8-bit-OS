; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

    INCLUDE "osconfig.asm"
    INCLUDE "errors_h.asm"
    INCLUDE "disks_h.asm"
    INCLUDE "fs/mbr_h.asm"

    EXTERN _vfs_work_buffer

    SECTION KERNEL_FS_TEXT

    ; Probe a removable disk at sector zero, then check primary partitions
    ; if MBR support is enabled. Rawtable requires an explicit mount.
        ; Parameters:
        ;       A - Drive letter assigned by the device
        ;       HL - Disk driver
        ;       DE - Address of the driver's four-byte starting LBA
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_INVALID_FILESYSTEM, driver or mount error
        ; Alters:
        ;       AF, BC, DE, HL, starting LBA, VFS scratch and disk cache
    PUBLIC zos_disks_mount_auto
zos_disks_mount_auto:
    push ix
    push iy
    push hl
    pop ix
    push de
    pop iy
    ld hl, 0
    ld (iy + 0), hl
    ld (iy + 2), hl
    push af
    call mount_volume
    pop bc
  IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
    ; Only a format mismatch permits another probe. Do not hide I/O errors.
    cp ERR_INVALID_FILESYSTEM
    jr nz, @done
    ld a, b
    call mount_partition
@done:
  ENDIF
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
    ; Prefer the existing ZealFS partition, then the standard FAT16 types.
    ; The type only selects a candidate. Validate the volume before mounting.
        ; Parameters:
        ;       A - Drive letter
        ;       IX - Disk driver
        ;       IY - Address of the driver's starting LBA
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_INVALID_FILESYSTEM, driver or mount error
        ; Alters:
        ;       AF, BC, DE, HL, starting LBA, VFS scratch and disk cache
mount_partition:
    push af
    ; Read the four partition entries and the MBR signature.
    ld hl, 0
    push hl
    ld hl, 446
    push hl
    ld bc, 66
    ld de, _vfs_work_buffer
    push ix
    pop hl
    call zos_disk_read_exact
    pop hl
    pop hl
    pop bc
    or a
    ret nz
    push bc
    ld bc, partition_types
@next:
    ld a, (bc)
    inc bc
    or a
    jr z, @invalid
    ld e, a
    push bc
    ld hl, _vfs_work_buffer
    call mbr_search_table
    pop bc
    cp ERR_NO_SUCH_ENTRY
    jr z, @next
    or a
    jr nz, @invalid
    ld a, d
    or e
    or h
    or l
    jr z, @invalid
    ld (iy + 0), hl
    ld (iy + 2), de
    pop bc
    ld a, b
    jp mount_volume
@invalid:
    pop bc
    ld a, ERR_INVALID_FILESYSTEM
    ret
;

partition_types:
  IF CONFIG_KERNEL_ENABLE_ZEALFS_SUPPORT
    DEFB 'Z'
  ENDIF
  IF CONFIG_KERNEL_ENABLE_FAT16_SUPPORT
    DEFB 0x04, 0x06, 0x0e
  ENDIF
    DEFB 0
  ENDIF
