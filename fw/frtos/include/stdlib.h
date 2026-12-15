/* freestanding shim */
#ifndef _SHIM_STDLIB_H
#define _SHIM_STDLIB_H
#include <stddef.h>
void *malloc(size_t n);
void *calloc(size_t a, size_t b);
void free(void *p);
void abort(void);
#define EXIT_SUCCESS 0
#define EXIT_FAILURE 1
#endif
