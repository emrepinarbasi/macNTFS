/* SPDX-License-Identifier: GPL-2.0-or-later
 * Read-only NTFS health inspection using libntfs-3g. No read-write probe is used.
 */
#include "config.h"
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <string.h>
#include "volume.h"
#include "inode.h"
#include "attrib.h"
#include "logfile.h"
#include "logging.h"

static const char *check_log(ntfs_volume *vol) {
    ntfs_inode *ni = ntfs_inode_open(vol, FILE_LogFile);
    if (!ni) return "damaged";
    ntfs_attr *na = ntfs_attr_open(ni, AT_DATA, AT_UNNAMED, 0);
    RESTART_PAGE_HEADER *rp = NULL;
    const char *state = "unknown";
    if (na) {
        int valid = ntfs_check_logfile(na, &rp);
        int clean = valid && ntfs_is_logfile_clean(na, rp);
        state = !valid ? "damaged" : clean ? "clean" : "dirty";
        /* Windows cached metadata must be rejected even if the clean bit is set. */
        if (rp && rp->major_ver == const_cpu_to_le16(2) && rp->minor_ver == 0)
            state = "hibernated";
    }
    free(rp);
    if (na) ntfs_attr_close(na);
    if (ntfs_inode_close(ni)) state = "unknown";
    return state;
}

int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "--version")) {
        puts("macntfs-health 0.2.0 / NTFS-3G " VERSION);
        return 0;
    }
    if (argc != 2) { fputs("Usage: macntfs-health device-or-image\n", stderr); return 64; }
    ntfs_log_set_handler(ntfs_log_handler_stderr);
    /* Both flags are intentional: opening, inspection and closing remain read-only. */
    ntfs_volume *vol = ntfs_mount(argv[1], NTFS_MNT_RDONLY | NTFS_MNT_FORENSIC);
    const char *state = "unknown";
    int saved_errno = errno;
    if (vol) {
        errno = 0;
        if (ntfs_volume_check_hiberfile(vol, 0) < 0) {
            state = errno == EPERM ? "hibernated" : "unknown";
        } else if (vol->flags & VOLUME_IS_DIRTY) {
            state = "dirty";
        } else if (vol->flags & ~VOLUME_IS_DIRTY) {
            state = "damaged";
        } else {
            state = check_log(vol);
        }
        saved_errno = errno;
        if (ntfs_umount(vol, FALSE)) { state = "unknown"; saved_errno = errno; }
    }
    printf("{\"schemaVersion\":1,\"engineVersion\":\"%s\",\"health\":\"%s\",\"readOnly\":true,\"errorNumber\":%d}\n",
           VERSION, state, !strcmp(state, "clean") ? 0 : saved_errno);
    return !strcmp(state, "clean") ? 0 : 2;
}
