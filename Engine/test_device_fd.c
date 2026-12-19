/* Capability rejection tests on scratch files only. GPL-2.0-or-later. */
#include "device_fd.h"
#include <assert.h>
#include <stdio.h>

int main(void)
{
    char first[] = "/private/tmp/macntfs-fd-a-XXXXXX";
    char other[] = "/private/tmp/macntfs-fd-b-XXXXXX", value[32];
    int fd = mkstemp(first), second = mkstemp(other), ro, duplicate;
    assert(fd >= 3 && second >= 3);
    unsetenv("MACNTFS_DEVICE_FD");
    assert(macntfs_device_fd(first, O_RDONLY) == -2);
    ro = open(first, O_RDONLY);
    snprintf(value, sizeof(value), "%d", ro);
    setenv("MACNTFS_DEVICE_FD", value, 1);
    duplicate = macntfs_open_device(first, O_RDONLY);
    assert(duplicate >= 3 && duplicate != ro);
    assert((fcntl(duplicate, F_GETFD) & FD_CLOEXEC) != 0);
    assert(macntfs_open_device(first, O_RDWR) == -1);
    assert(macntfs_open_device(other, O_RDONLY) == -1);
    close(duplicate);
    snprintf(value, sizeof(value), "%d", fd);
    setenv("MACNTFS_DEVICE_FD", value, 1);
    assert(macntfs_open_device(first, O_RDONLY) == -1);
    duplicate = macntfs_open_device(first, O_RDWR);
    assert(duplicate >= 3); close(duplicate);
    setenv("MACNTFS_DEVICE_FD", "9999999999999999999999999", 1);
    assert(macntfs_open_device(first, O_RDONLY) == -1);
    setenv("MACNTFS_DEVICE_FD", "3garbage", 1);
    assert(macntfs_open_device(first, O_RDONLY) == -1);
    setenv("MACNTFS_DEVICE_FD", "", 1);
    assert(macntfs_open_device(first, O_RDONLY) == -1);
    setenv("MACNTFS_DEVICE_FD", "0", 1);
    assert(macntfs_open_device(first, O_RDONLY) == -1);
    close(ro); close(fd); close(second); unlink(first); unlink(other);
    puts("PASS: inherited descriptor identity, mode, duplication and malformed-input rejection");
    return 0;
}
