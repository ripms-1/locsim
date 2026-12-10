#ifndef LOCSIM_BRIDGE_H
#define LOCSIM_BRIDGE_H
#include <stddef.h>
#include <stdint.h>
typedef struct LocsimSession LocsimSession;
// All calls block. Use one background serial queue; never call on the UI thread.
// Errors are allocated strings. Free them with locsim_string_free.
LocsimSession *locsim_connect(const uint8_t *pairing, size_t length,
                             const char *address, char **error);
int32_t locsim_set(LocsimSession *session, double latitude, double longitude, char **error);
int32_t locsim_clear(LocsimSession *session, char **error);
void locsim_disconnect(LocsimSession *session);
void locsim_string_free(char *string);
#endif
