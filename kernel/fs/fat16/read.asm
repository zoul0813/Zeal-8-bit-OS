; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        ; Compare the current byte offset with the end of the file or directory.
        ; Parameters:
        ;       fat16_file_offset - Unsigned 32-bit byte offset
        ;       fat16_file_size - Unsigned 32-bit size
        ; Returns:
        ;       Carry set if the offset is below the size, clear otherwise
        ; Alters:
        ;       F, DE, HL
compare_offset:
        ld hl, (fat16_file_offset)
        ld de, (fat16_file_size)
        or a
        sbc hl, de
        ld hl, (fat16_file_offset + 2)
        ld de, (fat16_file_size + 2)
        sbc hl, de
        ret
;

        ; Limit a transfer to the current physical block. The disk layer
        ; already limited file reads to EOF. Writes can extend the file.
        ; Parameters:
        ;       BC - Remaining byte count
        ; Returns:
        ;       BC - Bytes up to the next 512-byte boundary
        ; Alters:
        ;       AF, BC, DE, HL
block_count:
        ld hl, (fat16_file_offset)
        ld a, h
        and 1
        ld h, a
        ex de, hl
        ld hl, MAX_BUFFER_SIZE
        or a
        sbc hl, de
        sbc hl, bc
        ret nc
        add hl, bc
        ld bc, hl
        ret
;

        ; Advance the local byte offset only after a complete transfer.
        ; Parameters:
        ;       BC - Bytes transferred
        ; Returns:
        ;       A - ERR_SUCCESS
        ; Alters:
        ;       AF, HL and fat16_file_offset
advance_offset:
        ld hl, (fat16_file_offset)
        add hl, bc
        ld (fat16_file_offset), hl
        jr nc, @done
        ld hl, (fat16_file_offset + 2)
        inc hl
        ld (fat16_file_offset + 2), hl
@done:
        xor a
        ret
;

        ; Read directly into mapped user memory. The VFS owns the descriptor
        ; offset, so only the local cursor advances between physical blocks.
        ; Parameters:
        ;       BC - Nonzero byte count limited to EOF by zos_disk_read
        ;       DE - Mapped destination
        ; Returns:
        ;       A - ERR_SUCCESS, chain or disk error
        ;       BC - Bytes read on success
        ; Alters:
        ;       AF, BC, DE, HL, cursor, chain cache and destination
read_file:
        push bc
@next:
        push bc
        push de
        call block_count
        push bc
        call byte_address
        pop bc
        jr nz, @error
        ; The saved destination is below the count and 32-bit disk offset.
        push bc
        push de
        push hl
        ld hl, 6
        add hl, sp
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld hl, (fat16_disk_driver)
        call zos_disk_read_exact
        pop hl
        pop hl
        pop bc
        or a
        jr nz, @error
        call advance_offset
        pop hl
        add hl, bc
        ex de, hl
        pop hl
        or a
        sbc hl, bc
        ld bc, hl
        jr nz, @next
        pop bc
        ret
@error:
        pop hl
        pop hl
        pop bc
        cp ERR_NO_MORE_ENTRIES
        ret nz
        jp bad_chain
;

        ; Convert the 32-bit cursor to a physical byte address.
        ; Parameters:
        ;       fat16_file_first - Starting cluster, zero for the root
        ;       fat16_file_offset - Byte offset within the file or directory
        ; Returns:
        ;       DEHL - Volume byte offset on success
        ;       A - ERR_SUCCESS, ERR_NO_MORE_ENTRIES, chain or disk error
        ; Alters:
        ;       AF, BC, DE, HL and disk cache
byte_address:
        ld hl, (fat16_file_first)
        ld a, h
        or l
        jr nz, @chain
        ; The root is a fixed contiguous range outside the cluster chain.
        ld hl, (fat16_disk_rootAddress)
        ld de, (fat16_disk_rootAddress + 2)
        ld bc, (fat16_file_offset)
        add hl, bc
        ex de, hl
        ld bc, (fat16_file_offset + 2)
        adc hl, bc
        ex de, hl
        xor a
        ret
@chain:
        ; Work in 256-byte units. The low byte passes through unchanged.
        ; The boot sector supplied the shift count and intra-cluster mask.
        ld hl, (fat16_file_offset + 1)
        ld a, (cluster_shift)
        ld b, a
        ld a, (fat16_file_offset + 3)
@divide:
        srl a
        rr h
        rr l
        djnz @divide
        or a
        jp nz, bad_chain
        call find_cluster
        ret nz
        dec hl
        dec hl
        ld a, (cluster_shift)
        ld b, a
        xor a
@scale:
        add hl, hl
        rla
        djnz @scale
        ld d, a
        ld e, h
        ld h, l
        ld bc, (cluster_mask)
        ld a, (fat16_file_offset + 1)
        and c
        or h
        ld h, a
        ld a, (fat16_file_offset + 2)
        and b
        or e
        ld e, a
        ld a, (fat16_file_offset)
        ld l, a
        ld bc, (fat16_disk_dataAddress)
        add hl, bc
        ex de, hl
        ld bc, (fat16_disk_dataAddress + 2)
        adc hl, bc
        ex de, hl
        xor a
        ret
;
