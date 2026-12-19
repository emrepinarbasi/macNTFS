/* SPDX-License-Identifier: GPL-2.0-or-later
 * Test fixture tool. Refuses devices and symbolic links. Never packaged in the app.
 */
#include "config.h"
#include <stdio.h>
#include <sys/stat.h>
#include <stdlib.h>
#include <string.h>
#include "volume.h"
int main(int argc, char **argv) {
    struct stat st;
    if (argc != 2 || lstat(argv[1], &st) || !S_ISREG(st.st_mode)) return 64;
    ntfs_volume *vol = ntfs_mount(argv[1], 0);
    if (!vol) return 1;
    if (ntfs_volume_write_flags(vol, vol->flags | VOLUME_IS_DIRTY)) return 1;
    return ntfs_umount(vol, FALSE) ? 1 : 0;
}
