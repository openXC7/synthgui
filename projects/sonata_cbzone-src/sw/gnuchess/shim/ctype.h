/* sonata: sw/libc has no <ctype.h>; the engine needs these few (port.cpp defines them) */
#pragma once
#ifdef __cplusplus
extern "C" {
#endif
int isdigit(int); int isalpha(int); int isalnum(int); int isspace(int); int isupper(int); int islower(int);
int tolower(int); int toupper(int);
#ifdef __cplusplus
}
#endif
