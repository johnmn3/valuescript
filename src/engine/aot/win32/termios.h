/* win32/termios.h — the terminal host's raw mode (vs-term.h). Windows' console is not a termios device: tcgetattr
 * answers -1 (ENOTTY), so the terminal host stays cooked; the console-mode port is inventory #21. */
#include "vs_platform.h"
#ifndef VS_WIN32_TERMIOS_H
#define VS_WIN32_TERMIOS_H
typedef unsigned int tcflag_t;
typedef unsigned char cc_t;
typedef unsigned int speed_t;
#define NCCS 32
struct termios { tcflag_t c_iflag, c_oflag, c_cflag, c_lflag; cc_t c_cc[NCCS]; };
struct winsize { unsigned short ws_row, ws_col, ws_xpixel, ws_ypixel; };
#define TCSANOW 0
#define TCSADRAIN 1
#define TCSAFLUSH 2
#define ECHO 0x8
#define ONLCR 0x4
#define OCRNL 0x8
#define ECHONL 0x40
#define PARMRK 0x8
#define INLCR 0x40
#define IGNCR 0x80
#define IGNBRK 0x1
#define CSIZE 0x30
#define PARENB 0x100
#define ICANON 0x2
#define ISIG 0x1
#define IEXTEN 0x8000
#define IXON 0x400
#define ICRNL 0x100
#define BRKINT 0x2
#define INPCK 0x10
#define ISTRIP 0x20
#define OPOST 0x1
#define CS8 0x30
#define VMIN 6
#define VTIME 5
#define TIOCGWINSZ 0x5413
static inline int tcgetattr(int fd, struct termios *t) { (void) fd; (void) t; errno = ENOTTY; return -1; }
static inline int tcsetattr(int fd, int a, const struct termios *t) { (void) fd; (void) a; (void) t; errno = ENOTTY; return -1; }
static inline void cfmakeraw(struct termios *t) { (void) t; }
int vs_ioctl(int fd, unsigned long req, ...);
#define ioctl vs_ioctl
#endif
