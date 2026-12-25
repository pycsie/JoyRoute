#ifndef JOYROUTE_H
#define JOYROUTE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    int32_t state;    // 0 未啟動、1 模擬中、2 重新連線中、3 已中斷
    int32_t mode;     // 0 定點、1 搖桿、2 路線
    bool paused;
    double lat;
    double lon;
    double progress;  // 路線進度 0...1
} JRStatus;

int32_t jr_check_pairing(const uint8_t *data, size_t len);
int32_t jr_start(const uint8_t *pairing, size_t len, const char *ip, double lat, double lon);
int32_t jr_mount(const uint8_t *pairing, size_t len, const char *ip,
                 const uint8_t *image, size_t image_len,
                 const uint8_t *trust, size_t trust_len,
                 const uint8_t *manifest, size_t manifest_len);
int32_t jr_stop(void);
int32_t jr_teleport(double lat, double lon);
int32_t jr_joystick(double bearing, double speed);
int32_t jr_route(const double *coords, size_t count, double speed, int32_t repeat, bool vary);
int32_t jr_pause(bool paused);
int32_t jr_route_speed(double speed);
JRStatus jr_status(void);
int32_t jr_loopback_start(const uint8_t *server_private, const uint8_t *client_public);
bool jr_loopback_connected(void);
size_t jr_gpx(const uint8_t *data, size_t len, double *out, size_t cap);
void jr_error(char *buf, size_t cap);

#endif
