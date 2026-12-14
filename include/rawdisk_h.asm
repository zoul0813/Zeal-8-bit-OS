; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        ; The first 20 bytes are copied to userspace by DISK_GET_INFO.
        ; The first mounted volume supplies the legacy geometry fields.
        DEFVARS 0 {
            raw_base_t       DS.B 4   ; Mounted volume's starting LBA
            raw_length_t     DS.B 4   ; MBR sector count, zero for direct volumes
            raw_sectors_t    DS.B 4   ; Device capacity in sectors
            raw_limit_t      DS.B 4   ; Exclusive byte limit of the seek interface
            raw_sector_size_t DS.W 1
            raw_letter_t     DS.B 1   ; Zero if unmounted
            raw_fs_t         DS.B 1
            raw_mode_t       DS.B 1   ; Zero if closed, otherwise open flags + 1
            raw_owner_t      DS.B 1   ; Loader depth at open
            raw_cursor_t     DS.B 4
            raw_driver_t     DS.W 1
            raw_vectors_t    DS.W 1   ; First primary volume vector
            raw_capacity_t   DS.W 1   ; Refresh the physical sector count
            raw_first_t      DS.B 1   ; Configured or last requested base letter
            raw_letters_t    DS.B 4   ; Mounted letters indexed by MBR slot
            raw_end_t        DS.B 1
        }
        DEFC DISK_INFO_SIZE = raw_mode_t
        DEFC DISK_GET_INFO = 0
        DEFC DISK_SYNC = 1
        DEFC DISK_GET_MOUNTS = 2
        DEFC DISK_UNMOUNT_ALL = 3
        DEFC DISK_SECTOR_SIZE = 512
        ASSERT(DISK_INFO_SIZE == 20)
