#ifndef AIMMY_CORT_H
#define AIMMY_CORT_H
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct AimSession AimSession;
typedef struct {
    int width, height;
    bool dynamic, half;
    const char *names;
} AimInput;

typedef struct {
    // Borrowed until the next inference or session destruction.
    const float *values;
    int rows, columns;
    int padX, padY, scaledWidth, scaledHeight;
} AimOutput;

const char *aim_version(void);
AimSession *aim_open(const void *bytes, size_t count, bool coreML, int size, AimInput *info,
                     char *error, size_t capacity);
void aim_use_yolox(AimSession *session);
void aim_close(AimSession *session);
// Pass NULL pixels for a zero-filled warmup.
bool aim_predict(AimSession *session, const uint8_t *pixels, size_t rowBytes, int width, int height,
                 int maskX, int maskY, int maskWidth, int maskHeight, AimOutput *output,
                 char *error, size_t capacity);
#ifdef __cplusplus
}
#endif
#endif
