; SPDX-FileCopyrightText: 2024-2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

;   FAT16 DISK LAYOUT
;
        ; Read the BIOS parameter block (BPB) and calculate the FAT16 disk layout.
        ; Parameters:
        ;       fat16_disk_driver - Driver selected by zos_fat16_mount
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_INVALID_FILESYSTEM or disk error
        ; Alters:
        ;       AF, BC, DE, HL, volume geometry, chain and block caches
read_volume:
        ; The BPB and signature fit in a single physical block. Keep only
        ; values used after mount. Never trust a cached block on a new probe.
        ld hl, 0
        ld (fat16_disk_first), hl
        ld (other_chain), hl
        ld de, 0
        call fetch_block
        ret nz
        ld hl, 2
        ld (next_free), hl
        ld hl, (block_buffer + BOOTSECTOR_BOOTSECTORSIGNATURE)
        ld de, 0xaa55
        or a
        sbc hl, de
        jp nz, bad_volume

        ; Standard FAT logical sector sizes: 512, 1024, 2048, 4096.
        ld hl, (block_buffer + BOOTSECTOR_BYTESPERSECTOR)
        ld a, l
        or a
        jp nz, bad_volume
        ld a, h
        cp 2
        jp c, bad_volume
        cp 17
        jp nc, bad_volume
        call power_of_two
        jp nz, bad_volume
        ld a, (block_buffer + BOOTSECTOR_SECTORSPERCLUSTER)
        call power_of_two
        jp nz, bad_volume
        ld e, a
        ld d, 0
        ld bc, (block_buffer + BOOTSECTOR_BYTESPERSECTOR)
        call _mul16
        call to_blocks
        ld (fat16_disk_blocksPerCluster), hl
        ; Count shifts after dropping the low byte. Cluster sizes range from
        ; 512 bytes to 512 KiB, so one to eleven further shifts are needed.
        ld a, 1
@shift:
        srl h
        rr l
        jr c, @counted
        inc a
        jr @shift
@counted:
        ld (cluster_shift), a
        ld hl, (fat16_disk_blocksPerCluster)
        add hl, hl
        dec hl
        ld (cluster_mask), hl

        ; fatAddress = reservedSectors * bytesPerSector
        ld de, (block_buffer + BOOTSECTOR_RESERVEDSECTORS)
        ld a, d
        or e
        jp z, bad_volume
        ld bc, (block_buffer + BOOTSECTOR_BYTESPERSECTOR)
        call _mul16
        ld (fat16_disk_fatAddress), hl
        ld (fat16_disk_fatAddress + 2), de

        ; rootSector = reservedSectors + (numberOfFat * sectorsPerFat)
        ld a, (block_buffer + BOOTSECTOR_NUMBEROFFAT)
        or a
        jp z, bad_volume
        ld (fat16_disk_fats), a
        ld e, a
        ld d, 0
        ld bc, (block_buffer + BOOTSECTOR_SECTORSPERFAT)
        call _mul16
        ld bc, (block_buffer + BOOTSECTOR_RESERVEDSECTORS)
        add hl, bc
        jr nc, @root
        inc de
@root:
        call sector_address
        ret nz
        ld (fat16_disk_rootAddress), hl
        ld (fat16_disk_rootAddress + 2), de

        ; Round the fixed root area up to a whole logical sector.
        ld hl, (block_buffer + BOOTSECTOR_NUMBEROFROOT)
        ld a, h
        or l
        jp z, bad_volume
        ld (root_entries), hl
        ; Locate the last valid entry, clear its offset within the sector,
        ; then add one sector to get the size of the fixed root area.
        dec hl
        ex de, hl
        ld bc, DIRECTORYENTRY_SIZE
        call _mul16
        ld bc, (block_buffer + BOOTSECTOR_BYTESPERSECTOR)
        dec bc
        ld a, l
        and c
        xor l
        ld l, a
        ld a, h
        and b
        xor h
        ld h, a
        inc bc
        add hl, bc
        jr nc, @aligned
        inc de
