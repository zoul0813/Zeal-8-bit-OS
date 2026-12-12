; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        ; All offsets are relative to the mounted volume.
        ; Both cards accept aligned 512-byte writes. A FAT logical sector can
        ; contain several of these blocks.
        SECTION KERNEL_BSS
block_buffer:       DEFS MAX_BUFFER_SIZE
block_address:      DEFS 4
write_source:       DEFS 2
link_address:       DEFS 4
link_value:         DEFS 2
old_link:           DEFS 2
new_cluster:        DEFS 2
next_free:          DEFS 2

        SECTION KERNEL_FS_TEXT

        ; Read the block containing a byte address, retaining the aligned address.
        ; Parameters:
        ;       DEHL - Volume byte offset
        ; Returns:
        ;       A - ERR_SUCCESS or disk error
        ;       HL - Pointer to the requested byte on success
        ; Alters:
        ;       AF, BC, DE, HL, block_address and block_buffer
load_block:
        ld a, h
        and 1
        ld b, a
        ld c, l
        res 0, h
        ld l, 0
        push bc
        ; A valid cached block is always aligned. The low bit is set on
        ; failed I/O and after direct transfers that bypass the buffer.
        ld bc, (block_address)
        or a
        sbc hl, bc
        add hl, bc
        jr nz, @miss
        ex de, hl
        ld bc, (block_address + 2)
        or a
        sbc hl, bc
        add hl, bc
        ex de, hl
        jr nz, @miss
        xor a
        jr @buffer
@miss:
        call fetch_block
@buffer:
        pop bc
        ld hl, block_buffer
        add hl, bc
        or a
        ret
;

        ; Read a physical block, bypassing any previous disk or cached data.
        ; Parameters:
        ;       DEHL - Aligned volume byte address
        ; Returns:
        ;       A - ERR_SUCCESS or driver error
        ; Alters:
        ;       AF, BC, DE, HL, block_address and block_buffer
fetch_block:
        ld (block_address), hl
        ld (block_address + 2), de
        push de
        push hl
        ld hl, (fat16_disk_driver)
        ld de, block_buffer
        ld bc, MAX_BUFFER_SIZE
        call zos_disk_read_exact
        pop hl
        pop hl
        jr block_result
;

        ; Write the complete block back to the same location.
        ; Parameters:
        ;       block_address, block_buffer - Destination and contents
        ; Returns:
        ;       A - ERR_SUCCESS or disk error
        ; Alters:
        ;       AF, BC, DE, HL and disk contents
save_block:
        ld de, (block_address + 2)
        ld hl, (block_address)
        ld bc, block_buffer
        jr write_block
;

        ; Write a complete physical block directly from the supplied buffer.
        ; Parameters:
        ;       DEHL - Aligned volume byte offset
        ;       BC - Source address
        ; Returns:
        ;       A - ERR_SUCCESS or disk error
        ; Alters:
        ;       AF, BC, DE, HL, disk contents and cache validity
write_block:
        push de
        push hl
        ld de, bc
        ld hl, (fat16_disk_driver)
        ld bc, MAX_BUFFER_SIZE
        call zos_disk_write_exact
        pop hl
        pop hl
;

        ; Invalidate a partially read or unsuccessfully written block.
        ; Parameters:
        ;       A - Disk status
        ; Returns:
        ;       A - Unchanged, Z on success
        ; Alters:
        ;       F, HL and block_address on failure
block_result:
        or a
        ret z
        ld hl, block_address
        set 0, (hl)
        ret
;

        ; Replace a range within one block, preserving both surrounding ranges.
        ; Parameters:
        ;       DEHL - Byte address
        ;       BC - Nonzero count up to the next block boundary
        ;       write_source - Source address
        ; Returns:
        ;       A - ERR_SUCCESS or disk error
        ; Alters:
        ;       AF, BC, DE, HL, block scratch and disk contents
store_bytes:
        ; A whole-block write needs neither a disk read nor a buffer copy.
        ld a, b
        cp MAX_BUFFER_SIZE / 256
        jr nz, @partial
        ld a, 1
        ld (block_address), a
        ld bc, (write_source)
        jr write_block
@partial:
        push bc
        call load_block
        pop bc
        ret nz
        ex de, hl
        ld hl, (write_source)
        ldir
        jp save_block
;

        ; Change a FAT16 link in every copy of the allocation table. Check
        ; that the old values agree before changing any copy.
        ; Parameters:
        ;       HL - Validated cluster
        ;       DE - New link, zero to release or FFFFh for end of chain
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_ENTRY_CORRUPTED or disk error
        ; Alters:
        ;       AF, BC, DE, HL, link and block scratch, FAT and chain cache
