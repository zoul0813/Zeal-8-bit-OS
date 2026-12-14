; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        SECTION KERNEL_BSS
parent_cluster:     DEFS 2
entry_type:         DEFS 1
free_entry:         DEFS 4

        SECTION KERNEL_FS_TEXT

        ; Read one raw record, including deleted, hidden and long name entries.
        ; Parameters:
        ;       Directory cursor positioned at a 32-byte record boundary
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_NO_MORE_ENTRIES, disk or chain error
        ; Alters:
        ;       AF, BC, DE, HL, cursor, chain cache and FAT16_ENTRY_BUFFER
raw_entry:
        ; The root has a whole number of records. Subdirectories end at EOC.
        call compare_offset
        jr c, @read
        ld a, ERR_NO_MORE_ENTRIES
        or a
        ret
@read:
        call byte_address
        ret nz
        ld (record_address), hl
        ld (record_address + 2), de
        call read_record
        ret nz
        ld bc, DIRECTORYENTRY_SIZE
        jp advance_offset
;

        ; A 32-byte short record is always contained in a single block.
        ; Parameters:
        ;       DEHL - Volume byte address of the directory entry
        ; Returns:
        ;       A - ERR_SUCCESS or disk error
        ; Alters:
        ;       AF, BC, DE, HL, block cache and FAT16_ENTRY_BUFFER
read_record:
        call load_block
        ret nz
        ld de, FAT16_ENTRY_BUFFER
        ld bc, DIRECTORYENTRY_SIZE
        ldir
        xor a
        ret
;

        ; Initialize a fresh directory cluster before making it reachable.
        ; The fixed root has no cluster number, so its children use zero for "..".
        ; Parameters:
        ;       A - Nonzero to add "." and ".." for a new directory
        ; Returns:
        ;       A - ERR_SUCCESS, no space or disk error
        ;       new_cluster - Cleared cluster on success
        ; Alters:
        ;       AF, BC, DE, HL, cursor, block scratch, FAT and cluster data
clear_cluster:
        push af
        call allocate_cluster
        pop bc
        ret nz
        push bc
        call fat16_open_directory
        call z, byte_address
        pop bc
        ret nz
        ld (block_address), hl
        ld (block_address + 2), de
        ld a, b
        push af
        call clear_block
        pop af
        or a
        jr z, @blocks
        ld hl, dot_entry
        ld de, block_buffer
        ld bc, 12
        ldir
        ld hl, (new_cluster)
        ld (block_buffer + DIRECTORYENTRY_STARTINGCLUSTER), hl
        ld hl, block_buffer
        ld de, block_buffer + DIRECTORYENTRY_SIZE
        ld bc, DIRECTORYENTRY_SIZE
        ldir
        ld a, '.'
        ld (block_buffer + DIRECTORYENTRY_SIZE + 1), a
        ld hl, (parent_cluster)
        ld (block_buffer + DIRECTORYENTRY_SIZE + DIRECTORYENTRY_STARTINGCLUSTER), hl
@blocks:
        ld bc, (fat16_disk_blocksPerCluster)
@write:
        push bc
        call save_block
        pop bc
        jr nz, discard_cluster
        dec bc
        ld a, b
        or c
        ret z
        push bc
        call clear_block
        pop bc
        ld hl, (block_address)
        ld de, MAX_BUFFER_SIZE
        add hl, de
        ld (block_address), hl
        jr nc, @write
        ld hl, (block_address + 2)
        inc hl
        ld (block_address + 2), hl
        jr @write
;
dot_entry: DEFM ".          ", 1 << FILE_ATTR_DIRECTORY

        ; Release a new cluster which has not been linked into the directory.
        ; Parameters:
        ;       A - Original error
        ; Returns:
        ;       A - Original error
        ; Alters:
        ;       F, BC, DE, HL, block scratch, FAT and chain cache
discard_cluster:
        push af
        ld hl, (new_cluster)
        call release_chain
        pop af
        ret
;

        ; Clear the entire physical block buffer.
        ; Parameters:
        ;       None
        ; Returns:
        ;       None
        ; Alters:
        ;       AF, BC, DE, HL and block_buffer
clear_block:
        ld hl, block_buffer
        ld de, block_buffer + 1
        ld bc, MAX_BUFFER_SIZE - 1
        ld (hl), 0
        ldir
        ret
;

        ; Find a reusable short entry, checking hidden names for collisions.
        ; A full subdirectory may grow. The fixed root must never grow into data.
        ; Parameters:
        ;       None
        ; Returns:
        ;       A - ERR_SUCCESS, name, space, disk or chain error
        ;       entry_address - New record location
        ; Alters:
        ;       AF, BC, DE, HL, cursor, write scratch, FAT and directory
