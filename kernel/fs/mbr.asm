; SPDX-FileCopyrightText: 2025 Zeal 8-bit Computer <contact@zeal8bit.com>
;
; SPDX-License-Identifier: Apache-2.0

    INCLUDE "errors_h.asm"

    SECTION KERNEL_BSS
    ; Limit advertised by the current partition during a mount probe.
    ; A direct volume has no MBR and uses zero.
    PUBLIC mbr_partition_blocks
mbr_partition_blocks: DEFS 4

    SECTION KERNEL_FS_TEXT

    ; Search the given partition type in the MBR header. If found, the first one will
    ; be returned. The LBA start partition will be returned, CHS is ignored.
    ; Parameters:
    ;   E  - Partition type to look for
    ;   HL - Buffer containing the MBR data (512 bytes), can be unaligned
    ; Returns:
    ;   A - ERR_SUCCESS if the partition was found
    ;       ERR_NO_SUCH_ENTRY if there is no such partition
    ;       ERR_INVALID_FILESYSTEM if the buffer is not an MBR
    ;   BC - Address of the matching partition type on success
    ;   DEHL - LBA of the first absolute sector in the partition
    ; Alters:
    ;   A, BC, DE, HL
    PUBLIC mbr_search_partition
mbr_search_partition:
    ld bc, 446
    add hl, bc
;

    ; Search only the partition table and signature, without a sector buffer.
        ; Parameters:
        ;       HL - Last 66 bytes of sector zero
        ;       E - Partition type to find
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_NO_SUCH_ENTRY or ERR_INVALID_FILESYSTEM
        ;       BC - Address of the matching partition type on success
        ;       DEHL - Starting LBA on success
        ; Alters:
        ;       AF, BC, DE, HL
    PUBLIC mbr_search_table
mbr_search_table:
    ld bc, 66
    add hl, bc
    ; Last byte should be 0xAA
    dec hl
    ld a, 0xaa
    cp (hl)
    jr nz, _mbr_search_invalid
    ; The byte before that should be 0x55
    dec hl
    ld a, 0x55
    cp (hl)
    jr nz, _mbr_search_invalid
    ; Valid MBR! Make HL point to original_HL + 0x1be + 4 (partition type field)
    ld bc, -60 ; -510 + 0x1be + 4
    add hl, bc
    ; HL points to the first partition
    ld b, 4
    ld c, 16
_mbr_search_next:
    ; Check the partition type
    ld a, (hl)
    cp e
    jr z, _mbr_search_found
    ; Not found, go to the next entry
    ; HL += C
    ld a, c
    add l
    ld l, a
    adc h
    sub l
    ld h, a
    djnz _mbr_search_next
    ; Not found
    ld a, ERR_NO_SUCH_ENTRY
    ret
_mbr_search_found:
    ld b, h
    ld c, l
    ; Found a matching partition type! Skip the CHS address, get the LBA address
    inc hl  ; Skip partition type
    inc hl  ; CHS 0
    inc hl  ; CHS 1
    inc hl  ; CHS 2
    ; Dereference the LBA address
    ld e, (hl)
    inc hl
    ld d, (hl)
    inc hl
    ld a, (hl)
    inc hl
    ld h, (hl)
    ld l, a
    ex de, hl
    xor a   ; ERR_SUCCESS
    ret
_mbr_search_invalid:
    ld a, ERR_INVALID_FILESYSTEM
    ret
