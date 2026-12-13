; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

    INCLUDE "osconfig.asm"
    INCLUDE "errors_h.asm"
    INCLUDE "drivers_h.asm"
    INCLUDE "fs/volume_h.asm"

    SECTION KERNEL_TEXT

    ; Convert a byte offset within the current transfer to a physical LBA.
    ; Raw and whole-disk transfers use a zero origin. Add after dividing so
    ; partitions above the 4 GiB byte boundary remain accessible.
        ; Parameters:
        ;       DEHL - Relative byte offset
        ; Returns:
        ;       DEHL - Absolute sector number
        ; Alters:
        ;       F, DE, HL
    PUBLIC zos_disk_sector
zos_disk_sector:
    srl d
    rr e
    rr h
    ld l, h
    ld h, e
    ld e, d
    ld d, 0
  IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
    push bc
    ld bc, (transfer_origin)
    add hl, bc
    ld bc, (transfer_origin + 2)
    ex de, hl
    adc hl, bc
    ex de, hl
    pop bc
  ENDIF
    ret

  IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
    SECTION KERNEL_BSS
transfer_origin: DEFS 4

    ; Keep vectors out of the registered driver list. ZealFS closes
    ; its file via the vector, independently of the raw cursor. Only
    ; read, write, open and close are callable. Resolve #X: aliases to
    ; the physical driver before dispatching raw operations.
    ASSERT(driver_read_t == 6 && driver_write_t == 8)
    ASSERT(driver_open_t == 10 && driver_close_t == 12)
    MACRO VOLUME_VECTOR record, slot
        DEFW record
        DEFB slot, 0, 0, 0
        DEFW $ + 8
        DEFW $ + 12
        DEFW volume_close, volume_close
        ld hl, record
        jp volume_read
        ld hl, record
        jp volume_write
    ENDM

    MACRO VOLUME_GROUP storage
        VOLUME_VECTOR storage, 0
        VOLUME_VECTOR storage + volume_end_t, 1
        VOLUME_VECTOR storage + 2 * volume_end_t, 2
        VOLUME_VECTOR storage + 3 * volume_end_t, 3
    ENDM

    SECTION KERNEL_TEXT
volume_vectors:
  IF CONFIG_TARGET_ENABLE_COMPACTFLASH
    SECTION KERNEL_BSS
cf_records: DEFS VOLUME_COUNT * volume_end_t
    SECTION KERNEL_TEXT
    PUBLIC cf_volumes
cf_volumes:
    VOLUME_GROUP cf_records
    ASSERT($ - cf_volumes == VOLUME_COUNT * VOLUME_VECTOR_SIZE)
  ENDIF
  IF CONFIG_TARGET_ENABLE_TFCARD
    SECTION KERNEL_BSS
tf_records: DEFS VOLUME_COUNT * volume_end_t
    SECTION KERNEL_TEXT
    PUBLIC tf_volumes
tf_volumes:
    VOLUME_GROUP tf_records
    ASSERT($ - tf_volumes == VOLUME_COUNT * VOLUME_VECTOR_SIZE)
  ENDIF
volume_vectors_end:

    ; Resolve a logical driver without interpreting unrelated driver bytes.
        ; Parameters:
        ;       HL - Driver address
        ; Returns:
        ;       HL - Physical driver, carry set for a partition
        ; Alters:
        ;       AF, HL
    PUBLIC volume_physical
volume_physical:
    push de
    ld de, volume_vectors
    or a
    sbc hl, de
    jr c, @outside
    ld de, volume_vectors_end - volume_vectors
    or a
    sbc hl, de
    ld de, volume_vectors_end
    jr nc, @outside
    add hl, de
    ld e, (hl)
    inc hl
    ld d, (hl)
    ex de, hl
    ld e, (hl)
    inc hl
    ld d, (hl)
    ex de, hl
    pop de
    scf
    ret
@outside:
    add hl, de
    pop de
    or a
    ret

    ; Volume opens and closes have no physical descriptor to release.
        ; Parameters:
        ;       None
        ; Returns:
        ;       A - ERR_SUCCESS
        ; Alters:
        ;       AF
volume_close:
    xor a
    ret

    ; Read or write through a partition vector. Check the sector containing
    ; the last byte, including partial sectors, before touching the device.
        ; Parameters:
        ;       HL - Volume record, DE - Buffer, BC - Count
        ;       Stack - Relative byte offset (high word first), return address
        ; Returns:
        ;       A - Status, BC - Bytes transferred
        ; Alters:
        ;       AF, BC, DE, HL, buffer or media
volume_read:
    xor a
    jr volume_transfer
volume_write:
    ld a, 1
volume_transfer:
    push ix
    push hl
    pop ix
    push de
    push af
    ld hl, 6
    add hl, sp
    ld e, (hl)
    inc hl
    ld d, (hl)
    inc hl
    ld a, (hl)
    inc hl
    ld h, (hl)
    ld l, a
    ld a, b
    or c
    jp z, @empty
    dec bc
    add hl, bc
    inc bc
    jr nc, @last
    inc de
    ld a, d
    or e
    jp z, @invalid
@last:
    call zos_disk_sector
    push bc
    ld bc, (ix + volume_length_t)
    or a
    sbc hl, bc
    ex de, hl
    ld bc, (ix + volume_length_t + 2)
    sbc hl, bc
    pop bc
    jr nc, @invalid
    ld hl, (ix + volume_start_t)
    ld (transfer_origin), hl
    ld hl, (ix + volume_start_t + 2)
    ld (transfer_origin + 2), hl
    ld hl, (ix + volume_driver_t)
    pop af
    pop de
    or a
    jr nz, @write
    GET_DRIVER_READ()
    jr @dispatch
@write:
    GET_DRIVER_WRITE()
@dispatch:
    ; Insert a return address behind the two offset words. Disk transfers
    ; are synchronous, so only this call observes the partition origin.
    push iy
    push hl
    pop iy
    ld ix, 4
    add ix, sp
    ld hl, @done
    push hl
    ld hl, (ix + 2)
    push hl
    ld hl, (ix + 0)
    push hl
    xor a
    jp (iy)
@done:
    ld hl, 0
    ld (transfer_origin), hl
    ld (transfer_origin + 2), hl
    pop iy
    pop ix
    pop hl
    pop hl
    ret
@invalid:
    ld a, ERR_INVALID_OFFSET
    ld bc, 0
@empty:
    pop hl
    pop de
    pop ix
    pop hl
    pop hl
    or a
    ret
  ENDIF
