; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

    ; Validate the ZealFS header before the disk layer assigns a letter.
    ; Read through the first bitmap byte using the configured version's layout.
        ; Parameters:
        ;       DE - Disk driver
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_INVALID_FILESYSTEM or a disk read error
        ; Alters:
        ;       AF, BC, DE, HL and VFS work buffer
    PUBLIC zos_zealfs_mount
zos_zealfs_mount:
    ex de, hl
    ld de, 0
    push de
    push de
    ld de, _vfs_work_buffer
    ld bc, zealfs_pages_bitmap + 1
    call zos_disk_read_exact
    pop hl
    pop hl
    or a
    ret nz
    ld a, (_vfs_work_buffer + zealfs_magic_t)
    cp 'Z'
    jr nz, @invalid
    ld a, (_vfs_work_buffer + zealfs_version_t)
    cp ZEALFS_VERSION
    jr nz, @invalid
  IF CONFIG_KERNEL_ZEALFS_V2
    ; V2 supports 256 to 65536 byte pages and at most 65536 pages.
    ld a, (_vfs_work_buffer + zealfs_page_size_t)
    cp 9
    jr nc, @invalid
    ld hl, (_vfs_work_buffer + zealfs_bitmap_size_t)
    dec hl
    ld a, h
    cp 32
    jr nc, @invalid
    ; Free pages cannot exceed bitmap capacity minus the header page.
    ; Subtracting one also handles a full 65536-page bitmap.
    inc hl
    add hl, hl
    add hl, hl
    add hl, hl
    dec hl
    ld de, (_vfs_work_buffer + zealfs_free_pages_t)
    or a
    sbc hl, de
    jr c, @invalid
  ENDIF
    ; The page containing the header must be allocated.
    ld a, (_vfs_work_buffer + zealfs_pages_bitmap)
    bit 0, a
    jr z, @invalid
    xor a
    ret
@invalid:
    ld a, ERR_INVALID_FILESYSTEM
    ret
;
