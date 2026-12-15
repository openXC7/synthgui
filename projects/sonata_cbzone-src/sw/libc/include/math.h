#pragma once
#define M_PI 3.14159265358979323846
#define M_PI_2 1.57079632679489661923
#define HUGE_VAL __builtin_huge_val()
double sin(double);
double cos(double);
double tan(double);
double atan(double);
double atan2(double, double);
double asin(double);
double acos(double);
double exp(double);
double log(double);
double pow(double, double);
double fmod(double, double);
double floor(double);
double ceil(double);
double hypot(double, double);
float sinf(float);
float cosf(float);
float atan2f(float, float);
float expf(float);
/* single instructions on legend64 (RV64GC): */
#define sqrt(x) __builtin_sqrt(x)
#define sqrtf(x) __builtin_sqrtf(x)
#define fabs(x) __builtin_fabs(x)
#define fabsf(x) __builtin_fabsf(x)
