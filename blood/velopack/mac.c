// The few things of an install that a Mac asks its system for directly.
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <pwd.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

extern char **environ;

static int32_t give(const char *text, uint8_t *out, size_t room) {
    size_t len = strlen(text);
    if (len > room) return -1;
    memcpy(out, text, len);
    return (int32_t)len;
}

/// The running program's own file: how many bytes, or -1.
int32_t sp_velopack_exe(uint8_t *out, size_t room) {
    char path[PATH_MAX];
    uint32_t size = sizeof path;
    if (_NSGetExecutablePath(path, &size) != 0) return -1;
    return give(path, out, room);
}

/// This person's own folder: how many bytes, or -1.
int32_t sp_velopack_home(uint8_t *out, size_t room) {
    const char *home = getenv("HOME");
    if (!home || !*home) {
        struct passwd *who = getpwuid(getuid());
        home = who ? who->pw_dir : NULL;
    }
    return home ? give(home, out, room) : -1;
}

/// Locks the file at `path`, which ends with a zero, as Velopack's updater does. Its descriptor, or
/// an error number below zero.
int32_t sp_velopack_lock(const char *path, size_t len) {
    (void)len;
    int fd;
    do fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0666);
    while (fd == -1 && errno == EINTR);
    if (fd == -1) return -errno;
    int got;
    do got = lockf(fd, F_TLOCK, 0);
    while (got == -1 && errno == EINTR);
    if (got == 0) return fd;
    int why = errno;
    close(fd);
    return -why;
}

void sp_velopack_unlock(int32_t fd) { close(fd); }

void sp_velopack_forget(const char *name, size_t len) {
    (void)len;
    unsetenv(name);
}

/// Starts a program that goes on when this one ends. `args` are the program and what it is told, each
/// ended by a zero; `folder` ends with one too. 0, or an error number.
int32_t sp_velopack_start(const char *args, size_t args_len, const char *folder, size_t folder_len) {
    (void)folder_len;
    size_t count = 0;
    for (size_t i = 0; i < args_len; i++) count += args[i] == 0;
    if (count == 0) return EINVAL;
    char **argv = calloc(count + 1, sizeof *argv);
    if (!argv) return ENOMEM;
    size_t from = 0, n = 0;
    for (size_t i = 0; i < args_len; i++) {
        if (args[i] != 0) continue;
        argv[n++] = (char *)args + from;
        from = i + 1;
    }
    posix_spawn_file_actions_t files;
    posix_spawnattr_t how;
    posix_spawn_file_actions_init(&files);
    posix_spawnattr_init(&how);
    posix_spawn_file_actions_addchdir_np(&files, folder);
    // The program starts with the signals a new one expects, whatever this one does with them.
    sigset_t none, all;
    sigemptyset(&none);
    sigfillset(&all);
    posix_spawnattr_setsigmask(&how, &none);
    posix_spawnattr_setsigdefault(&how, &all);
    posix_spawnattr_setflags(&how, POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT);
    // With the flag above only these are passed on.
    for (int fd = 0; fd < 3; fd++) if (fcntl(fd, F_GETFD) != -1) posix_spawn_file_actions_addinherit_np(&files, fd);
    pid_t child;
    int wrong = posix_spawn(&child, argv[0], &files, &how, argv, environ);
    posix_spawn_file_actions_destroy(&files);
    posix_spawnattr_destroy(&how);
    free(argv);
    return wrong;
}
