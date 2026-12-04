#include "../vs_platform.h"
int vs_ioctl(int fd, unsigned long req, ...);
#define ioctl vs_ioctl
