#include "Launch.h"
#include <unistd.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>

int run_ntfs(const char *program, const char *device, const char *mountpoint, const char *options) {
    if (getuid()<501 || geteuid()!=getuid() || getgid()==0 || getegid()!=getgid() ||
        !program || !device || (!!mountpoint != !!options) ||
        (fcntl(3,F_GETFL) & O_ACCMODE) != (mountpoint ? O_RDWR : O_RDONLY) ||
        fcntl(3,F_SETFD,0)!=0) return 77;
    signal(SIGTERM,SIG_DFL);
    signal(SIGINT,SIG_DFL);
    char *env[]={"LANG=en_US.UTF-8","HOME=/var/empty",
                 "PATH=/usr/bin:/bin:/usr/sbin:/sbin","MACNTFS_DEVICE_FD=3",NULL};
    char *health[]={(char *)program,(char *)device,NULL};
    char *engine[]={(char *)program,(char *)device,(char *)mountpoint,"-o",(char *)options,NULL};
    execve(program, mountpoint ? engine : health, env);
    return 78;
}