set_link:
        ld (link_value), de
        call check_link
        ret nz
        ld hl, 0
        ld (fat16_disk_first), hl
        ld hl, link_value
        ld (write_source), hl
        ld a, (fat16_disk_fats)
        ld b, a
        call write_links
        ret z
        ; A failed device write can leave copies out of step. Try to restore
        ; every copy already touched, including the one reporting the error.
        push af
        ld a, (fat16_disk_fats)
        sub b
        inc a
        ld b, a
        ld hl, old_link
        ld (write_source), hl
        call write_links
        pop af
        ret
;

        ; Check the same entry in every FAT before modifying a chain.
        ; Parameters:
        ;       HL - Validated cluster
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_ENTRY_CORRUPTED or disk error
        ;       old_link - Current link
        ;       link_address - Address in the first FAT
        ; Alters:
        ;       AF, BC, DE, HL and link scratch
check_link:
        call fat16_link_address
        ld (link_address), hl
        ld (link_address + 2), de
        ld a, (fat16_disk_fats)
        ld b, a
@check:
        push bc
        push de
        push hl
        ld hl, (fat16_disk_driver)
        ld de, fat16_disk_link
        ld bc, 2
        call zos_disk_read_exact
        pop hl
        pop de
        pop bc
        ret nz
        ld a, (fat16_disk_fats)
        cp b
        jr nz, @compare
        push hl
        ld hl, (fat16_disk_link)
        ld (old_link), hl
        pop hl
        jr @next
@compare:
        push hl
        push de
        ld hl, (old_link)
        ld de, (fat16_disk_link)
        or a
        sbc hl, de
        pop de
        pop hl
        jp nz, bad_chain
@next:
        call next_fat
        djnz @check
        xor a
        ret
;

        ; Apply the same two-byte change to consecutive FAT copies.
        ; Parameters:
        ;       B - Number of copies
        ;       link_address, write_source - First entry and new value
        ; Returns:
        ;       A - ERR_SUCCESS or disk error
        ;       B - Number of copies remaining, including a failed write
        ; Alters:
        ;       AF, BC, DE, HL, block scratch and FAT
write_links:
        ld hl, (link_address)
        ld de, (link_address + 2)
@write:
        push bc
        push de
        push hl
        ld bc, 2
        call store_bytes
        pop hl
        pop de
        pop bc
        ret nz
        call next_fat
        djnz @write
        xor a
        ret
;

        ; Advance an entry address by one complete FAT.
        ; Parameters:
        ;       DEHL - Volume byte offset
        ; Returns:
        ;       DEHL - Corresponding byte in the next copy
        ; Alters:
        ;       AF, DE, HL
next_fat:
        push bc
        ld bc, (fat_bytes)
        add hl, bc
        ex de, hl
        ld bc, (fat_bytes + 2)
        adc hl, bc
        ex de, hl
        pop bc
        ret
;

        ; Find a free FAT entry without crossing the last data cluster.
        ; Inspect 256 links per block, skipping both reserved entries.
        ; Parameters:
        ;       None
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_NO_MORE_ENTRIES or disk error
        ;       HL, new_cluster - Reserved cluster on success
        ; Alters:
        ;       AF, BC, DE, HL, FAT, chain cache and write scratch
allocate_cluster:
        ld hl, (next_free)
@block:
        push hl
        call fat16_link_address
        call load_block
        pop bc
        ret nz
@scan:
        push hl
        ld hl, bc
        call check_cluster
        pop hl
        jr nz, @full
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        jr z, @free
        inc bc
        ld a, c
        or a
        jr nz, @scan
        ld hl, bc
        jr @block
@free:
        ld hl, bc
        ld (new_cluster), hl
        ld de, 0xffff
        call set_link
        ret nz
        ld hl, (new_cluster)
        inc hl
        ld (next_free), hl
        dec hl
        ret
@full:
        ld a, ERR_NO_MORE_ENTRIES
        or a
        ret
;

        ; Release a previously checked chain after unlinking its directory entry.
        ; Parameters:
        ;       HL - First cluster, zero for an empty file
        ; Returns:
        ;       A - ERR_SUCCESS, chain or disk error
        ; Alters:
        ;       AF, BC, DE, HL, FAT, chain cache and write scratch
release_chain:
        ; A freed cluster can precede the allocation hint or be in either walk.
        ld de, 2
        ld (next_free), de
        ld de, 0
        ld (other_chain), de
@next_link:
        ld a, h
        or l
        ret z
        push hl
        call read_link
        cp ERR_NO_MORE_ENTRIES
        jr nz, @next
        ld hl, 0
        xor a
@next:
        ex de, hl
        pop hl
        or a
        ret nz
        push de
        ld de, 0
        call set_link
        pop hl
        ret nz
        jr @next_link
;
