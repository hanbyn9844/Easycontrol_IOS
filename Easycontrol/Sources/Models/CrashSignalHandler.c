#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

static char g_crash_log_path[1024] = {0};

static void write_str(int fd, const char *s) {
    if (s) {
        size_t len = strlen(s);
        if (len > 0) {
            (void)write(fd, s, len);
        }
    }
}

static void write_int(int fd, int val) {
    char buf[32];
    int i = 0;
    unsigned int v = (val < 0) ? (unsigned int)(-val) : (unsigned int)val;
    if (val < 0) {
        write_str(fd, "-");
    }
    if (v == 0) {
        write_str(fd, "0");
        return;
    }
    while (v > 0 && i < 30) {
        buf[i++] = (char)('0' + (v % 10));
        v /= 10;
    }
    while (i > 0) {
        char ch = buf[--i];
        (void)write(fd, &ch, 1);
    }
}

static void easycontrol_signal_handler(int sig, siginfo_t *info, void *context) {
    (void)context;
    if (g_crash_log_path[0] != '\0') {
        int fd = open(g_crash_log_path, O_CREAT | O_WRONLY | O_APPEND, 0644);
        if (fd >= 0) {
            write_str(fd, "\n[CRASH_SIGNAL] sig=");
            write_int(fd, sig);
            write_str(fd, " code=");
            write_int(fd, info ? info->si_code : 0);
            write_str(fd, "\n");
            void *frames[64];
            int count = backtrace(frames, 64);
            if (count > 0) {
                backtrace_symbols_fd(frames, count, fd);
            }
            write_str(fd, "[CRASH_SIGNAL_END]\n");
            close(fd);
        }
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

void installEasycontrolCrashHandler(const char *logPath) {
    if (!logPath) return;
    size_t len = strlen(logPath);
    if (len >= sizeof(g_crash_log_path)) return;
    memcpy(g_crash_log_path, logPath, len + 1);

    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = easycontrol_signal_handler;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = SA_SIGINFO | SA_RESETHAND;

    int sigs[] = {SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE};
    for (int i = 0; i < 6; i++) {
        sigaction(sigs[i], &sa, NULL);
    }
}
