; SPDX-FileCopyrightText: 2024-2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        ; Mount uses 32-bit arithmetic to validate volume geometry before
        ; narrowing the data cluster count to 16 bits. Opening the fixed root
        ; also needs a full product because its record count is a word.
        ; File transfers use the shift and mask calculated at mount time.

        ; Divide an unsigned 32-bit number by a power of two.
        ; Parameters:
        ;       DEHL - Dividend
        ;       BC - Divisor, a nonzero power of two
        ; Returns:
        ;       DEHL - Integer quotient, rounded down
        ; Alters:
        ;       F, BC, DE, HL
divide_power:
        srl b
        rr c
        ret c
        call shift_one
        jr divide_power
;

        ; Convert a byte count to the number of complete 512-byte blocks.
        ; Parameters:
        ;       DEHL - Number of bytes
        ; Returns:
        ;       DEHL - Number of blocks (bytes >> 9)
        ; Alters:
        ;       F, DE, HL
to_blocks:
        ld l, h
        ld h, e
        ld e, d
        ld d, 0
        ; Fall through for the ninth bit.
;

        ; Shift an unsigned 32-bit number right one bit.
        ; Parameters:
        ;       DEHL - Value to shift
        ; Returns:
        ;       DEHL - Original value divided by two
        ;       Carry - Original bit 0 of L
        ; Alters:
        ;       F, DE, HL
shift_one:
        srl d
        rr e
        rr h
        rr l
        ret
;

        ; Multiply two unsigned 16-bit values, yielding a 32-bit result.
        ; Parameters:
        ;       BC - First number
        ;       DE - Second number
        ; Returns:
        ;       DEHL - BC * DE (DE high word, HL low word)
        ; Alters:
        ;       AF, DE, HL
_mul16:
        ld hl, 0
        ld a, 16
@_loop:
        add hl, hl
        rl e
        rl d
        jp nc, @_next
        add hl, bc
        jp nc, @_next
        inc de
@_next:
        dec a
        jp nz, @_loop
        ret
;
