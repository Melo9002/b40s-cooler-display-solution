/* Display report for USB 1A2C:4D84. See docs/PROTOCOL.md. No OS dependencies. */
#ifndef B40S_PROTOCOL_H
#define B40S_PROTOCOL_H

#include <stdint.h>
#include <string.h>

#define B40S_REPORT_LEN 64
#define B40S_REPORT_ID  0x07

static int b40s_clamp(int v) { return v < 0 ? 0 : v > 999 ? 999 : v; }

static void b40s_digits(uint8_t *out, int v)
{
    out[0] = (uint8_t)(v / 100 % 10);
    out[1] = (uint8_t)(v / 10 % 10);
    out[2] = (uint8_t)(v % 10);
}

/* The bar always follows Celsius, even when Fahrenheit digits are shown. */
static void b40s_build_report(uint8_t report[B40S_REPORT_LEN], int temp_c, int watts, int fahrenheit)
{
    int c = b40s_clamp(temp_c);
    int shown = (fahrenheit && c) ? b40s_clamp(c * 9 / 5 + 32) : c;
    int bar = c / 10 > 10 ? 10 : c / 10;

    memset(report, 0, B40S_REPORT_LEN);
    report[0] = B40S_REPORT_ID;
    b40s_digits(report + 1, shown);
    report[4] = (uint8_t)((bar << 4) | (fahrenheit ? 1 : 0));
    b40s_digits(report + 5, b40s_clamp(watts));
}

#endif
