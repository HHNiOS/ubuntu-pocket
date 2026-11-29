#include "QemuBridge.h"

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#define CS_OPS_STATUS 0
#define CS_DEBUGGED 0x10000000

extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);

typedef void (*qemu_init_fn)(int argc, char **argv);
typedef int (*qemu_main_loop_fn)(void);
typedef void (*qemu_cleanup_fn)(void);

bool qb_is_jit_enabled(void) {
    uint32_t flags = 0;
    if (csops(getpid(), CS_OPS_STATUS, &flags, sizeof(flags)) == 0) {
        return (flags & CS_DEBUGGED) != 0;
    }
    return false;
}

int qb_create_serial_pair(int fds[2]) {
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, fds) != 0) {
        return -errno;
    }
    int flags = fcntl(fds[0], F_GETFL, 0);
    if (flags >= 0) {
        fcntl(fds[0], F_SETFL, flags | O_NONBLOCK);
    }
    return 0;
}

int qb_run_qemu(const char *dylib_name, int argc, char *const argv[], char *err_buf, int err_buf_len) {
    if (!dylib_name || argc <= 0 || !argv) {
        if (err_buf && err_buf_len > 0) snprintf(err_buf, err_buf_len, "Invalid arguments");
        return -EINVAL;
    }

    char path_buf[512];
    snprintf(path_buf, sizeof(path_buf), "@rpath/%s", dylib_name);

    void *handle = dlopen(path_buf, RTLD_LOCAL | RTLD_NOW);
    if (!handle) {
        const char *dlerr = dlerror();
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, err_buf_len, "dlopen(%s) failed: %s", path_buf, dlerr ? dlerr : "unknown");
        }
        return -ENOENT;
    }

    qemu_init_fn q_init = (qemu_init_fn)dlsym(handle, "qemu_init");
    qemu_main_loop_fn q_loop = (qemu_main_loop_fn)dlsym(handle, "qemu_main_loop");
    qemu_cleanup_fn q_clean = (qemu_cleanup_fn)dlsym(handle, "qemu_cleanup");

    if (!q_init || !q_loop || !q_clean) {
        if (err_buf && err_buf_len > 0) {
            snprintf(err_buf, err_buf_len, "Missing QEMU symbols in %s", dylib_name);
        }
        dlclose(handle);
        return -ENOSYS;
    }

    q_init(argc, (char **)argv);
    int rc = q_loop();
    q_clean();
    dlclose(handle);
    return rc;
}
