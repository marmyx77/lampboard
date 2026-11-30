#include "csyscalls.h"

#if defined(__linux__)
#include <sys/vfs.h>
#include <sys/prctl.h>

long lb_filesystem_type(int fd) {
    struct statfs info;
    if (fstatfs(fd, &info) != 0) return -1;
    return (long)info.f_type;
}

int lb_child_subreaper(int on) {
    return prctl(PR_SET_CHILD_SUBREAPER, on ? 1 : 0, 0, 0, 0) == 0 ? 0 : -1;
}
#else
long lb_filesystem_type(int fd) { (void)fd; return -1; }
int lb_child_subreaper(int on) { (void)on; return -1; }
#endif
