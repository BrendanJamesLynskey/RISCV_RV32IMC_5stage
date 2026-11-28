/* string.h — the four functions the kernel and demo use; defined in demo/main.c (no C library on BRV32P). */
#include <stddef.h>
void *memset( void *d, int c, size_t n );
void *memcpy( void *d, const void *s, size_t n );
int memcmp( const void *a, const void *b, size_t n );
size_t strlen( const char *s );
