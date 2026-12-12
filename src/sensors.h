/* Turns raw AMD family 17h/19h register values into readings. No OS dependencies. */
#ifndef B40S_SENSORS_H
#define B40S_SENSORS_H

#include <stdint.h>

/* Anything outside these is a failed read, not a measurement. */
#define B40S_MAX_TEMP_C      125
#define B40S_MAX_WATTS       500
/* A longer gap (sleep, hibernate) can wrap the energy counter more than once. */
#define B40S_MAX_GAP_SECONDS 30.0

/* Tctl register (SMN 0x59800). Returns 0 if the value is not plausible. */
static int b40s_temperature(uint32_t raw, int *celsius)
{
    int milli = (int)((raw >> 21) & 0x7FF) * 125;

    if ((raw & 0x80000) || (raw & 0x30000) == 0x30000) milli -= 49000;
    if (milli < 1000 || milli > B40S_MAX_TEMP_C * 1000) return 0;
    *celsius = milli / 1000;
    return 1;
}

/* Joules per energy counter step, from MSR 0xC0010299. */
static double b40s_energy_unit(uint64_t raw)
{
    return 1.0 / (double)(1ULL << ((raw >> 8) & 0x1F));
}

/*
 * Average watts between two readings of the 32-bit energy counter (MSR
 * 0xC001029B). Returns 0 if no believable figure can be made from them.
 */
static int b40s_power(uint32_t before, uint32_t after, double joules_per_unit,
                      double seconds, int *watts)
{
    double w;

    if (!(seconds > 0) || seconds >= B40S_MAX_GAP_SECONDS) return 0;
    /* Reject intervals that could hide a full counter cycle at plausible power. */
    if (!(joules_per_unit > 0 && joules_per_unit <= 1.0)
        || seconds * B40S_MAX_WATTS >= 4294967296.0 * joules_per_unit) return 0;
    /* Unsigned subtraction handles a single wrap-around. */
    w = (double)(uint32_t)(after - before) * joules_per_unit / seconds;
    /* A counter that was reset looks like an enormous wrap. */
    if (w > B40S_MAX_WATTS) return 0;
    *watts = (int)w;
    return 1;
}

#endif
