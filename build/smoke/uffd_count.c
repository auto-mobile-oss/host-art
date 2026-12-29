// Counts the userfaultfd ioctls a process makes, for smoke/gc-linux.sh: LD_PRELOAD this and it prints
// the counts to stderr when the process ends. UFFDIO_COPY is _IOWR(0xAA, 0x03, 40 bytes), UFFDIO_MOVE
// _IOWR(0xAA, 0x05, 40 bytes) (include/uapi/linux/userfaultfd.h of Linux 6.8).
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdarg.h>
#include <stdio.h>
#include <sys/ioctl.h>

static const unsigned long kCopy = _IOWR(0xAA, 0x03, char[40]);
static const unsigned long kMove = _IOWR(0xAA, 0x05, char[40]);
static long copy_ok, copy_fail, move_ok, move_fail;

int ioctl(int fd, unsigned long request, ...) {
  static int (*real)(int, unsigned long, void*);
  if (!real) real = (int (*)(int, unsigned long, void*))dlsym(RTLD_NEXT, "ioctl");
  va_list ap;
  va_start(ap, request);
  void* arg = va_arg(ap, void*);
  va_end(ap);
  int r = real(fd, request, arg);
  if (request == kCopy) r == 0 ? copy_ok++ : copy_fail++;
  if (request == kMove) r == 0 ? move_ok++ : move_fail++;
  return r;
}

// dalvikvm ends with _exit or exit; only a process that used userfaultfd reports.
static void report(void) {
  static int done;
  if (done++ || (!move_ok && !move_fail && !copy_ok && !copy_fail)) return;
  fprintf(stderr, "uffd ioctls: MOVE ok=%ld failed=%ld, COPY ok=%ld failed=%ld\n", move_ok, move_fail, copy_ok, copy_fail);
}

void exit(int status) {
  report();
  void (*real)(int) = (void (*)(int))dlsym(RTLD_NEXT, "exit");
  real(status);
  __builtin_unreachable();
}

void _exit(int status) {
  report();
  void (*real)(int) = (void (*)(int))dlsym(RTLD_NEXT, "_exit");
  real(status);
  __builtin_unreachable();
}
