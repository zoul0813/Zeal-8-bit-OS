; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
; SPDX-FileCopyrightText: 2025 Zeal 8-bit Computer <contact@zeal8bit.com>
;
; SPDX-License-Identifier: Apache-2.0

    ; mbr_read_table retains the four primary entries in partition_table.
    ; IX points at one validated entry for mbr_check_overlap (carry on overlap).
    EXTERN mbr_read_table
    EXTERN mbr_check_overlap
    EXTERN partition_table
    EXTERN mbr_partition_blocks
