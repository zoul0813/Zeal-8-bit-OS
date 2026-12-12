; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        ; Return one ZOS directory entry, retaining the raw record for stat.
        ; Parameters:
        ;       DE - Address of DISKS_DIR_ENTRY_SIZE bytes, separate from scratch
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_NO_MORE_ENTRIES, chain or disk error
        ; Alters:
        ;       AF, BC, DE, HL, cursor, disk cache, scratch and destination
fat16_readdir:
        push de
@next:
        call fat16_read_directory
        jr nz, @error
        ; The FAT . and .. directory links and volume label are not children.
        ; Deleted, hidden and long name records were skipped by the raw reader.
        ld a, (hl)
        cp '.'
        jr z, @next
        ld a, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_ATTRIBUTES)
        bit FILE_ATTR_VOLUME, a
        jr nz, @next
        and 1 << FILE_ATTR_DIRECTORY
        ld a, STAT_FLAGS_IS_DIR
        jr nz, @type
        ld a, STAT_FLAGS_IS_FILE
@type:
        pop de
        ld (de), a
        inc de
        jp fat16_short_name
@error:
        pop de
        ret
;

        ; Convert the two space-padded FAT fields to a NUL-terminated 8.3 name.
        ; Parameters:
        ;       FAT16_ENTRY_BUFFER - Short record
        ;       DE - Address of STAT_STRUCT_NAME_LEN bytes
        ; Returns:
        ;       A - ERR_SUCCESS
        ; Alters:
        ;       AF, BC, DE, HL and the destination name
fat16_short_name:
        ld hl, FAT16_ENTRY_BUFFER
        ld c, STAT_STRUCT_NAME_LEN
        ld b, FILENAME_LEN
        ; FAT stores a leading E5h as 05h to distinguish it from a deleted entry.
        ld a, (hl)
        cp 5
        jr nz, @base
        ld a, 0xe5
        ld (de), a
        inc de
        inc hl
        dec b
        dec c
@base:
        call copy_field
        ; Add the separator only when the extension is present.
        ld a, (hl)
        cp ' '
        jr z, @pad
        ld a, '.'
        ld (de), a
        inc de
        dec c
        ld b, EXTENSION_LEN
        call copy_field
@pad:
        ; Clear the entire unused portion, including the terminator.
        xor a
@zero:
        ld (de), a
        inc de
        dec c
        jr nz, @zero
        ret
;

        ; Copy a fixed-width short name field, consuming its padding.
        ; Parameters:
        ;       HL - Address of the field
        ;       DE - Destination
        ;       B - Field width
        ;       C - Bytes available in the destination
        ; Returns:
        ;       HL - Address following the field
        ;       DE - Next free byte
        ;       C - Remaining destination space
        ; Alters:
        ;       AF, BC, DE, HL and destination
copy_field:
        ld a, (hl)
        inc hl
        cp ' '
        jr z, @skip
        ld (de), a
        inc de
        dec c
@skip:
        djnz copy_field
        ret
;
