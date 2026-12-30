// Counts the userfaultfd ioctls a process makes, for smoke/gc-linux.sh: LD_PRELOAD this and it prints
// the counts to stderr when the process ends. UFFDIO_COPY is _IOWR(0xAA, 0x03, 40 bytes), UFFDIO_MOVE
// _IOWR(0xAA, 0x05, 40 bytes) (include/uapi/linux/userfaultfd.h of Linux 6.8).
//
// With UFFD_REFUSE set, the process gets EPERM for userfaultfd, as in a sandbox that allows none (Docker's default one),
// and is told of any such ioctl it makes all the same.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <sys/syscall.h>

static const unsigned long kCopy = _IOWR(0xAA, 0x03, char[40]);
static const unsigned long kMove = _IOWR(0xAA, 0x05, char[40]);
static long copy_ok, copy_fail, move_ok, move_fail;

long syscall(long number, ...) {
  static long (*real)(long, long, long, long, long, long, long);
  if (number == SYS_userfaultfd && getenv("UFFD_REFUSE")) {
    errno = EPERM;
    return -1;
  }
  if (!real) real = (long (*)(long, long, long, long, long, long, long))dlsym(RTLD_NEXT, "syscall");
  va_list ap;
  va_start(ap, number);
  long a[6];
  for (int i = 0; i < 6; i++) a[i] = va_arg(ap, long);
  va_end(ap);
  return real(number, a[0], a[1], a[2], a[3], a[4], a[5]);
}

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
