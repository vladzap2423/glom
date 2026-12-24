#ifndef PINGVELA_CORE_H
#define PINGVELA_CORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PvCore PvCore;

/* ABI version of the linked library. */
uint32_t pv_core_abi_version(void);

/* Opens an encrypted database for one account. Path and account are UTF-8,
 * NUL-terminated strings. key32 addresses 32 readable bytes. out addresses
 * writable storage and receives NULL on failure. Returns 0 on success,
 * 1 for invalid arguments, 2 for storage/key failure, 3 for internal failure.
 * Inputs need only remain valid for the duration of this call. */
int32_t pv_core_open(const char *path, const char *account, const uint8_t *key32,
                     PvCore **out);

/* Returns an owned, NUL-terminated UTF-8 JSON response. A NULL response
 * indicates invalid pointers or internal failure. Read response bytes
 * without modification, then release with pv_core_free.
 * Concurrent calls on a live handle are serialized. */
char *pv_core_call(PvCore *core, const char *request);

/* Releases a response, or accepts NULL. */
void pv_core_free(char *response);

/* Releases a handle, or accepts NULL. The caller must finish all operations
 * and prevent any future call on the handle before closing it. */
void pv_core_close(PvCore *core);

#ifdef __cplusplus
}
#endif

#endif
