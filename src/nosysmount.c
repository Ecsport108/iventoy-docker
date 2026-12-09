/* Lets iVentoy run without CAP_SYS_ADMIN. Its only mount is a private sysfs
   at ./data/sys (mkdir, mount sysfs, read, umount, rmdir). We make ./data/sys a
   symlink to the container's read-only /sys and skip the mount. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/mount.h>

static int is_sys(const char *p) {
    size_t n = p ? strlen(p) : 0;
    return n >= 8 && strcmp(p + n - 8, "data/sys") == 0;
}

#define REAL(ret, name, ...) ret (*real)(__VA_ARGS__) = dlsym(RTLD_NEXT, name)

int mkdir(const char *p, mode_t m) {
    if (is_sys(p)) { unlink(p); return symlink("/sys", p); }
    REAL(int, "mkdir", const char *, mode_t); return real(p, m);
}

int rmdir(const char *p) {
    if (is_sys(p)) return unlink(p);
    REAL(int, "rmdir", const char *); return real(p);
}

int mount(const char *s, const char *t, const char *fs, unsigned long f, const void *d) {
    if (fs && strcmp(fs, "sysfs") == 0 && is_sys(t)) return 0;
    REAL(int, "mount", const char *, const char *, const char *, unsigned long, const void *);
    return real(s, t, fs, f, d);
}

int umount2(const char *t, int f) {
    if (is_sys(t)) return 0;
    REAL(int, "umount2", const char *, int); return real(t, f);
}

int umount(const char *t) {
    if (is_sys(t)) return 0;
    REAL(int, "umount", const char *); return real(t);
}
