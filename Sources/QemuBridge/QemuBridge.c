#include "QemuBridge.h"

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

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

int qb_run_qemu(const char *dylib_name, int argc, char *const argv[], int log_fd, char *err_buf, int err_buf_len) {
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

    signal(SIGPIPE, SIG_IGN);

    int saved_stderr = -1;
    int saved_stdout = -1;
    if (log_fd >= 0) {
        fflush(stderr);
        fflush(stdout);
        saved_stderr = dup(STDERR_FILENO);
        saved_stdout = dup(STDOUT_FILENO);
        dup2(log_fd, STDERR_FILENO);
        dup2(log_fd, STDOUT_FILENO);
        setvbuf(stderr, NULL, _IONBF, 0);
        setvbuf(stdout, NULL, _IONBF, 0);
    }

    q_init(argc, (char **)argv);
    int rc = q_loop();
    q_clean();

    if (saved_stderr >= 0) {
        fflush(stderr);
        dup2(saved_stderr, STDERR_FILENO);
        close(saved_stderr);
    }
    if (saved_stdout >= 0) {
        fflush(stdout);
        dup2(saved_stdout, STDOUT_FILENO);
        close(saved_stdout);
    }

    dlclose(handle);
    return rc;
}

static bool is_all_zero(const uint8_t *buf, size_t len) {
    const uint64_t *p = (const uint64_t *)buf;
    size_t words = len / sizeof(uint64_t);
    for (size_t i = 0; i < words; i++) {
        if (p[i] != 0) return false;
    }
    for (size_t i = words * sizeof(uint64_t); i < len; i++) {
        if (buf[i] != 0) return false;
    }
    return true;
}

int qb_gunzip_file(const char *src_gz_path, const char *dst_path, qb_progress_fn progress_cb, void *ctx) {
    if (!src_gz_path || !dst_path) return -EINVAL;

    struct stat st;
    off_t src_size = (stat(src_gz_path, &st) == 0 && st.st_size > 0) ? st.st_size : 0;

    gzFile gz = gzopen(src_gz_path, "rb");
    if (!gz) return -(errno ? errno : EIO);

    int out_fd = open(dst_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (out_fd < 0) {
        int err = errno ? errno : EIO;
        gzclose(gz);
        return -err;
    }

    const size_t chunk_size = 65536;
    uint8_t *buf = (uint8_t *)malloc(chunk_size);
    if (!buf) {
        close(out_fd);
        gzclose(gz);
        return -ENOMEM;
    }

    off_t total = 0;
    double last_reported = -1.0;
    int rc = 0;
    for (;;) {
        int n = gzread(gz, buf, (unsigned int)chunk_size);
        if (n < 0) {
            rc = -EIO;
            break;
        }
        if (n == 0) {
            break;
        }
        if (is_all_zero(buf, (size_t)n)) {
            if (lseek(out_fd, (off_t)n, SEEK_CUR) < 0) {
                rc = -(errno ? errno : EIO);
                break;
            }
        } else {
            size_t off = 0;
            while (off < (size_t)n) {
                ssize_t w = write(out_fd, buf + off, (size_t)n - off);
                if (w < 0) {
                    if (errno == EINTR) continue;
                    rc = -(errno ? errno : EIO);
                    break;
                }
                off += (size_t)w;
            }
            if (rc != 0) break;
        }
        total += (off_t)n;
        if (progress_cb && src_size > 0) {
            double frac = (double)gzoffset(gz) / (double)src_size;
            if (frac > 1.0) frac = 1.0;
            if (frac - last_reported >= 0.01) {
                last_reported = frac;
                progress_cb(frac, ctx);
            }
        }
    }

    if (rc == 0 && ftruncate(out_fd, total) != 0) {
        rc = -(errno ? errno : EIO);
    }

    free(buf);
    close(out_fd);
    gzclose(gz);
    if (rc != 0) {
        unlink(dst_path);
    } else if (progress_cb) {
        progress_cb(1.0, ctx);
    }
    return rc;
}
