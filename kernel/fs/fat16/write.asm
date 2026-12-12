; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        SECTION KERNEL_BSS
entry_address:      DEFS 4
open_flags:         DEFS 1
write_count:        DEFS 2
write_total:        DEFS 2
write_buffer:       DEFS 2
previous_cluster:   DEFS 2

        SECTION KERNEL_FS_TEXT

        ; Save the directory record address before following any FAT links.
        ; Parameters:
        ;       record_address - Address of the last raw directory record
        ; Returns:
        ;       None
        ; Alters:
        ;       HL and entry_address
remember_entry:
        ld hl, (record_address)
        ld (entry_address), hl
        ld hl, (record_address + 2)
        ld (entry_address + 2), hl
        ret
;

        ; Commit the complete short record without changing adjacent entries.
        ; Parameters:
        ;       entry_address, FAT16_ENTRY_BUFFER - Record location and contents
        ; Returns:
        ;       A - ERR_SUCCESS or disk error
        ; Alters:
        ;       AF, BC, DE, HL, block scratch and directory contents
save_entry:
        ld hl, FAT16_ENTRY_BUFFER
        ld (write_source), hl
        ld hl, (entry_address)
        ld de, (entry_address + 2)
        ld bc, DIRECTORYENTRY_SIZE
        jp store_bytes
;

        ; Check a complete chain before overwriting or releasing any part of it.
        ; No FAT16 chain can contain 65536 clusters. A healthy walk ends at EOC.
        ; Parameters:
        ;       fat16_file_first - Starting cluster, zero for an empty file
        ; Returns:
        ;       A - ERR_SUCCESS, chain or disk error
        ; Alters:
        ;       AF, BC, DE, HL and chain cache
validate_chain:
        ld hl, (fat16_file_first)
        ld a, h
        or l
        ret z
        call check_cluster
        ret nz
        ld hl, 0xffff
        call find_cluster
        cp ERR_NO_MORE_ENTRIES
        jr z, @valid
        or a
        ret nz
        jp bad_chain
@valid:
        ; Check all mirrors before detaching the chain during rm or truncation.
        ; The successful walk above already ruled out cycles and invalid links.
        ld hl, (fat16_file_first)
@mirror:
        call check_link
        ret nz
        ld hl, (old_link)
        ld de, 0xfff8
        or a
        sbc hl, de
        jr nc, @end
        add hl, de
        jr @mirror
@end:
        xor a
        ret
;

        ; Attach a reserved cluster to the current chain. For an empty file
        ; the first cluster lives in its directory entry, never in FAT[0].
        ; Parameters:
        ;       previous_cluster - Tail, zero for an empty file
        ;       new_cluster - Reserved cluster
        ; Returns:
        ;       A - ERR_SUCCESS or disk error
        ; Alters:
        ;       AF, BC, DE, HL, cursor, FAT, entry and block scratch
attach_cluster:
        ld hl, (previous_cluster)
        ld de, (new_cluster)
        ld a, h
        or l
        jr z, @first
        call set_link
        jp nz, discard_cluster
        ret
@first:
        ld (fat16_file_first), de
        ld (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_STARTINGCLUSTER), de
        jp save_entry
;

        ; Resolve the current file offset, extending the chain only at EOF.
        ; Parameters:
        ;       None
        ; Returns:
        ;       DEHL - Volume byte offset on success
        ;       A - ERR_SUCCESS, no space, chain or disk error
        ; Alters:
        ;       AF, BC, DE, HL, cursor, FAT, directory and block scratch
write_address:
        ld hl, (fat16_file_first)
        ld a, h
        or l
        jr z, @allocate
        call byte_address
        cp ERR_NO_MORE_ENTRIES
        jr z, @extend
        or a
        ret
@extend:
        ld hl, (fat16_disk_cluster)
@allocate:
        ld (previous_cluster), hl
        call compare_offset
        jp c, bad_chain
        ; The old chain ended here. Restore the valid tail position after
        ; allocation so sequential growth never rescans the entire chain.
        ld hl, (fat16_disk_index)
        push hl
        call allocate_cluster
        call z, attach_cluster
        pop hl
        ret nz
        ld de, (previous_cluster)
        ld a, d
        or e
        jr z, @address
        inc hl
        ld (fat16_disk_index), hl
        ld hl, (fat16_file_first)
        ld (fat16_disk_first), hl
        ld hl, (new_cluster)
        ld (fat16_disk_cluster), hl
        ld hl, 0
        ld (fat16_disk_fast), hl
        ld (fat16_disk_cycle), hl
