#define _GNU_SOURCE
#if !defined(__linux__) || !defined(__x86_64__)
#error "lo-debug requires Linux x86-64"
#endif
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ptrace.h>
#include <sys/types.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <unistd.h>

/* This owns a launched tracee, never an attached user process. */
static pid_t child = -1;
static bool alive;
static int pending_signal;

static pid_t wait_child(int *status) {
    pid_t result;
    do {
        result = waitpid(child, status, 0);
    } while (result < 0 && errno == EINTR);
    return result;
}

static void cleanup(void) {
    if (alive) {
        int status;
        kill(child, SIGKILL);
        wait_child(&status);
        alive = false;
    }
}

static void fail(const char *operation) {
    perror(operation);
    exit(1); /* atexit cleans up the owned tracee */
}

static unsigned long long pc(void) {
    struct user_regs_struct registers;
    if (ptrace(PTRACE_GETREGS, child, NULL, &registers) < 0)
        fail("PTRACE_GETREGS");
    return registers.rip;
}

static void stopped(const char *reason) {
    fprintf(stderr, "stopped %s pc=0x%llx\n", reason, pc());
}

/* Return true only for a completed single step. Program SIGTRAPs are not
   swallowed: their siginfo differs from the kernel's TRAP_TRACE notification. */
static bool resume(bool single_step) {
    if (ptrace(single_step ? PTRACE_SINGLESTEP : PTRACE_CONT, child, NULL,
               (void *)(long)pending_signal) < 0)
        fail("ptrace resume");
    pending_signal = 0;
    int status;
    if (wait_child(&status) < 0)
        fail("waitpid");
    if (WIFEXITED(status)) {
        alive = false;
        fprintf(stderr, "exited status=%d\n", WEXITSTATUS(status));
        return false;
    }
    if (WIFSIGNALED(status)) {
        alive = false;
        fprintf(stderr, "terminated signal=%d\n", WTERMSIG(status));
        return false;
    }
    if (!WIFSTOPPED(status)) {
        fprintf(stderr, "unexpected wait status\n");
        exit(1);
    }
    if ((unsigned int)status >> 16 == PTRACE_EVENT_EXEC) {
        stopped("exec");
        return false;
    }
    int signal = WSTOPSIG(status);
    siginfo_t info;
    if (ptrace(PTRACE_GETSIGINFO, child, NULL, &info) < 0)
        fail("PTRACE_GETSIGINFO");
    /* Linux x86 user_single_step_report uses TRAP_BRKPT after a syscall;
       ordinary debug-register steps use TRAP_TRACE. An actual int3 reports
       SI_KERNEL, and kill/raise reports SI_USER/SI_TKILL: preserve those.
       See arch/x86/kernel/ptrace.c:user_single_step_report in Linux. */
    if (single_step && signal == SIGTRAP &&
        (info.si_code == TRAP_TRACE || info.si_code == TRAP_BRKPT)) {
        stopped("step");
        return true;
    }
    pending_signal = signal;
    fprintf(stderr, "stopped signal=%d pc=0x%llx\n", signal, pc());
    return false;
}

static bool count_argument(const char *text, unsigned long *count) {
    *count = 1;
    if (!text)
        return true;
    /* Reject signs, zero, overflow, and trailing characters. */
    for (const char *p = text; *p; ++p)
        if (*p < '0' || *p > '9')
            return false;
    errno = 0;
    char *end;
    unsigned long n = strtoul(text, &end, 10);
    if (errno || *end || n == 0 || n > 1000000)
        return false;
    *count = n;
    return true;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: lo-debug EXECUTABLE [ARG ...]\n");
        return 2;
    }
    if (atexit(cleanup) != 0)
        return 1;
    child = fork();
    if (child < 0)
        fail("fork");
    if (child == 0) {
        int input = open("/dev/null", O_RDONLY);
        if (input < 0 || dup2(input, STDIN_FILENO) < 0) {
            perror("target stdin");
            _exit(127);
        }
        if (input != STDIN_FILENO)
            close(input);
        if (ptrace(PTRACE_TRACEME, 0, NULL, NULL) < 0) {
            perror("PTRACE_TRACEME");
            _exit(127);
        }
        execvp(argv[1], &argv[1]);
        perror("execvp");
        _exit(127);
    }
    alive = true;
    int status;
    if (wait_child(&status) < 0)
        fail("initial waitpid");
    if (!WIFSTOPPED(status) || WSTOPSIG(status) != SIGTRAP) {
        if (WIFEXITED(status) || WIFSIGNALED(status))
            alive = false;
        fprintf(stderr, "error: target did not stop at exec\n");
        return 1;
    }
    if (ptrace(PTRACE_SETOPTIONS, child, NULL,
               (void *)(long)(PTRACE_O_EXITKILL | PTRACE_O_TRACEEXEC)) < 0)
        fail("PTRACE_SETOPTIONS");
    stopped("exec");
    char *line = NULL;
    size_t capacity = 0;
    for (;;) {
        if (isatty(STDIN_FILENO)) {
            fputs("(lo-debug) ", stderr);
            fflush(stderr);
        }
        if (getline(&line, &capacity, stdin) < 0)
            break;
        char *save;
        char *command = strtok_r(line, " \t\r\n", &save);
        if (!command)
            continue;
        char *argument = strtok_r(NULL, " \t\r\n", &save);
        char *extra = strtok_r(NULL, " \t\r\n", &save);
        bool step = !strcmp(command, "stepi") || !strcmp(command, "si");
        if (extra || (!step && argument)) {
            fputs("error: unexpected arguments\n", stderr);
            continue;
        }
        if (!strcmp(command, "quit") || !strcmp(command, "q"))
            break;
        if (!strcmp(command, "help")) {
            fputs("stepi [N] / si [N]: execute N instructions (default 1)\n"
                  "continue / c: resume execution\npc: show next instruction address\n"
                  "quit / q: kill the target and exit\n", stderr);
            continue;
        }
        if (!step && strcmp(command, "continue") && strcmp(command, "c") &&
            strcmp(command, "pc")) {
            fputs("error: unknown command; use help\n", stderr);
            continue;
        }
        unsigned long count;
        if (step && !count_argument(argument, &count)) {
            fputs("error: step count must be between 1 and 1000000\n", stderr);
            continue;
        }
        if (!alive) {
            fputs("error: process has exited\n", stderr);
            continue;
        }
        if (step) {
            for (unsigned long i = 0; i < count; ++i)
                if (!resume(true))
                    break;
        } else if (!strcmp(command, "pc")) {
            fprintf(stderr, "pc=0x%llx\n", pc());
        } else {
            resume(false);
        }
    }
    free(line);
    return 0;
}