find_free_entry:
        ld hl, (fat16_file_first)
        ld (parent_cluster), hl
        call fat16_open_directory
        ret nz
        ld hl, 0
        ld (free_entry), hl
        ld (free_entry + 2), hl
@scan:
        call raw_entry
        cp ERR_NO_MORE_ENTRIES
        jr z, @full
        or a
        ret nz
        ld a, (FAT16_ENTRY_BUFFER)
        or a
        jr z, @end
        cp 0xe5
        jr nz, @name
        ld hl, record_address
        ld de, free_entry
        ld bc, 4
        ldir
        jr @scan
@name:
        ld hl, FAT16_ENTRY_BUFFER
        ld de, fat16_filename
        ld b, FILENAME_LEN + EXTENSION_LEN
@compare:
        ld a, (de)
        cp (hl)
        jr nz, @scan
        inc hl
        inc de
        djnz @compare
        ld a, ERR_ALREADY_EXIST
        or a
        ret
@end:
        call use_deleted
        ret z
        call remember_entry
        ; Keep an end marker after the inserted entry, even on media with
        ; stale bytes after the old terminator. Do not grow just for a marker.
        call raw_entry
        cp ERR_NO_MORE_ENTRIES
        jr z, @success
        or a
        ret nz
        ld a, (FAT16_ENTRY_BUFFER)
        or a
        ret z
        ld hl, FAT16_ENTRY_BUFFER
        ld (hl), 0
        ld (write_source), hl
        ld hl, (record_address)
        ld de, (record_address + 2)
        ld bc, 1
        jp store_bytes
@full:
        call use_deleted
        ret z
        ld hl, (parent_cluster)
        ld a, h
        or l
        ld a, ERR_NO_MORE_ENTRIES
        ret z
        ld hl, (fat16_disk_cluster)
        ld (previous_cluster), hl
        xor a
        call clear_cluster
        ret nz
        call attach_cluster
        ret nz
        call byte_address
        ret nz
        ld (entry_address), hl
        ld (entry_address + 2), de
@success:
        xor a
        ret
;

        ; Prefer a deleted record over the directory end marker.
        ; Parameters:
        ;       free_entry - Last deleted record address, zero if none
        ; Returns:
        ;       Z - Address copied to entry_address, NZ if no slot
        ; Alters:
        ;       AF, BC, DE, HL and entry_address
use_deleted:
        ld hl, (free_entry)
        ld de, (free_entry + 2)
        ld a, h
        or l
        or d
        or e
        jr z, @none
        ld (entry_address), hl
        ld (entry_address + 2), de
        xor a
        ret
@none:
        inc a
        ret
;

        ; Create only the final path component. The failed lookup retained
        ; the parent cursor and the validated, padded 8.3 name.
        ; Parameters:
        ;       A - Archive or directory attribute
        ; Returns:
        ;       A - ERR_SUCCESS, path, space, disk or chain error
        ;       HL - Created entry on success
        ; Alters:
        ;       AF, BC, DE, HL, VFS and write scratch, FAT and directory
create_entry:
        ld (entry_type), a
        ld hl, (fat16_path)
        ld a, (hl)
        or a
        jr nz, @missing
        dec hl
        ld a, (hl)
        cp '/'
        jr z, @missing
        ld a, (fat16_filename)
        cp 0xe5
        jr z, @missing
        call validate_chain
        ret nz
        call find_free_entry
        or a
        ret nz
        ld hl, fat16_filename
        ld de, FAT16_ENTRY_BUFFER
        ld bc, FILENAME_LEN + EXTENSION_LEN
        ldir
        ld a, (entry_type)
        ld (de), a
        inc de
        ld b, DIRECTORYENTRY_SIZE - DIRECTORYENTRY_RESERVED
        xor a
@clear:
        ld (de), a
        inc de
        djnz @clear
        call update_timestamp
        ld hl, FAT16_ENTRY_BUFFER + DIRECTORYENTRY_LASTWRITETIME
        ld de, FAT16_ENTRY_BUFFER + DIRECTORYENTRY_CREATEDTIME
        ld bc, 4
        ldir
        ld hl, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_CREATEDDATE)
        ld (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_LASTACCESSDATE), hl
        ld a, (entry_type)
        bit FILE_ATTR_DIRECTORY, a
        jr z, @save
        call clear_cluster
        ret nz
        ld hl, (new_cluster)
        ld (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_STARTINGCLUSTER), hl
@save:
        call save_entry
        ld hl, FAT16_ENTRY_BUFFER
        ret
@missing:
        ld a, ERR_NO_SUCH_ENTRY
        or a
        ret