@address:
        jp byte_address
;

        ; Write from the mapped user buffer. Only the disk layer advances the
        ; descriptor offset. This routine advances its private cursor and
        ; records the actual size on disk before returning a short or full count.
        ; Parameters:
        ;       HL - Open file descriptor
        ;       DE - Source buffer
        ;       BC - Requested count
        ; Returns:
        ;       A - ERR_SUCCESS, no space, chain or disk error
        ;       BC - Bytes committed on success
        ; Alters:
        ;       AF, BC, DE, HL, VFS scratch, disk cache and volume
        PUBLIC zos_fat16_write
zos_fat16_write:
        ld a, b
        or c
        ret z
        ld (write_count), bc
        ld (write_buffer), de
        ld bc, opn_file_size_t
        add hl, bc
        call load_cursor
        ret nz
        ld hl, 0
        ld (write_total), hl
@piece:
        call write_address
        jr nz, @end
        push de
        push hl
        ld bc, (write_count)
        call block_count
        ld hl, (write_buffer)
        ld (write_source), hl
        pop hl
        pop de
        push bc
        call store_bytes
        pop bc
        jr nz, @end
        ld hl, (write_buffer)
        add hl, bc
        ld (write_buffer), hl
        ld hl, (write_total)
        add hl, bc
        ld (write_total), hl
        call advance_offset
        ld hl, (write_count)
        or a
        sbc hl, bc
        ld (write_count), hl
        jr nz, @piece
@end:
        ld hl, (write_total)
        ld b, a
        ld a, h
        or l
        ld a, b
        ret z
        ; An overwrite must never shrink the file.
        call compare_offset
        jr c, @save
        ld hl, fat16_file_offset
        ld de, FAT16_ENTRY_BUFFER + DIRECTORYENTRY_FILESIZE
        ld bc, 4
        ldir
@save:
        call update_timestamp
        call save_entry
        ld bc, (write_total)
        ret
;

        ; Allow shared readers but keep a writer exclusive. The disk layer
        ; caches size in each descriptor and an unlinked slot can be reused.
        ; Parameters:
        ;       entry_address - Directory record address
        ;       open_flags - Requested access, O_WRONLY for removal
        ; Returns:
        ;       A - ERR_SUCCESS or ERR_ALREADY_OPENED
        ; Alters:
        ;       AF, BC, DE, HL
check_open:
        push iy
        ld iy, _disk_file_slot
        ld b, CONFIG_KERNEL_MAX_OPENED_FILES
@slot:
        ld a, (iy + opn_file_magic_t)
        and DISKS_OPN_ENTITY_REF
        jr z, @next
        ld a, (iy + opn_file_fs_t)
        and DISKS_OPN_FILE_FS_MASK
        cp FS_FAT16
        jr nz, @next
        ld hl, (iy + opn_file_driver_t)
        ld de, (fat16_disk_driver)
        or a
        sbc hl, de
        jr nz, @next
        ld hl, (iy + opn_file_usr_t)
        ld de, (entry_address)
        sbc hl, de
        jr nz, @next
        ld hl, (iy + opn_file_usr_t + 2)
        ld de, (entry_address + 2)
        sbc hl, de
        jr nz, @next
        ld a, (iy + opn_file_fs_t)
        rrca
        rrca
        rrca
        rrca
        ld c, a
        ld a, (open_flags)
        or c
        and O_WRONLY | O_RDWR
        jr nz, @busy
@next:
        ld de, DISKS_OPN_FILE_STRUCT_SIZE
        add iy, de
        djnz @slot
        xor a
        pop iy
        ret
@busy:
        ld a, ERR_ALREADY_OPENED
        or a
        pop iy
        ret
;

        ; Detach the validated chain before freeing it. If saving the entry
        ; fails, none of its clusters have been handed to another file.
        ; Parameters:
        ;       HL - Newly allocated descriptor
        ; Returns:
        ;       A - ERR_SUCCESS or disk error
        ; Alters:
        ;       AF, BC, DE, HL, descriptor size, entry, FAT and write scratch
truncate_file:
        ld de, opn_file_size_t
        add hl, de
        xor a
        ld b, 4
@size:
        ld (hl), a
        inc hl
        djnz @size
        ld hl, 0
        ld (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_STARTINGCLUSTER), hl
        ld (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_FILESIZE), hl
        ld (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_FILESIZE + 2), hl
        call update_timestamp
        call save_entry
        ret nz
        ld hl, (fat16_file_first)
        jp release_chain
;
