; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        SECTION KERNEL_BSS
fat_date: DEFS DATE_STRUCT_SIZE

        SECTION KERNEL_FS_TEXT

        ; Convert the ZOS clock to FAT local time. Preserve the existing date
        ; when no clock is installed or its year is outside 1980 through 2107.
        ; Parameters:
        ;       None
        ; Returns:
        ;       None
        ; Alters:
        ;       AF, BC, DE, HL, fat_date and directory entry
update_timestamp:
        ld a, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_ATTRIBUTES)
        bit FILE_ATTR_DIRECTORY, a
        jr nz, @date
        set FILE_ATTR_ARCHIVE, a
        ld (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_ATTRIBUTES), a
@date:
        push ix
        push iy
        ld de, fat_date
        call zos_date_getdate_kernel
        pop iy
        pop ix
        or a
        ret nz
        ld a, (fat_date + date_year_t)
        cp 0x19
        jr c, @invalid
        ld b, -80
        jr z, @year
        ld b, 20
        cp 0x20
        jr z, @year
        cp 0x21
        ret nz
        ld b, 120
@year:
        ld a, (fat_date + date_year_t + 1)
        call from_bcd
        add a, b
        cp 128
        ret nc
        ld h, a
        ld a, (fat_date + date_month_t)
        call from_bcd
        add a, a
        add a, a
        add a, a
        add a, a
        ld l, a
        add hl, hl
        ld a, (fat_date + date_day_t)
        call from_bcd
        or l
        ld l, a
        ld (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_LASTWRITEDATE), hl
        ld a, (fat_date + date_minutes_t)
        call from_bcd
        ld l, a
        ld h, 0
        ld b, 5
@minutes:
        add hl, hl
        djnz @minutes
        ld a, (fat_date + date_hours_t)
        call from_bcd
        add a, a
        add a, a
        add a, a
        or h
        ld h, a
        ld a, (fat_date + date_seconds_t)
        call from_bcd
        srl a
        or l
        ld l, a
        ld (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_LASTWRITETIME), hl
@invalid:
        ret
;

        ; Convert one packed BCD byte to binary.
        ; Parameters:
        ;       A - Packed BCD value
        ; Returns:
        ;       A - Binary value
        ; Alters:
        ;       AF, C, D
from_bcd:
        ld c, a
        and 0x0f
        ld d, a
        ld a, c
        and 0xf0
        rrca
        rrca
        rrca
        ld c, a
        add a, a
        add a, a
        add a, c
        add a, d
        ret
;
