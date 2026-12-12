#include <stdio.h>
#include "../src/protocol.h"

static int failures;

static void expect(int temp, int watts, int f, const uint8_t want[8])
{
    uint8_t got[B40S_REPORT_LEN];
    int i;

    b40s_build_report(got, temp, watts, f);
    for (i = 0; i < B40S_REPORT_LEN; i++) {
        if (got[i] != (i < 8 ? want[i] : 0)) {
            printf("FAIL temp=%d watts=%d f=%d byte %d: got %02X\n", temp, watts, f, i, got[i]);
            failures++;
            return;
        }
    }
}

int main(void)
{
    expect(40, 7, 0, (const uint8_t[8]){ 7, 0, 4, 0, 0x40, 0, 0, 7 });
    expect(39, 123, 0, (const uint8_t[8]){ 7, 0, 3, 9, 0x30, 1, 2, 3 });
    expect(105, 1500, 0, (const uint8_t[8]){ 7, 1, 0, 5, 0xA0, 9, 9, 9 });
    expect(-5, -1, 0, (const uint8_t[8]){ 7, 0, 0, 0, 0x00, 0, 0, 0 });
    /* 40 C is 104 F; the bar stays on the Celsius value. */
    expect(40, 65, 1, (const uint8_t[8]){ 7, 1, 0, 4, 0x41, 0, 6, 5 });

    /* Bar steps and limits. */
    expect(9, 0, 0, (const uint8_t[8]){ 7, 0, 0, 9, 0x00, 0, 0, 0 });
    expect(10, 0, 0, (const uint8_t[8]){ 7, 0, 1, 0, 0x10, 0, 0, 0 });
    expect(100, 999, 0, (const uint8_t[8]){ 7, 1, 0, 0, 0xA0, 9, 9, 9 });
    expect(1000, 1000, 0, (const uint8_t[8]){ 7, 9, 9, 9, 0xA0, 9, 9, 9 });
    /* Fahrenheit: rounding down, and no reading stays zero. */
    expect(37, 0, 1, (const uint8_t[8]){ 7, 0, 9, 8, 0x31, 0, 0, 0 });
    expect(0, 0, 1, (const uint8_t[8]){ 7, 0, 0, 0, 0x01, 0, 0, 0 });

    printf(failures ? "%d test(s) failed\n" : "protocol tests passed\n", failures);
    return failures != 0;
}
