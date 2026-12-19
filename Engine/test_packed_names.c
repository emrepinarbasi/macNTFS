/* SPDX-License-Identifier: GPL-2.0-or-later
 * Exercise NTFS-3G's actual collation and upcase code on odd byte offsets.
 * No volume, device or FUSE runtime is needed.
 */
#include "config.h"
#include <assert.h>
#include <errno.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "volume.h"
#include "collate.h"
#include "unistr.h"
#include "ioctl.h"

enum { header = offsetof(FILE_NAME_ATTR, file_name),
       capacity = header + NTFS_MAX_NAME_LEN * sizeof(ntfschar) };

static FILE_NAME_ATTR *make_name(u8 *buffer, const ntfschar *name, u8 len)
{
    memset(buffer, 0, capacity + 2);
    FILE_NAME_ATTR *attr = (FILE_NAME_ATTR *)(buffer + 1);
    attr->file_name_length = len;
    memcpy(buffer + 1 + header, name, len * sizeof(*name));
    buffer[0] = buffer[1 + header + len * sizeof(*name)] = 0xa5;
    return attr;
}

int main(void)
{
    ntfs_volume vol = {0};
    vol.upcase_len = ntfs_upcase_build_default(&vol.upcase);
    assert(vol.upcase && vol.upcase_len);
    COLLATE compare = ntfs_get_collate_function(COLLATION_FILE_NAME);
    assert(compare);
    _Alignas(ntfschar) u8 a[capacity + 2], b[capacity + 2];
    assert(((uintptr_t)(a + 1 + header) & 1) && ((uintptr_t)(b + 1 + header) & 1));
    ntfschar lower[NTFS_MAX_NAME_LEN], upper[NTFS_MAX_NAME_LEN];
    for (int i = 0; i < NTFS_MAX_NAME_LEN; ++i) {
        lower[i] = cpu_to_le16('a');
        upper[i] = cpu_to_le16('A');
    }
    lower[1] = cpu_to_le16(0x015f); /* ş */
    upper[1] = cpu_to_le16(0x015e); /* Ş */
    const u8 lengths[] = {0, 1, 2, NTFS_MAX_NAME_LEN};
    for (size_t i = 0; i < sizeof(lengths); ++i) {
        u8 len = lengths[i];
        int size = header + len * sizeof(ntfschar);
        FILE_NAME_ATTR *left = make_name(a, lower, len);
        FILE_NAME_ATTR *right = make_name(b, upper, len);
        assert(compare(&vol, left, size, right, size) == (len ? 1 : 0));
        assert(compare(&vol, right, size, left, size) == (len ? -1 : 0));
        assert(ntfs_names_full_collate(lower, len, right->file_name, len,
                    IGNORE_CASE, vol.upcase, vol.upcase_len) == 0);
        ntfs_file_value_upcase(left, vol.upcase, vol.upcase_len);
        assert(compare(&vol, left, size, right, size) == 0);
        assert(!memcmp(a, b, sizeof(a))); /* Includes header and guard bytes. */
    }
    /* A difference in the final code unit must decide ordering. */
    upper[NTFS_MAX_NAME_LEN - 1] = cpu_to_le16('B');
    FILE_NAME_ATTR *right = make_name(b, upper, NTFS_MAX_NAME_LEN);
    assert(compare(&vol, a + 1, capacity, right, capacity) == -1);
    free(vol.upcase);
    unsigned long untouched = 123;
    assert(ntfs_ioctl(NULL, 0, NULL, 0, &untouched) == -EINVAL);
    assert(untouched == 123);
    puts("PASS: odd-offset UTF-16LE collation, upcase, bounds and unsupported ioctl");
    return 0;
}