@aligned:
        ; dataAddress = rootAddress + padded root size (DEHL)
        ld bc, (fat16_disk_rootAddress)
        add hl, bc
        ex de, hl
        ld bc, (fat16_disk_rootAddress + 2)
        adc hl, bc
        jp c, bad_volume
        ld (fat16_disk_dataAddress + 2), hl
        ld (fat16_disk_dataAddress), de

        ; Limit cluster references to both the data area and the FAT.
        ld hl, (block_buffer + BOOTSECTOR_SMALLSECTORS)
        ld de, 0
        ld a, h
        or l
        jr nz, @total
        ; Use the 32-bit total only when the 16-bit sector count is zero.
        ld hl, (block_buffer + BOOTSECTOR_LARGESECTORS)
        ld de, (block_buffer + BOOTSECTOR_LARGESECTORS + 2)
@total:
        call sector_address
        ret nz
        IF CONFIG_KERNEL_ENABLE_MBR_SUPPORT
        ; Compare the BPB length against the partition before allowing writes.
        ; MBR lengths are expressed in 512-byte blocks regardless of BPB units.
        push de
        push hl
        call to_blocks
        ld bc, hl
        ld hl, (mbr_partition_blocks)
        ld a, h
        or l
        sbc hl, bc
        ld hl, (mbr_partition_blocks + 2)
        sbc hl, de
        pop hl
        pop de
        jr nc, @fits
        ; A direct volume has no partition limit.
        ld bc, (mbr_partition_blocks + 2)
        or b
        or c
        jp nz, bad_volume
@fits:
        ENDIF
        ld bc, (fat16_disk_dataAddress)
        or a
        sbc hl, bc
        ex de, hl
        ld bc, (fat16_disk_dataAddress + 2)
        sbc hl, bc
        jp c, bad_volume
        ex de, hl
        ; Divide data bytes by 512, then by the number of blocks per cluster.
        call to_blocks
        ld bc, (fat16_disk_blocksPerCluster)
        call divide_power
        ld a, d
        or e
        jp nz, bad_volume
        ; FAT type is determined by the number of data clusters.
        ; FAT16 has 4085 through 65524 clusters, starting at cluster 2.
        ld de, 4085
        or a
        sbc hl, de
        jp c, bad_volume
        add hl, de
        ld de, 65525
        or a
        sbc hl, de
        jp nc, bad_volume
        add hl, de
        inc hl
        ld (fat16_disk_maxCluster), hl
        ; Each FAT16 entry occupies two bytes. The FAT must have space
        ; for entries 0 and 1 as well as the last data cluster.
        ld de, (block_buffer + BOOTSECTOR_SECTORSPERFAT)
        ld bc, (block_buffer + BOOTSECTOR_BYTESPERSECTOR)
        call _mul16
        ld (fat_bytes), hl
        ld (fat_bytes + 2), de
        call shift_one
        ld a, d
        or e
        jr nz, @valid
        ld bc, (fat16_disk_maxCluster)
        or a
        sbc hl, bc
        jp c, bad_volume
        jp z, bad_volume
@valid:
        xor a
        ret
;

        ; Reject invalid geometry or an address outside the 32-bit disk.
        ; Parameters:
        ;       None
        ; Returns:
        ;       A - ERR_INVALID_FILESYSTEM
        ; Alters:
        ;       AF
bad_volume:
        ld a, ERR_INVALID_FILESYSTEM
        or a
        ret
;

        ; Check that a sector size or cluster count has exactly one bit set.
        ; Parameters:
        ;       A - Unsigned value to check
        ; Returns:
        ;       A - Original value on success
        ;       Z if valid, NZ for zero or multiple bits set
        ; Alters:
        ;       AF, B
power_of_two:
        or a
        jr nz, @check
        inc a
        ret
@check:
        ld b, a
        dec a
        and b
        ld a, b
        ret
;

        ; Convert a logical sector number to an absolute byte address.
        ; Parameters:
        ;       DEHL - Sector number, relative to the start of the volume
        ; Returns:
        ;       DEHL - Sector number * bytes per sector
        ;       A - ERR_SUCCESS or ERR_INVALID_FILESYSTEM on overflow
        ; Alters:
        ;       AF, BC, DE, HL
sector_address:
        ld bc, (block_buffer + BOOTSECTOR_BYTESPERSECTOR)
@scale:
        srl b
        rr c
        jr c, @done
        add hl, hl
        rl e
        rl d
        jp c, bad_volume
        jr @scale
@done:
        xor a
        ret
;
