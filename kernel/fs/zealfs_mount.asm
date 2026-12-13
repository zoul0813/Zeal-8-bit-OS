; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

  IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
    EXTERN mbr_partition_blocks
  ENDIF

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
    push de
    ex de, hl
    ld de, 0
    push de
    push de
    ld de, _vfs_work_buffer
    ld bc, zealfs_pages_bitmap + 1
    call zos_disk_read_exact
    pop hl
    pop hl
    pop de
    or a
    ret nz
    ld a, (_vfs_work_buffer + zealfs_magic_t)
    cp 'Z'
    jp nz, @invalid
    ld a, (_vfs_work_buffer + zealfs_version_t)
    cp ZEALFS_VERSION
    jp nz, @invalid
  IF CONFIG_KERNEL_ZEALFS_V2
    ; V2 supports 256 to 65536 byte pages and at most 65536 pages.
    ld a, (_vfs_work_buffer + zealfs_page_size_t)
    cp 9
    jp nc, @invalid
    ld hl, (_vfs_work_buffer + zealfs_bitmap_size_t)
    dec hl
    ld a, h
    cp 32
    jp nc, @invalid
    ; Free pages cannot exceed bitmap capacity minus the header page.
    ; Subtracting one also handles a full 65536-page bitmap.
    inc hl
    add hl, hl
    add hl, hl
    add hl, hl
    dec hl
    ld bc, (_vfs_work_buffer + zealfs_free_pages_t)
    or a
    sbc hl, bc
    jp c, @invalid
  ELSE
    ; V1 has a one-byte bitmap length and at most 256 fixed-size pages.
    ld a, (_vfs_work_buffer + zealfs_bitmap_size_t)
    dec a
    cp FS_BITMAP_SIZE
    jp nc, @invalid
  ENDIF
    ; The page containing the header must be allocated.
    ld a, (_vfs_work_buffer + zealfs_pages_bitmap)
    bit 0, a
    jp z, @invalid
  IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
    ; Direct volumes have no MBR extent. Convert the extent to complete
    ; pages. A ZealFS volume can never span more than 4 GiB.
    ld hl, (mbr_partition_blocks)
    ld bc, (mbr_partition_blocks + 2)
    ld a, b
    cp 0x80
    jr nc, @valid
    or c
    or h
    or l
    ret z
    add hl, hl
    rl c
    rl b
  IF CONFIG_KERNEL_ZEALFS_V2
    ld a, (_vfs_work_buffer + zealfs_page_size_t)
    or a
    jr z, @pages
@shift:
    srl b
    rr c
    rr h
    rr l
    dec a
    jr nz, @shift
@pages:
  ENDIF
    ld a, b
    or c
    jr nz, @valid
    ; Each bitmap byte covers eight pages. If the last byte is only
    ; partly backed by the partition, all its padding bits must be set.
    ld a, l
    and 7
    ld b, 3
@bytes:
    srl h
    rr l
    djnz @bytes
    ld bc, (_vfs_work_buffer + zealfs_bitmap_size_t)
  IF CONFIG_KERNEL_ZEALFS_V1
    ld b, 0
  ENDIF
    or a
    sbc hl, bc
    jr nc, @valid
    inc hl
    ld b, a
    ld a, h
    or l
    jp nz, @invalid
    ld a, b
    or a
    jp z, @invalid
    ld bc, (_vfs_work_buffer + zealfs_bitmap_size_t)
  IF CONFIG_KERNEL_ZEALFS_V1
    ld b, 0
  ENDIF
    ld hl, zealfs_pages_bitmap - 1
    add hl, bc
    push af
    ld bc, 0
    push bc
    push hl
    ex de, hl
    ld de, _vfs_work_buffer
    inc bc
    call zos_disk_read_exact
    pop hl
    pop hl
    pop bc
    or a
    ret nz
    ld a, 0xff
@padding:
    add a, a
    djnz @padding
    ld hl, _vfs_work_buffer
    ld b, a
    and (hl)
    cp b
    jp nz, @invalid
@valid:
  ENDIF
    xor a
    ret
@invalid:
    ld a, ERR_INVALID_FILESYSTEM
    ret
;
