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
#include <stdint.h>
#include <stddef.h>
#include <capstone/capstone.h>
#include "debug_info.h"

/* This owns a launched tracee, never an attached user process. */
static pid_t child = -1;
static bool alive;
static int pending_signal;
static csh decoder;
static uint64_t entry_pc;
typedef struct {
    uint64_t address;
    unsigned char original;
    bool used, installed, user, temporary;
    unsigned int id;
} Breakpoint;
static Breakpoint breakpoints[128];
static unsigned int next_id = 1;
static int hit_breakpoint = -1;
typedef enum { EVENT_STEP, EVENT_BREAK, EVENT_SIGNAL, EVENT_EXEC, EVENT_EXIT } Event;


static pid_t wait_child(int *status) {
    pid_t result;
    do {
        result = waitpid(child, status, 0);
    } while (result < 0 && errno == EINTR);
    return result;
}

static void cleanup(void) {
    info_clear();
    if (decoder) cs_close(&decoder);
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

static struct user_regs_struct registers(void) {
    struct user_regs_struct result;
    if (ptrace(PTRACE_GETREGS, child, NULL, &result) < 0) fail("PTRACE_GETREGS");
    return result;
}

static unsigned long long pc(void) { return registers().rip; }

/* Read aligned words so a valid byte at a page boundary can be inspected. */
static bool read_byte(uint64_t address, unsigned char *byte) {
    uint64_t base = address & ~(uint64_t)(sizeof(long) - 1);
    errno = 0;
    unsigned long word = (unsigned long)ptrace(PTRACE_PEEKDATA, child, (void *)base, NULL);
    if (errno) return false;
    *byte = (unsigned char)(word >> (8 * (address - base)));
    return true;
}

static bool read_word(uint64_t address, uint64_t *value) {
    if (address > UINT64_MAX - 7) return false;
    *value = 0;
    for (unsigned int i = 0; i < 8; ++i) {
        unsigned char byte;
        if (!read_byte(address + i, &byte)) return false;
        *value |= (uint64_t)byte << (i * 8);
    }
    return true;
}

static bool write_byte(uint64_t address, unsigned char byte) {
    uint64_t base = address & ~(uint64_t)(sizeof(long) - 1);
    errno = 0;
    unsigned long word = (unsigned long)ptrace(PTRACE_PEEKTEXT, child, (void *)base, NULL);
    if (errno) return false;
    unsigned int shift = (unsigned int)(8 * (address - base));
    word = (word & ~(0xffUL << shift)) | ((unsigned long)byte << shift);
    return ptrace(PTRACE_POKETEXT, child, (void *)base, (void *)word) == 0;
}

static bool patch(int index, bool install) {
    Breakpoint *bp = &breakpoints[index];
    if (bp->installed == install) return true;
    if (!write_byte(bp->address, install ? 0xcc : bp->original)) return false;
    bp->installed = install;
    return true;
}

static int add_breakpoint(uint64_t address, bool user) {
    int free_slot = -1;
    for (int i = 0; i < 128; ++i) {
        Breakpoint *bp = &breakpoints[i];
        if (!bp->used) { if (free_slot < 0) free_slot = i; continue; }
        if (bp->address == address) {
            if (user && !bp->user) { bp->user = true; bp->id = next_id++; }
            if (!user) bp->temporary = true;
            return i;
        }
    }
    if (free_slot < 0) { fputs("error: breakpoint limit reached\n", stderr); return -1; }
    unsigned char original;
    if (!read_byte(address, &original) || original == 0xcc) {
        fputs("error: cannot set breakpoint at unreadable memory or an existing int3\n", stderr);
        return -1;
    }
    breakpoints[free_slot] = (Breakpoint){.address = address, .original = original,
        .used = true, .user = user, .temporary = !user, .id = user ? next_id++ : 0};
    if (!patch(free_slot, true)) {
        breakpoints[free_slot].used = false;
        fputs("error: cannot write breakpoint\n", stderr); return -1;
    }
    return free_slot;
}

static void remove_temporary(int index) {
    Breakpoint *bp = &breakpoints[index];
    if (!bp->used) return; /* exec discarded the old address space */
    bp->temporary = false;
    if (!bp->user) {
        if (alive && !patch(index, false)) fail("restore temporary breakpoint");
        bp->used = false;
        if (hit_breakpoint == index) hit_breakpoint = -1;
    }
}

static cs_insn *instruction(uint64_t address) {
    unsigned char bytes[15]; size_t count = 0;
    while (count < sizeof(bytes) && read_byte(address + count, &bytes[count])) {
        for (int i = 0; i < 128; ++i)
            if (breakpoints[i].used && breakpoints[i].address == address + count)
                bytes[count] = breakpoints[i].original;
        ++count;
    }
    cs_insn *result = NULL;
    if (!cs_disasm(decoder, bytes, count, address, 1, &result)) return NULL;
    return result;
}

static void stopped(const char *reason) {
    fprintf(stderr, "stopped %s pc=0x%llx\n", reason, pc());
}

/* Return true only for a completed single step. Program SIGTRAPs are not
   swallowed: their siginfo differs from the kernel's TRAP_TRACE notification. */
static Event resume_raw(bool single_step, bool report) {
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
        hit_breakpoint = -1;
        return EVENT_EXIT;
    }
    if (WIFSIGNALED(status)) {
        alive = false;
        fprintf(stderr, "terminated signal=%d\n", WTERMSIG(status));
        hit_breakpoint = -1;
        return EVENT_EXIT;
    }
    if (!WIFSTOPPED(status)) {
        fprintf(stderr, "unexpected wait status\n");
        exit(1);
    }
    if ((unsigned int)status >> 16 == PTRACE_EVENT_EXEC) {
        memset(breakpoints, 0, sizeof(breakpoints));
        hit_breakpoint = -1;
        entry_pc = pc();
        info_load(child);
        stopped("exec");
        return EVENT_EXEC;
    }
    int signal = WSTOPSIG(status);
    siginfo_t info;
    if (ptrace(PTRACE_GETSIGINFO, child, NULL, &info) < 0)
        fail("PTRACE_GETSIGINFO");
    if (signal == SIGTRAP && (info.si_code == SI_KERNEL || info.si_code == TRAP_BRKPT)) {
        struct user_regs_struct regs = registers();
        for (int i = 0; i < 128; ++i) {
            Breakpoint *bp = &breakpoints[i];
            if (bp->used && bp->installed && regs.rip - 1 == bp->address) {
                if (!patch(i, false)) fail("restore breakpoint");
                regs.rip = bp->address;
                if (ptrace(PTRACE_SETREGS, child, NULL, &regs) < 0) fail("rewind breakpoint");
                hit_breakpoint = i;
                if (bp->user) {
                    fprintf(stderr, "stopped breakpoint %u pc=0x%llx\n", bp->id, regs.rip);
                    info_describe(regs.rip); fputc('\n', stderr);
                }
                return EVENT_BREAK;
            }
        }
    }
    /* Linux x86 user_single_step_report uses TRAP_BRKPT after a syscall;
       ordinary debug-register steps use TRAP_TRACE. An actual int3 reports
       SI_KERNEL, and kill/raise reports SI_USER/SI_TKILL: preserve those.
       See arch/x86/kernel/ptrace.c:user_single_step_report in Linux. */
    if (single_step && signal == SIGTRAP &&
        (info.si_code == TRAP_TRACE || info.si_code == TRAP_BRKPT)) {
        if (report) stopped("step");
        return EVENT_STEP;
    }
    pending_signal = signal;
    fprintf(stderr, "stopped signal=%d pc=0x%llx\n", signal, pc());
    return EVENT_SIGNAL;
}

