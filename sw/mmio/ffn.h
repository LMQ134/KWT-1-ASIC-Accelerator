#ifndef KWT_FFN_H
#define KWT_FFN_H
#include <stdint.h>
#include <stddef.h>
enum { FFN_OK=0, FFN_BUSY=-1, FFN_TIMEOUT=-2, FFN_ERROR=-3, FFN_ARGUMENT=-4 };
/* base must be mapped by the organizer SoC's ICB address decoder. */
int ffn_run(uintptr_t base, const int16_t x[6336], const int16_t w[16384],
            const int32_t bias[256], unsigned shift, int16_t y[25344],
            uint32_t poll_limit);
#endif
