/* The maths of the legend64 Sonata programs: range reduction and short series, accurate to about 1e-12 on the ranges a
 * game uses; sqrt and fabs are the FPU's own instructions (math.h).  Not a general libm: no errno, no special cases
 * beyond infinities and zero where they matter. */
#include <math.h>
#include <stdint.h>

static double trunc_(double x) { return (x >= 9.2e18 || x <= -9.2e18) ? x : (double)(long)x; }
double floor(double x) { double t = trunc_(x); return t > x ? t - 1 : t; }
double ceil(double x) { double t = trunc_(x); return t < x ? t + 1 : t; }
double fmod(double x, double y) { return y == 0 ? 0 : x - trunc_(x / y) * y; }

/* sin and cos on [-pi/4, pi/4] */
static double ksin(double x) {
    double z = x * x;
    return x * (1 + z * (-1.0 / 6 + z * (1.0 / 120 + z * (-1.0 / 5040 + z * (1.0 / 362880 + z * (-1.0 / 39916800 + z * (1.0 / 6227020800.0)))))));
}
static double kcos(double x) {
    double z = x * x;
    return 1 + z * (-0.5 + z * (1.0 / 24 + z * (-1.0 / 720 + z * (1.0 / 40320 + z * (-1.0 / 3628800 + z * (1.0 / 479001600.0))))));
}
/* x = q * pi/2 + r, |r| <= pi/4 (Cody-Waite, two parts of pi/2) */
static double reduce(double x, int *q) {
    double k = floor(x * 0.63661977236758134308 + 0.5);
    *q = (int)((long)k & 3);
    return (x - k * 1.57079632673412561417) - k * 6.07710050650619224932e-11;
}
double sin(double x) {
    int q; double r = reduce(x, &q);
    switch (q) { case 0: return ksin(r); case 1: return kcos(r); case 2: return -ksin(r); default: return -kcos(r); }
}
double cos(double x) {
    int q; double r = reduce(x, &q);
    switch (q) { case 0: return kcos(r); case 1: return -ksin(r); case 2: return -kcos(r); default: return ksin(r); }
}
double tan(double x) { return sin(x) / cos(x); }

/* atan: |x| > 1 by pi/2 - atan(1/x), then halved twice (atan x = 2 atan(x / (1 + sqrt(1 + x^2)))), then a series */
double atan(double x) {
    int neg = x < 0; if (neg) x = -x;
    int inv = x > 1; if (inv) x = 1 / x;
    x = x / (1 + sqrt(1 + x * x));
    x = x / (1 + sqrt(1 + x * x));          /* now <= tan(pi/16) */
    double z = x * x, s = 0;
    for (int n = 15; n >= 0; n--) s = 1.0 / (2 * n + 1) - z * s;
    double r = 4 * x * s;
    if (inv) r = M_PI_2 - r;
    return neg ? -r : r;
}
double atan2(double y, double x) {
    if (x > 0) return atan(y / x);
    if (x < 0) return y >= 0 ? atan(y / x) + M_PI : atan(y / x) - M_PI;
    return y > 0 ? M_PI_2 : y < 0 ? -M_PI_2 : 0;
}
double asin(double x) { return atan2(x, sqrt(1 - x * x)); }
double acos(double x) { return atan2(sqrt(1 - x * x), x); }

/* 2^k as a double */
static double pow2i(int k) {
    if (k < -1022) return 0;
    if (k > 1023) return HUGE_VAL;
    union { double d; uint64_t u; } v = { .u = (uint64_t)(k + 1023) << 52 };
    return v.d;
}
double exp(double x) {
    if (x > 709) return HUGE_VAL;
    if (x < -745) return 0;
    double k = floor(x * 1.44269504088896340736 + 0.5);
    double r = (x - k * 6.93145751953125e-1) - k * 1.42860682030941723212e-6;   /* x - k ln 2 */
    double s = 1;
    for (int n = 13; n >= 1; n--) s = 1 + r * s / n;
    return s * pow2i((int)k);
}
double log(double x) {
    if (x <= 0) return x == 0 ? -HUGE_VAL : 0.0 / 0.0;
    union { double d; uint64_t u; } v = { .d = x };
    int e = (int)((v.u >> 52) & 0x7ff) - 1023;
    v.u = (v.u & 0x000fffffffffffffull) | 0x3ff0000000000000ull;   /* the mantissa, in [1, 2) */
    double m = v.d;
    if (m > 1.41421356237309504880) { m *= 0.5; e++; }
    double t = (m - 1) / (m + 1), z = t * t, s = 0;
    for (int n = 12; n >= 0; n--) s = 1.0 / (2 * n + 1) + z * s;
    return 2 * t * s + e * 0.69314718055994530942;
}
double pow(double x, double y) {
    if (y == 0) return 1;
    if (x == 0) return 0;
    if (x < 0) {
        double t = trunc_(y);
        if (t != y) return 0.0 / 0.0;
        double r = exp(y * log(-x));
        return ((long)t & 1) ? -r : r;
    }
    return exp(y * log(x));
}
double hypot(double x, double y) { return sqrt(x * x + y * y); }
float sinf(float x) { return (float)sin(x); }
float cosf(float x) { return (float)cos(x); }
float atan2f(float y, float x) { return (float)atan2(y, x); }
float expf(float x) { return (float)exp(x); }
