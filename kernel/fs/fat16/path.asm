; SPDX-FileCopyrightText: 2024-2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        ; Look up an absolute or root-relative 8.3 path without modifying it.
        ; Parameters:
        ;       HL - NUL-terminated path
        ; Returns:
        ;       A - ERR_SUCCESS, name, lookup, chain or disk error
        ;       HL - Directory entry until the buffer is reused, zero for root
        ;       DE - Starting cluster, zero for root or an unallocated file
        ;       B - File attributes
        ; Alters:
        ;       AF, BC, DE, HL, search storage and disk cache
fat16_lookup:
        ; A leading slash is optional. An empty path selects the root.
        ld de, 0
        ld a, (hl)
        cp '/'
        jr nz, @first
        inc hl
@first:
        ld a, (hl)
        or a
        jr nz, @component
        ld hl, 0
        ld b, 1 << FILE_ATTR_DIRECTORY
        ret
@component:
        push de
        call parse_name
        pop hl
        ret nz
        call fat16_open_directory
        ret nz
@search:
        call fat16_read_directory
        cp ERR_NO_MORE_ENTRIES
        jr z, @missing
        or a
        ret nz
        ld de, fat16_filename
        push hl
        ld b, FILENAME_LEN + EXTENSION_LEN
@compare:
        ld a, (de)
        cp (hl)
        jr nz, @skip
        inc hl
        inc de
        djnz @compare
        ; HL now points at the attribute byte following the 11-byte name.
        ld b, (hl)
        bit FILE_ATTR_VOLUME, b              ; Volume labels are not files
        jr nz, @skip
        ; Save the starting cluster before another scan reuses the buffer.
        ld de, DIRECTORYENTRY_STARTINGCLUSTER - DIRECTORYENTRY_ATTRIBUTES
        add hl, de
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld hl, (fat16_path)
        bit FILE_ATTR_DIRECTORY, b
        jr z, @file
        ld a, d
        or e
        jr z, @corrupted
        ld a, (hl)
        or a
        jr z, @found
        pop bc
        jr @component
@skip:
        pop hl
        jr @search
@file:
        ; A trailing slash requires a directory, even at the end of the path.
        ld a, (hl)
        or a
        jr nz, @not_directory
        dec hl
        ld a, (hl)
        cp '/'
        jr z, @not_directory
@found:
        pop hl
        xor a
        ret
@corrupted:
        pop hl
        ld a, ERR_ENTRY_CORRUPTED
        or a
        ret
@not_directory:
        pop hl
        ld a, ERR_NOT_A_DIR
        or a
        ret
@missing:
        ld a, ERR_NO_SUCH_ENTRY
        or a
        ret
;

        ; Parse one slash-delimited short name without changing the argument string.
        ; Parameters:
        ;       HL - Address of the first character of this component
        ; Returns:
        ;       HL, fat16_path - Address after the slash, or the terminating zero
        ;       fat16_filename - Uppercase, space-padded filename and extension
        ;       A - ERR_SUCCESS or ERR_INVALID_NAME
        ; Alters:
        ;       AF, BC, DE, HL
parse_name:
        ; B counts free bytes in this field, C is zero until the dot.
        ld de, fat16_filename
        push de
        ld b, FILENAME_LEN + EXTENSION_LEN
@pad:
        ld a, ' '
        ld (de), a
        inc de
        djnz @pad
        pop de
        ld bc, FILENAME_LEN * 256
@char:
        ld a, (hl)
        or a
        jr z, @end
        inc hl
        cp '/'
        jr z, @end
        cp '.'
        jr z, @dot
        cp 33
        jp c, @bad_name
        push hl
        ; Reject characters which are not allowed in a FAT short name.
        ld hl, illegal
        push bc
        ld bc, illegal_end-illegal
        cpir
        pop bc
        pop hl
        jp z, @bad_name
        cp 'a'
        jr c, @store
        cp 'z'+1
        jr nc, @store
        ; Convert ASCII 'a' through 'z' to uppercase.
        sub 32
@store:
        dec b
        jp m, @bad_name
        ld (de), a
        inc de
        jr @char
@dot:
        ld a, c
        or a
        jp nz, @bad_name
        ld a, b
        cp FILENAME_LEN
        jp z, @bad_name
        ; The extension always begins at byte 8, even for a short base name.
        ; B still holds the number of unused bytes in the filename.
        ld a, b
        add a, e
        ld e, a
        jr nc, @extension_start
        inc d
@extension_start:
        ld bc, EXTENSION_LEN * 256 + 1
        jr @char
@end:
        ld (fat16_path), hl
        ld a, c
        or a
        ld a, b
        jr nz, @extension
        cp FILENAME_LEN
        jp z, @bad_name
        xor a
        ret
@extension:
        cp EXTENSION_LEN
        jp z, @bad_name
        xor a
        ret
@bad_name:
        ld a, ERR_INVALID_NAME
        or a
        ret
;

illegal:                              DEFM 34,"*+,",58,59,60,61,62,63,91,92,93,124,127
illegal_end:
;
