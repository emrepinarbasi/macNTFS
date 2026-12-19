/* MacNTFS inherited-device capability, GPL-2.0-or-later.
 * macOS FSKit must run in the user's session. An administrator may open a
 * selected device and pass only that descriptor to the unprivileged engine.
 * This never changes device permissions or grants an ability to open others.
 */
#ifndef MACNTFS_DEVICE_FD_H
#define MACNTFS_DEVICE_FD_H
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

/* -2 means no inherited capability was requested; -1 means fail closed. */
static int macntfs_device_fd(const char *path, int flags)
{
    const char *value = getenv("MACNTFS_DEVICE_FD"), *p;
    long number = 0;
    int mode;
    struct stat named, opened;
    if (!value) return -2;
    if (!*value) goto invalid;
    for (p = value; *p; ++p) {
        if (*p < '0' || *p > '9' || number > (INT_MAX - (*p - '0')) / 10)
            goto invalid;
        number = number * 10 + (*p - '0');
    }
    if (number < 3 || (mode = fcntl((int)number, F_GETFL)) == -1)
        goto invalid;
    /* A read-only request must never retain a writable backing descriptor. */
    if ((mode & O_ACCMODE) != (flags & O_ACCMODE) || (mode & O_APPEND))
        goto invalid;
    if (stat(path, &named) || fstat((int)number, &opened)) goto invalid;
    if ((!S_ISREG(opened.st_mode) && !S_ISBLK(opened.st_mode) && !S_ISCHR(opened.st_mode))
        || (named.st_mode & S_IFMT) != (opened.st_mode & S_IFMT)
        || named.st_dev != opened.st_dev || named.st_ino != opened.st_ino
        || named.st_rdev != opened.st_rdev) goto invalid;
    return (int)number;
invalid:
    errno = EACCES;
    return -1;
}

static inline int macntfs_open_device(const char *path, int flags)
{
    int fd = macntfs_device_fd(path, flags);
    if (fd == -2) return open(path, flags);
    if (fd < 0) return -1;
    return fcntl(fd, F_DUPFD_CLOEXEC, 3);
}
#endif
