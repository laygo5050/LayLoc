#ifndef LAYLOC_DEVICE_TUNNEL_H
#define LAYLOC_DEVICE_TUNNEL_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

char *layloc_tunnel_validate_pairing(const uint8_t *bytes, size_t len);
char *layloc_tunnel_probe(const char *host_ip, const uint8_t *bytes, size_t len);
char *layloc_tunnel_start_or_update(
    const char *host_ip,
    const uint8_t *bytes,
    size_t len,
    double latitude,
    double longitude
);
char *layloc_tunnel_stop_and_clear(void);
void layloc_tunnel_free_string(char *ptr);

#ifdef __cplusplus
}
#endif

#endif
