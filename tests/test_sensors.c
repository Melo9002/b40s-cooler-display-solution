#include <stdio.h>
#include "../src/sensors.h"

static int failures;

#define CHECK(condition) \
    do { if (!(condition)) { printf("FAIL line %d: %s\n", __LINE__, #condition); failures++; } } while (0)

/* Tctl register value for a temperature in 1/8 degree steps. */
static uint32_t tctl(unsigned eighths) { return (uint32_t)eighths << 21; }

int main(void)
{
    const double unit = 1.0 / 65536; /* what Ryzen reports: 2^-16 J */
    int c = -1, w = -1;

    /* temperature */
    CHECK(b40s_temperature(tctl(40 * 8), &c) && c == 40);
    CHECK(b40s_temperature(tctl(75 * 8 + 7), &c) && c == 75);
    CHECK(b40s_temperature(tctl(125 * 8), &c) && c == 125);
    CHECK(b40s_temperature(tctl(99 * 8) | 0x80000, &c) && c == 50);
    CHECK(b40s_temperature(tctl(99 * 8) | 0x30000, &c) && c == 50);
    CHECK(b40s_temperature(tctl(99 * 8) | 0x10000, &c) && c == 99);
    CHECK(!b40s_temperature(0, &c));
    CHECK(!b40s_temperature(tctl(7), &c)); /* would display zero */
    CHECK(b40s_temperature(tctl(8), &c) && c == 1);
    CHECK(!b40s_temperature(tctl(125 * 8 + 1), &c));
    CHECK(!b40s_temperature(tctl(126 * 8), &c));
    CHECK(!b40s_temperature(0xFFFFFFFFu, &c));
    CHECK(!b40s_temperature(tctl(20 * 8) | 0x80000, &c));

    /* energy unit */
    CHECK(b40s_energy_unit(0x000A1003) == unit);

    /* power */
    CHECK(b40s_power(1000, 1000 + 65u * 65536, unit, 1.0, &w) && w == 65);
    CHECK(b40s_power(0, 65u * 65536, unit, 2.0, &w) && w == 32);
    CHECK(b40s_power(0xFFFFFFFFu - 65535, 9u * 65536, unit, 1.0, &w) && w == 10); /* wrap */
    CHECK(b40s_power(5, 5, unit, 1.0, &w) && w == 0);
    CHECK(!b40s_power(3000000000u, 100, unit, 1.0, &w));      /* counter reset */
    CHECK(!b40s_power(0, 65536, unit, 30.0, &w));             /* long gap */
    CHECK(!b40s_power(0, 65536, unit, 3600.0, &w));
    CHECK(!b40s_power(0, 65536, unit, 0.0, &w));
    CHECK(!b40s_power(0, 65536, unit, -1.0, &w));
    CHECK(b40s_power(0, 500u * 65536, unit, 1.0, &w) && w == 500);
    CHECK(!b40s_power(0, 501u * 65536, unit, 1.0, &w));
    CHECK(!b40s_power(0, 65536, 0.0, 1.0, &w));
    CHECK(!b40s_power(0, 65536, 1.0 / (1u << 24), 1.0, &w)); /* 256 J per cycle */

    printf(failures ? "%d test(s) failed\n" : "sensor tests passed\n", failures);
    return failures != 0;
}
