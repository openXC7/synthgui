#pragma once
#include <sys/types.h>
struct passwd { char *pw_name; char *pw_dir; uid_t pw_uid; };
struct passwd *getpwuid(uid_t);
