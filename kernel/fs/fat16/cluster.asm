; SPDX-FileCopyrightText: 2024-2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        ; Locate a cluster by its position in a file or directory chain.
        ; Parameters:
        ;       HL - Zero-based cluster index
        ;       fat16_file_first - Starting cluster of the chain
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_NO_MORE_ENTRIES, chain or disk error
        ;       HL - FAT16 cluster number on success
        ; Alters:
        ;       AF, BC, DE, HL and disk cache
find_cluster:
        ld bc, hl
        ld hl, (fat16_file_first)
        ld de, (fat16_disk_first)
        or a
        sbc hl, de
        jr z, @current
        ; A copy alternates between source and destination. Keep both walks,
        ; including the cycle detector, so each chain is traversed just once.
        ld hl, fat16_disk_first
        ld de, other_chain
        push bc
        ld b, CHAIN_SIZE
@swap:
        ld a, (de)
        ld c, (hl)
        ld (hl), a
        ld a, c
        ld (de), a
        inc hl
        inc de
        djnz @swap
        pop bc
        ld hl, (fat16_file_first)
        ld de, (fat16_disk_first)
        or a
        sbc hl, de
        jr nz, @restart
@current:
        ld hl, bc
        ld de, (fat16_disk_index)
        sbc hl, de
        jr nc, @walk
@restart:
        ; FAT16 has no backwards links. Keep the cursor for forward seeks
        ; and for backwards seeks within the same cluster.
        ld hl, (fat16_file_first)
        ld (fat16_disk_first), hl
        ld (fat16_disk_cluster), hl
        ld (fat16_disk_fast), hl
        ld hl, 0
        ld (fat16_disk_cycle), hl
        ld (fat16_disk_index), hl
        ld hl, bc
@walk:
        ld a, h
        or l
        jr z, @found
        push hl
        call advance_cluster
        pop hl
        ret nz
        dec hl
        jr @walk
@found:
        ld hl, (fat16_disk_cluster)
        ret
;

        ; Follow one link and check for a cycle before returning repeated data.
        ; Parameters:
        ;       None
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_NO_MORE_ENTRIES, chain or disk error
        ; Alters:
        ;       AF, BC, DE, HL and disk cache
advance_cluster:
        ld hl, (fat16_disk_cluster)
        call read_link
        ret nz
        ld de, (fat16_disk_cycle)
        ld a, d
        or e
        jr z, @detect
        ; Once a loop is known, stop exactly at the second visit to its entry.
        sbc hl, de
        jp z, bad_chain
        add hl, de
        jr @save
@detect:
        ld de, (fat16_disk_fast)
        ld a, d
        or e
        jr z, @save
        ; Floyd's second cursor advances twice for every link we consume.
        ; It meets the first cursor at or before the first repeated cluster.
        push hl
        ex de, hl
        call read_link
        jr nz, @ahead_end
        call read_link
        jr nz, @ahead_end
        pop de
        or a
        sbc hl, de
        jr z, @meeting
        add hl, de
        ld (fat16_disk_fast), hl
        ex de, hl
        jr @save
@ahead_end:
        pop hl
        ; An end marker or a bad link ahead cannot form a loop. Report a
        ; bad link only if the caller actually requests data beyond it.
        cp ERR_NO_MORE_ENTRIES
        jr z, @stop
        cp ERR_ENTRY_CORRUPTED
        jr z, @stop
        or a
        ret
@stop:
        ld de, 0
        ld (fat16_disk_fast), de
        jr @save
@meeting:
        ; If the chain starts inside the cycle, this visit already repeats it.
        ld hl, (fat16_disk_first)
        or a
        sbc hl, de
        jp z, bad_chain
        add hl, de
        push de
        call cycle_entry
        pop hl
        ret nz
@save:
        ld (fat16_disk_cluster), hl
        ld hl, (fat16_disk_index)
        inc hl
        ld (fat16_disk_index), hl
        xor a
        ret
;

        ; Locate the start of a cycle with a nonempty prefix. Walking from
        ; the head and the meeting point at equal speed reaches it together.
        ; Parameters:
        ;       HL - First cluster
        ;       DE - Meeting point
        ; Returns:
        ;       A - ERR_SUCCESS or disk / chain error
        ; Alters:
        ;       AF, BC, DE, HL and disk cache
cycle_entry:
        push de
        call read_link
        pop de
        ret nz
        ex de, hl
        push de
        call read_link
        pop de
        ret nz
        or a
        sbc hl, de
        add hl, de
        jr nz, cycle_entry
        ld (fat16_disk_cycle), hl
        xor a
        ret
;

        ; Read the FAT16 link for a validated cluster.
        ; Parameters:
        ;       HL - Current cluster
        ; Returns:
        ;       HL - Next cluster on success
        ;       A - ERR_SUCCESS, ERR_NO_MORE_ENTRIES, chain or disk error
        ; Alters:
        ;       AF, BC, DE, HL and fat16_disk_link
read_link:
        call fat16_link_address
        push de
        push hl
        ld de, fat16_disk_link
        ld bc, 2
        ld hl, (fat16_disk_driver)
        call zos_disk_read_exact
        pop hl
        pop hl
        or a
        ret nz
        ; FFF8h through FFFFh mark the end of a FAT16 chain.
        ld hl, (fat16_disk_link)
        ld de, 0xfff8
        sbc hl, de
        jr c, @data
        ld a, ERR_NO_MORE_ENTRIES
        or a
        ret
@data:
        add hl, de
;

        ; Validate a FAT16 data cluster against the volume geometry.
        ; Parameters:
        ;       HL - Cluster number
        ; Returns:
        ;       A - ERR_SUCCESS or ERR_ENTRY_CORRUPTED
        ;       HL - Original cluster on success
        ; Alters:
        ;       AF, DE, HL
check_cluster:
        ; Reject reserved entries FFF0h through FFF6h and bad cluster FFF7h.
        ld de, 0xfff0
        or a
        sbc hl, de
        jp nc, bad_chain
        add hl, de
        ld de, 2
        or a
        sbc hl, de
        jp c, bad_chain
        add hl, de
        ex de, hl
        ld hl, (fat16_disk_maxCluster)
        or a
        sbc hl, de
        jp c, bad_chain
        ex de, hl
        xor a
        ret
;

        ; Reject an invalid or repeated cluster.
        ; Parameters:
        ;       None
        ; Returns:
        ;       A - ERR_ENTRY_CORRUPTED
        ; Alters:
        ;       AF
bad_chain:
        ld a, ERR_ENTRY_CORRUPTED
        or a
        ret
;

        ; Locate a two-byte entry in the first FAT.
        ; Parameters:
        ;       HL - Cluster number
        ; Returns:
        ;       DEHL - Byte offset relative to the volume
        ; Alters:
        ;       F, BC, DE, HL
fat16_link_address:
        ld bc, (fat16_disk_fatAddress)
        ld de, 0
        add hl, hl
        rl e
        add hl, bc
        ex de, hl
        ld bc, (fat16_disk_fatAddress + 2)
        adc hl, bc
        ex de, hl
        ret
;