;

        ; Refuse to unlink a short alias with preceding VFAT records. Removing
        ; just the alias could associate an old long name with a future file.
        ; Parameters:
        ;       None
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_NOT_SUPPORTED, chain or disk error
        ; Alters:
        ;       AF, BC, DE, HL, cursor, entry buffer and chain cache
check_alias:
        ld hl, (fat16_file_offset)
        ld de, DIRECTORYENTRY_SIZE * 2
        or a
        sbc hl, de
        ld (fat16_file_offset), hl
        ld hl, (fat16_file_offset + 2)
        ld de, 0
        sbc hl, de
        ld (fat16_file_offset + 2), hl
        jr c, @ok
        call raw_entry
        ret nz
        ld a, (FAT16_ENTRY_BUFFER)
        cp 0xe5
        jr z, @ok
        ld a, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_ATTRIBUTES)
        and 0x3f
        cp 0x0f
        jr nz, @ok
        ld a, ERR_NOT_SUPPORTED
        or a
        ret
@ok:
        xor a
        ret
;

        ; A directory is empty only if it has no live entries other than
        ; the exact "." and ".." records. Count hidden files as well.
        ; Parameters:
        ;       HL - Directory cluster
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_DIR_NOT_EMPTY, chain or disk error
        ; Alters:
        ;       AF, BC, DE, HL, cursor, entry buffer and chain cache
check_empty:
        call fat16_open_directory
        ret nz
@next:
        call raw_entry
        cp ERR_NO_MORE_ENTRIES
        jr z, @empty
        or a
        ret nz
        ld hl, FAT16_ENTRY_BUFFER
        ld a, (hl)
        or a
        ret z
        cp 0xe5
        jr z, @next
        cp '.'
        jr nz, @occupied
        ld a, (FAT16_ENTRY_BUFFER + DIRECTORYENTRY_ATTRIBUTES)
        bit FILE_ATTR_DIRECTORY, a
        jr z, @occupied
        inc hl
        ld a, (hl)
        cp '.'
        jr z, @spaces
        cp ' '
        jr nz, @occupied
@spaces:
        ld b, 9
@check:
        inc hl
        ld a, (hl)
        cp ' '
        jr nz, @occupied
        djnz @check
        jr @next
@occupied:
        ld a, ERR_DIR_NOT_EMPTY
        or a
        ret
@empty:
        xor a
        ret
;

        ; Create a subdirectory with its parent links and a zeroed first cluster.
        ; Parameters:
        ;       DE - Disk driver
        ;       HL - Absolute path without drive letter
        ; Returns:
        ;       A - ERR_SUCCESS, ERR_ALREADY_EXIST, path, space or disk error
        ; Alters:
        ;       AF, BC, DE, HL, VFS scratch, disk cache and volume
        PUBLIC zos_fat16_mkdir
zos_fat16_mkdir:
        push hl
        call select_disk
        pop hl
        ret nz
        call fat16_lookup
        jr nz, @missing
        ld a, ERR_ALREADY_EXIST
        ret
@missing:
        cp ERR_NO_SUCH_ENTRY
        ret nz
        ld a, 1 << FILE_ATTR_DIRECTORY
        jp create_entry
;

        ; Delete a closed file or empty directory. Hide the entry before
        ; returning its clusters to the allocation pool.
        ; Parameters:
        ;       DE - Disk driver
        ;       HL - Absolute path without drive letter
        ; Returns:
        ;       A - ERR_SUCCESS, protection, lookup, chain or disk error
        ; Alters:
        ;       AF, BC, DE, HL, VFS scratch, disk cache and volume
        PUBLIC zos_fat16_rm
zos_fat16_rm:
        push hl
        call select_disk
        pop hl
        call z, fat16_lookup
        ret nz
        ld a, h
        or l
        jp z, protected_entry
        bit FILE_ATTR_READONLY, b
        jp nz, protected_entry
        ld a, b
        ld (entry_type), a
        ld (previous_cluster), de
        call remember_entry
        ld a, O_WRONLY
        ld (open_flags), a
        call check_open
        call z, check_alias
        ret nz
        ld hl, (previous_cluster)
        ld (fat16_file_first), hl
        call validate_chain
        ret nz
        ld a, (entry_type)
        bit FILE_ATTR_DIRECTORY, a
        jr z, @delete
        ld hl, (previous_cluster)
        call check_empty
        ret nz
@delete:
        ld hl, FAT16_ENTRY_BUFFER
        ld (hl), 0xe5
        ld (write_source), hl
        ld hl, (entry_address)
        ld de, (entry_address + 2)
        ld bc, 1
        call store_bytes
        ld hl, (previous_cluster)
        ret nz
        jp release_chain
;
