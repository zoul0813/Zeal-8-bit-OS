; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        ; Convert a FAT16 directory timestamp to the eight BCD bytes of zos_date_t.
        ; FAT stores local time. No time zone adjustment is needed.
        ; Parameters:
        ;       FAT16_ENTRY_BUFFER - Short directory record
        ;       DE - Address of DATE_STRUCT_SIZE bytes
        ; Returns:
        ;       A - ERR_SUCCESS. An unknown date is returned as eight zeros.
        ; Alters:
        ;       AF, BC, DE, HL and the destination date
fat16_date:
        push iy
        push de
        pop iy
        ; Creation time is optional. Use the complete last-write timestamp
        ; when the creation date or time is missing or invalid.
        ld hl, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_CREATEDTIME)
        ld de, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_CREATEDDATE)
        ld a, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_CREATEDMS)
        ld c, a
        call decode_date
        jr z, @done
        ld hl, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_LASTWRITETIME)
        ld de, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_LASTWRITEDATE)
        ld c, 0
        call decode_date
        jr z, @done
        push iy
        pop hl
        ld b, DATE_STRUCT_SIZE
@clear:
        ld (hl), 0
        inc hl
        djnz @clear
@done:
        pop iy
        xor a
        ret
;

        ; Decode and validate the packed time and date as a pair.
        ; Parameters:
        ;       IY - Destination zos_date_t
        ;       HL - FAT time (5 hours, 6 minutes, 5 two-second intervals)
        ;       DE - FAT date (7 years since 1980, 4 months, 5 days)
        ;       C - Hundredths since the last even second, 0 through 199
        ; Returns:
        ;       Z on success, NZ if any field is invalid
        ; Alters:
        ;       AF, BC, DE, HL and the destination date
decode_date:
        ld a, c
        cp 200
        jr nc, @invalid
        ; Values 100 through 199 add the odd second. ZOS has no fractions.
        cp 100
        ccf
        ld a, l
        rla
        and 0x3f
        cp 60
        jr nc, @invalid
        call to_bcd
        ld (iy + 7), a
        ; Save the hour before shifting the six minute bits into H.
        ld a, h
        rrca
        rrca
        rrca
        and 0x1f
        ld b, a
        add hl, hl
        add hl, hl
        add hl, hl
        ld a, h
        and 0x3f
        cp 60
        jr nc, @invalid
        call to_bcd
        ld (iy + 6), a
        ld a, b
        cp 24
        jr nc, @invalid
        call to_bcd
        ld (iy + 5), a

        ld a, e
        and 0x1f
        jr z, @invalid
        ld b, a
        ld a, e
        rlca
        rlca
        rlca
        and 7
        srl d
        jr nc, @month
        add a, 8
@month:
        ld e, a
        dec a
        cp 12
        jr nc, @invalid
        ; D = year since 1980, E = month, B = day.
        jp calendar_date
@invalid:
        ld a, 1
        or a
        ret
;

        ; Validate the day of the month and calculate the weekday.
        ; Parameters:
        ;       IY - Destination zos_date_t
        ;       D - Year since 1980, 0 through 127
        ;       E - Month, 1 through 12
        ;       B - Day, 1 through 31
        ; Returns:
        ;       Z on success, NZ if the day is invalid
        ; Alters:
        ;       AF, BC, DE, HL and the first five bytes of the date
calendar_date:
        ; Count leap days before January 1 of this year. In the FAT range
        ; 2000 is a leap year and 2100 is the only exception to the four-year rule.
        ld a, d
        add a, 3
        srl a
        srl a
        ld c, a
        ld a, d
        cp 121
        jr c, @year
        dec c
@year:
        ; January 1, 1980 was Tuesday. Each complete year adds one weekday
        ; plus its leap day. Sunday is zero until the final conversion to ZOS.
        add a, c
        add a, 2
        ld c, a
        ld l, e
        ld h, 0
        dec hl
        add hl, hl
        push de
        ld de, months
        add hl, de
        pop de
        ld a, d
        cp 120
        jr z, @normal
        and 3
        jr nz, @normal
        ld a, e
        cp 2
        jr c, @normal
        jr z, @february
        inc c
@normal:
        ld a, (hl)
        jr @check
@february:
        ld a, 29
@check:
        cp b
        jr c, @invalid
        inc hl
        ld a, (hl)
        add a, c
        add a, b
        dec a
@week:
        cp 7
        jr c, @weekday
        sub 7
        jr @week
@weekday:
        inc a
        ld (iy + 4), a
        ld a, b
        call to_bcd
        ld (iy + 3), a
        ld a, e
        call to_bcd
        ld (iy + 2), a
        ; ZOS stores the century first, followed by the last two digits.
        ld a, d
        add a, 80
        ld b, 0x19
        cp 100
        jr c, @store
        sub 100
        ld b, 0x20
        cp 100
        jr c, @store
        sub 100
        ld b, 0x21
@store:
        ld (iy + 0), b
        call to_bcd
        ld (iy + 1), a
        xor a
        ret
@invalid:
        ld a, 1
        or a
        ret
;

        ; Convert an unsigned two-digit number to packed BCD.
        ; Parameters:
        ;       A - Binary value, 0 through 99
        ; Returns:
        ;       A - Tens in the high nibble, units in the low nibble
        ; Alters:
        ;       AF, C
to_bcd:
        ld c, 0
@tens:
        cp 10
        jr c, @units
        sub 10
        inc c
        jr @tens
@units:
        ; Rotate the units out of the way, add the tens, then swap nibbles.
        rlca
        rlca
        rlca
        rlca
        or c
        rlca
        rlca
        rlca
        rlca
        ret
;

        ; Pairs of month length and preceding days modulo seven, normal year.
months:
        DEFB 31,0, 28,3, 31,3, 30,6, 31,1, 30,4
        DEFB 31,6, 31,2, 30,5, 31,0, 30,3, 31,5
