/* SPDX-License-Identifier: GPL-2.0-or-later
 * Exercise the actual static create callback without a FUSE mount or device.
 * Substitute only the FUSE context and the inode operations in this test.
 */
#define main ntfs_driver_main
#define ntfs_pathname_to_inode lookup_parent
#define ntfs_create create_child
#define ntfs_inode_close close_parent
#define ntfs_inode_close_in_dir close_child
#define ntfs_inode_update_times update_parent
#include "ntfs-3g.c"
#undef main
#include <assert.h>

#ifndef DISABLE_PLUGINS
#error This test covers the MacNTFS build with plugins disabled.
#endif

static ntfs_inode parent, child;
static int creates, parent_closes, child_closes, updates;

struct fuse_context *fuse_get_context(void)
{
    static struct fuse_context context;
    return &context;
}

ntfs_inode *lookup_parent(ntfs_volume *vol, ntfs_inode *base, const char *path)
{
    assert(!vol && !base && !strcmp(path, "/parent"));
    return &parent;
}

ntfs_inode *create_child(ntfs_inode *dir, le32 id, const ntfschar *name,
                         u8 length, mode_t type)
{
    assert(dir == &parent && type == S_IFREG);
    ++creates;
    return &child;
}

int close_parent(ntfs_inode *dir)
{
    assert(dir == &parent);
    ++parent_closes;
    return 0;
}

int close_child(ntfs_inode *file, ntfs_inode *dir)
{
    assert(file == &child && dir == &parent);
    ++child_closes;
    return 0;
}

void update_parent(ntfs_inode *dir, ntfs_time_update_flags mask)
{
    assert(dir == &parent && mask == NTFS_UPDATE_MCTIME);
    ++updates;
}

int main(void)
{
    static ntfs_fuse_context_t context;
    ctx = &context;
    parent.mft_no = 42;
    parent.flags = FILE_ATTR_REPARSE_POINT;
    assert(ntfs_fuse_create("/parent/file", S_IFREG | 0600, 0, NULL, NULL)
           == -EOPNOTSUPP);
    assert(parent_closes == 1 && !creates && !child_closes && !updates);
    assert(!NInoDirty(&child));

    parent.flags = 0;
    assert(ntfs_fuse_create("/parent/file", S_IFREG | 0600, 0, NULL, NULL) == 0);
    assert(parent_closes == 2 && creates == 1 && child_closes == 1 && updates == 1);
    assert(NInoDirty(&child));
    puts("PASS: reparse parent rejected with EOPNOTSUPP, normal create succeeded");
    return 0;
}
