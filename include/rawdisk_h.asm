; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

        ; The first 20 bytes are copied to userspace by DISK_GET_INFO.
        ; Only filesystem calls add raw_base_t to a device offset.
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
            raw_end_t        DS.B 1
        }
        DEFC DISK_INFO_SIZE = raw_mode_t
        DEFC DISK_GET_INFO = 0
        DEFC DISK_SYNC = 1
        DEFC DISK_SECTOR_SIZE = 512
        ASSERT(DISK_INFO_SIZE == 20)
