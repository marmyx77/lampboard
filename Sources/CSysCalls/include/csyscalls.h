// Two calls Swift cannot reach from the C library's module on Linux: fstatfs(2) (its header is
// not in Glibc's module) and prctl(2) (it takes any number of words). lampd's own, no vendored code.
#ifndef CSYSCALLS_H
#define CSYSCALLS_H

/// The filesystem type (f_type) of an open file, or -1 when it cannot be read or this is no Linux.
long lb_filesystem_type(int fd);

/// prctl(PR_SET_CHILD_SUBREAPER, on): 0 when done, -1 otherwise or where there is no such call.
int lb_child_subreaper(int on);

#endif