/* A stopped breakpoint is temporarily restored. Execute its real instruction
   exactly once before reinstalling the trap, including on continue. */
static Event resume(bool single_step, bool report) {
    int previous = hit_breakpoint;
    if (previous >= 0) {
        hit_breakpoint = -1;
        Event event = resume_raw(true, single_step && report);
        if (alive && event != EVENT_EXEC && breakpoints[previous].used &&
            !patch(previous, true)) fail("reinsert breakpoint");
        if (single_step || event != EVENT_STEP) return event;
    }
    return resume_raw(single_step, report);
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

static bool number(const char *text, uint64_t *value) {
    if (!text || !*text || *text == '-' || *text == '+') return false;
    errno = 0; char *end;
    unsigned long long parsed = strtoull(text, &end, 0);
    if (errno || end == text || *end) return false;
    *value = parsed; return true;
}

typedef struct { const char *name; size_t offset; } RegisterName;
#define REG(name) {#name, offsetof(struct user_regs_struct, name)}
static const RegisterName register_names[] = {
    REG(rax), REG(rbx), REG(rcx), REG(rdx), REG(rsi), REG(rdi), REG(rbp), REG(rsp),
    REG(r8), REG(r9), REG(r10), REG(r11), REG(r12), REG(r13), REG(r14), REG(r15),
    REG(rip), REG(eflags)
};
#undef REG

static bool value(const char *text, uint64_t *result) {
    if (!text) return false;
    if (*text == '$') {
        struct user_regs_struct regs = registers();
        for (size_t i = 0; i < sizeof(register_names) / sizeof(*register_names); ++i)
            if (!strcmp(text + 1, register_names[i].name)) {
                memcpy(result, (char *)&regs + register_names[i].offset, sizeof(*result));
                return true;
            }
        return false;
    }
    if (*text == '-') {
        errno = 0; char *end;
        long long signed_value = strtoll(text, &end, 0);
        if (!errno && end != text && !*end) { *result = (uint64_t)signed_value; return true; }
        return false;
    }
    return number(text, result) || info_address(text, result);
}

static void print_registers(void) {
    struct user_regs_struct regs = registers();
    for (size_t i = 0; i < sizeof(register_names) / sizeof(*register_names); ++i) {
        uint64_t n;
        memcpy(&n, (char *)&regs + register_names[i].offset, sizeof(n));
        fprintf(stderr, "%s=0x%llx%c", register_names[i].name,
                (unsigned long long)n, (i + 1) % 3 == 0 ? '\n' : ' ');
    }
}

static void print_value(const char *expression) {
    uint64_t n;
    bool indirect = expression && *expression == '*';
    if (!value(expression ? expression + indirect : NULL, &n)) {
        fputs("error: expected a number, $register, symbol address, or *address; named locals are unavailable\n", stderr);
        return;
    }
    if (indirect && !read_word(n, &n)) {
        fputs("error: unreadable memory\n", stderr); return;
    }
    fprintf(stderr, "%s = 0x%llx (%lld)\n", expression,
            (unsigned long long)n, (long long)n);
}

static void print_memory(const char *expression, const char *amount) {
    uint64_t address, count = 1;
    if (!value(expression, &address) || (amount && !number(amount, &count)) ||
        count == 0 || count > 64 || address > UINT64_MAX - count * 8) {
        fputs("error: x ADDRESS [COUNT] requires an address and 1..64 words\n", stderr); return;
    }
    for (uint64_t i = 0; i < count; ++i) {
        uint64_t n;
        if (!read_word(address + i * 8, &n)) { fputs("error: unreadable memory\n", stderr); return; }
        fprintf(stderr, "0x%llx: 0x%016llx\n", (unsigned long long)(address + i * 8),
                (unsigned long long)n);
    }
}

static void frame(unsigned int index, uint64_t address, bool returning) {
    fprintf(stderr, "#%u ", index);
    /* Return PCs belong just after the call; symbolize the calling instruction. */
    info_describe(returning && address ? address - 1 : address);
    fputc('\n', stderr);
}

static void backtrace(void) {
    struct user_regs_struct regs = registers();
    frame(0, regs.rip, false);
    if (regs.rip == entry_pc) return; /* initial stack contains argc, not a caller */
    uint64_t base = regs.rbp, ret;
    unsigned int depth = 1;
    cs_insn *insn = instruction(regs.rip);
    /* At a function entry or after leave, RBP still belongs to the caller.
       Also handle the stop between push rbp and mov rbp,rsp. */
    bool entry = info_function_start(regs.rip);
    bool returning = insn && cs_insn_group(decoder, insn, CS_GRP_RET);
    bool establish = insn && !strcmp(insn->mnemonic, "mov") && !strcmp(insn->op_str, "rbp, rsp");
    bool pushed = insn && !strcmp(insn->mnemonic, "push") && !strcmp(insn->op_str, "rbp");
    if (insn) cs_free(insn, 1);
    if (entry || returning || establish || pushed) {
        if (read_word(regs.rsp + (establish ? 8 : 0), &ret) && ret)
            frame(depth++, ret, true);
        else { fputs("backtrace stopped: no readable caller return address\n", stderr); return; }
    }
    while (base && depth < 64) {
        uint64_t previous;
        if (base % 8 || base > UINT64_MAX - 8 || !read_word(base, &previous) ||
            !read_word(base + 8, &ret)) {
            fputs("backtrace stopped: unreadable frame (frame pointers required)\n", stderr); return;
        }
        if (!ret) return;
        frame(depth++, ret, true);
        if (previous && previous <= base) {
            fputs("backtrace stopped: invalid or cyclic frame chain\n", stderr); return;
        }
        base = previous;
    }
    if (depth == 64) fputs("backtrace stopped: 64-frame limit\n", stderr);
}

static Event advance(bool over) {
    cs_insn *insn = instruction(pc());
    bool call = insn && cs_insn_group(decoder, insn, CS_GRP_CALL);
    uint64_t after = insn ? insn->address + insn->size : 0;
    if (insn) cs_free(insn, 1);
    if (!over || !call) return resume(true, false);
    uint64_t stack = registers().rsp;
    int temp = add_breakpoint(after, false);
    if (temp < 0) return EVENT_SIGNAL; /* diagnostic already printed */
    Event event;
    for (;;) {
        event = resume(false, false);
        if (event != EVENT_BREAK || hit_breakpoint != temp || breakpoints[temp].user) break;
        if (registers().rsp == stack) { event = EVENT_STEP; break; }
        /* A recursive invocation can visit this return address first. */
    }
    remove_temporary(temp);
    return event;
}

static void source_step(bool over) {
    uint64_t start = pc();
    Source origin, current;
    bool has_source = info_source(start, &origin);
    for (unsigned int i = 0; i < 1000000; ++i) {
        Event event = advance(over);
        if (event != EVENT_STEP) return;
        uint64_t now = pc();
        if (!has_source || !info_source(now, &current) ||
            current.line != origin.line || strcmp(current.file, origin.file) || now <= start) {
            stopped(over ? "next" : "source-step");
            info_describe(now); fputc('\n', stderr); return;
        }
    }
    fputs("stopped: source-step instruction limit reached\n", stderr);
}

static void show_breakpoints(void) {
    bool any = false;
    for (int i = 0; i < 128; ++i)
        if (breakpoints[i].used && breakpoints[i].user) {
            fprintf(stderr, "breakpoint %u ", breakpoints[i].id);
            info_describe(breakpoints[i].address); fputc('\n', stderr); any = true;
        }
    if (!any) fputs("no breakpoints\n", stderr);
}

static void delete_breakpoint(const char *argument) {
    uint64_t id;
    if (number(argument, &id))
        for (int i = 0; i < 128; ++i) {
            Breakpoint *bp = &breakpoints[i];
            if (bp->used && bp->user && bp->id == id) {
                if (alive && !patch(i, false)) { fputs("error: cannot restore breakpoint\n", stderr); return; }
                bp->used = bp->user = false;
                if (hit_breakpoint == i) hit_breakpoint = -1;
                fprintf(stderr, "deleted breakpoint %llu\n", (unsigned long long)id); return;
            }
        }
    fputs("error: unknown breakpoint ID\n", stderr);
}

static void help(void) {
    fputs("stepi [N] / si [N]: execute machine instructions\n"
          "step / s: advance to the next available source location (enter calls)\n"
          "next / n: advance source location, stepping over calls\n"
          "break / b LOCATION: breakpoint at *ADDRESS, SYMBOL, or FILE:LINE\n"
          "delete ID: remove a breakpoint; info breakpoints: list breakpoints\n"
          "backtrace / bt: frame-pointer backtrace\n"
          "print / p VALUE: number, $register, symbol address, or *address\n"
          "x ADDRESS [COUNT]: read 1..64 eight-byte words\n"
          "registers / info registers: show general-purpose registers\n"
          "continue / c: resume; pc: show next address; quit / q: kill target and exit\n", stderr);
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: lo-debug EXECUTABLE [ARG ...]\n");
        return 2;
    }
    if (atexit(cleanup) != 0)
        return 1;
    if (cs_open(CS_ARCH_X86, CS_MODE_64, &decoder) != CS_ERR_OK) return 1;
    cs_option(decoder, CS_OPT_DETAIL, CS_OPT_ON);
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
    entry_pc = pc();
    info_load(child);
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
        char *second = strtok_r(NULL, " \t\r\n", &save);
        char *extra = strtok_r(NULL, " \t\r\n", &save);
        bool step = !strcmp(command, "stepi") || !strcmp(command, "si");
        bool step_source = !strcmp(command, "step") || !strcmp(command, "s");
        bool next = !strcmp(command, "next") || !strcmp(command, "n");
        bool break_ = !strcmp(command, "break") || !strcmp(command, "b") || !strcmp(command, "breakpoint");
        bool print = !strcmp(command, "print") || !strcmp(command, "p");
        bool memory = !strcmp(command, "x");
        bool info = !strcmp(command, "info");
        bool delete_ = !strcmp(command, "delete");
        bool takes_argument = step || break_ || print || memory || info || delete_;
        if (extra || (second && !memory) || (argument && !takes_argument) ||
            (!argument && takes_argument && !step)) {
            fputs("error: unexpected or missing arguments\n", stderr); continue;
        }
        if (!strcmp(command, "quit") || !strcmp(command, "q")) break;
        if (!strcmp(command, "help")) { help(); continue; }
        if (info && !strcmp(argument, "breakpoints")) { show_breakpoints(); continue; }
        if (delete_) { delete_breakpoint(argument); continue; }
        bool regs = !strcmp(command, "registers") || (info && !strcmp(argument, "registers"));
        bool bt = !strcmp(command, "bt") || !strcmp(command, "backtrace");
        if (!step && !step_source && !next && !break_ && !print && !memory && !regs && !bt &&
            strcmp(command, "continue") && strcmp(command, "c") && strcmp(command, "pc")) {
            fputs("error: unknown command; use help\n", stderr); continue;
        }
        unsigned long count;
        if (step && !count_argument(argument, &count)) {
            fputs("error: step count must be between 1 and 1000000\n", stderr); continue;
        }
        if (!alive) { fputs("error: process has exited\n", stderr); continue; }
        if (step) {
            for (unsigned long i = 0; i < count; ++i)
                if (resume(true, true) != EVENT_STEP) break;
        } else if (step_source || next) source_step(next);
        else if (bt) backtrace();
        else if (regs) print_registers();
        else if (print) print_value(argument);
        else if (memory) print_memory(argument, second);
        else if (break_) {
            uint64_t address;
            if (!value(*argument == '*' ? argument + 1 : argument, &address))
                fputs("error: unknown or ambiguous breakpoint location\n", stderr);
            else {
                int i = add_breakpoint(address, true);
                if (i >= 0) {
                    fprintf(stderr, "breakpoint %u ", breakpoints[i].id);
                    info_describe(address); fputc('\n', stderr);
                }
            }
        } else if (!strcmp(command, "pc")) fprintf(stderr, "pc=0x%llx\n", pc());
        else resume(false, false);
    }
    free(line);
    return 0;
}
