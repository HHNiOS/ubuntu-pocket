#ifndef QEMU_BRIDGE_H
#define QEMU_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Returns true if the current iOS process has CS_DEBUGGED (JIT enabled).
bool qb_is_jit_enabled(void);

/// Creates a connected UNIX socketpair for serial I/O; returns 0 on success.
int qb_create_serial_pair(int fds[2]);

/// Dynamically loads the requested QEMU dylib from @rpath / Frameworks
/// and runs qemu_init + qemu_main_loop + qemu_cleanup synchronously.
/// If log_fd >= 0, stderr is redirected to log_fd during execution.
/// Returns 0 on clean shutdown, or negative errno/error code on failure.
int qb_run_qemu(const char *dylib_name, int argc, char *const argv[], int log_fd, char *err_buf, int err_buf_len);

/// Streams a gzip-compressed disk image into dst_path with sparse zero-block skipping.
/// Returns 0 on success, or negative errno on failure.
int qb_gunzip_file(const char *src_gz_path, const char *dst_path);

#ifdef __cplusplus
}
#endif

#endif
