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

/// Dynamically loads the requested QEMU dylib ("libqemu-aarch64.dylib" or "libqemu-x86_64.dylib")
/// from @rpath / Frameworks and runs qemu_init + qemu_main_loop + qemu_cleanup synchronously.
/// Returns 0 on clean shutdown, or negative errno/error code on failure.
int qb_run_qemu(const char *dylib_name, int argc, char *const argv[], char *err_buf, int err_buf_len);

#ifdef __cplusplus
}
#endif

#endif
