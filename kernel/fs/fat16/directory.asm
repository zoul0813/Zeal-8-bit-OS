; SPDX-FileCopyrightText: 2024-2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        ; Start a fixed root directory or a cluster chain for a subdirectory.
        ; Parameters:
        ;       HL - Directory cluster, or zero for the root
        ; Returns:
        ;       A - ERR_SUCCESS or ERR_ENTRY_CORRUPTED
        ; Alters:
        ;       AF, BC, DE, HL and directory cursor
fat16_open_directory:
        ld (fat16_file_first), hl
        ld a, h
        or l
        jr nz, @chain
        ; The root ends at the declared entry count. Ignore sector padding.
        ld de, (root_entries)
        ld bc, DIRECTORYENTRY_SIZE
        call _mul16
        jr @save
@chain:
        call check_cluster
        ret nz
        ; The FAT end marker determines the length of a subdirectory.
        ld hl, 0xffff
        ld de, hl
@save:
        ld (fat16_file_size), hl
        ld (fat16_file_size + 2), de
        ld hl, 0
        ld (fat16_file_offset), hl
        ld (fat16_file_offset + 2), hl
        xor a
        ret
;

        ; Read the next visible short entry from the directory cursor.
        ; Parameters:
        ;       None
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_NO_MORE_ENTRIES, chain or disk error
        ;       HL - Address of the short record on success
        ; Alters:
        ;       AF, BC, DE, HL, directory cursor, block cache and record
fat16_read_directory:
        call raw_entry
        cp ERR_NO_MORE_ENTRIES
        jr z, @end
        or a
        ret nz
        ld de, FAT16_ENTRY_BUFFER
        ; 00h marks the end of the directory. E5h marks a deleted entry.
        ld a, (de)
        or a
        jr z, @end
        cp 0xe5
        jr z, fat16_read_directory
        ; Skip hidden entries, including VFAT long name records.
        ld hl, DIRECTORYENTRY_ATTRIBUTES
        add hl, de
        bit FILE_ATTR_HIDDEN, (hl)
        jr nz, fat16_read_directory
        ld hl, de
        xor a
        ret
@end:
        ; Do not return entries following a 00h marker on a subsequent call.
        ld hl, 0
        ld (fat16_file_size), hl
        ld (fat16_file_size + 2), hl
        ld a, ERR_NO_MORE_ENTRIES
        or a
        ret
;
