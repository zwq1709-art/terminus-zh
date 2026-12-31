#ifndef LEAK_H
#define LEAK_H

#include <stddef.h>
#include <sys/types.h>

enum { TerminusLeakSize = 65536 };

/* Creates one compressed file inside the caller-owned writable directory. */
int leak_setup(const char* writableDirectory);

/* Run the trigger once into a TerminusLeakSize-byte caller-owned buffer.
 * Returns the number of bytes it put there, -1 if this attempt missed and
 * should be retried, -2 if retrying cannot help. */
ssize_t leak_once(unsigned char* buf);

/* 1 if buf[off] is a byte the target could legitimately hold (the fill
 * pattern, a zero), 0 if it can only have come from somewhere else. */
int leak_expected(const unsigned char* buf, size_t off);

/* Undo leak_setup(): stop background threads, remove what it created, and
 * reset any state leak_once() keeps, since the iOS app can run again in the
 * same process. */
void leak_teardown(void);

#endif
