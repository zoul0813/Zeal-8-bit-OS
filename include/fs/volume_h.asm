; SPDX-FileCopyrightText: 2026 David Higgins <https://github.com/zoul0813>
;
; SPDX-License-Identifier: Apache-2.0

    ; Each primary slot has a distinct read/write vector. The VFS, open
    ; files and filesystem caches already identify volumes by this address.
    DEFC VOLUME_VECTOR_SIZE = 26
    DEFC VOLUME_COUNT = 4
    DEFVARS 0 {
        volume_driver_t DS.W 1
        volume_start_t  DS.B 4
        volume_length_t DS.B 4
        volume_end_t    DS.B 1
    }
    EXTERN volume_physical
