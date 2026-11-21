#define _GNU_SOURCE
#include "debug_info.h"
#include <elfutils/libdw.h>
#include <gelf.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>

typedef struct { const char *name; uint64_t address, size, limit; bool function, code; } Symbol;
typedef struct { const char *file; int line; uint64_t start, end; } Line;
static Symbol *symbols;
static size_t symbol_count;
static Line *lines;
static size_t line_count;
/* Names and source paths borrow storage from these handles until info_clear. */
static Elf *image_elf;
static Dwarf *image_dwarf;
static int image_fd = -1;

static void *grow(void *array, size_t count, size_t size) {
    void *result = reallocarray(array, count, size);
    if (!result) { perror("debug metadata allocation"); exit(1); }
    return result;
}

void info_clear(void) {
    free(symbols); free(lines);
    symbols = NULL; lines = NULL; symbol_count = line_count = 0;
    if (image_dwarf) dwarf_end(image_dwarf);
    if (image_elf) elf_end(image_elf);
    if (image_fd >= 0) close(image_fd);
    image_dwarf = NULL; image_elf = NULL; image_fd = -1;
}

/* Match the executable's mapping by inode/device, not by a shell command or
   an unescaped pathname. The first PT_LOAD supplies its preferred base. */
static bool load_bias(pid_t pid, Elf *elf, const GElf_Ehdr *header, uint64_t *bias) {
    *bias = 0;
    if (header->e_type != ET_DYN) return true;
    size_t count;
    if (elf_getphdrnum(elf, &count) < 0) return false;
    uint64_t preferred = UINT64_MAX;
    for (size_t i = 0; i < count; ++i) {
        GElf_Phdr ph;
        if (gelf_getphdr(elf, (int)i, &ph) && ph.p_type == PT_LOAD && ph.p_offset == 0)
            preferred = ph.p_vaddr;
    }
    if (preferred == UINT64_MAX) return false;
    char path[64];
    snprintf(path, sizeof(path), "/proc/%ld/maps", (long)pid);
    FILE *maps = fopen(path, "r");
    if (!maps) return false;
    snprintf(path, sizeof(path), "/proc/%ld/exe", (long)pid);
    struct stat stat_;
    if (stat(path, &stat_) < 0) { fclose(maps); return false; }
    char *row = NULL; size_t capacity = 0; bool found = false;
    while (getline(&row, &capacity, maps) >= 0) {
        unsigned long long start, offset, inode;
        unsigned int major_, minor_;
        if (sscanf(row, "%llx-%*x %*s %llx %x:%x %llu", &start, &offset,
                   &major_, &minor_, &inode) == 5 && offset == 0 &&
            inode == (unsigned long long)stat_.st_ino &&
            major_ == major(stat_.st_dev) && minor_ == minor(stat_.st_dev)) {
            *bias = start - preferred; found = true; break;
        }
    }
    free(row); fclose(maps); return found;
}

void info_load(pid_t pid) {
    info_clear();
    char path[64]; snprintf(path, sizeof(path), "/proc/%ld/exe", (long)pid);
    if (elf_version(EV_CURRENT) == EV_NONE) return;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return;
    Elf *elf = elf_begin(fd, ELF_C_READ, NULL);
    GElf_Ehdr header; uint64_t bias;
    if (!elf || !gelf_getehdr(elf, &header) || !load_bias(pid, elf, &header, &bias)) {
        if (elf) elf_end(elf);
        close(fd); return;
    }
    image_elf = elf; image_fd = fd;
    Elf_Scn *section = NULL;
    while ((section = elf_nextscn(elf, section))) {
        GElf_Shdr sh;
        if (!gelf_getshdr(section, &sh) || !sh.sh_entsize ||
            (sh.sh_type != SHT_SYMTAB && sh.sh_type != SHT_DYNSYM)) continue;
        Elf_Data *data = elf_getdata(section, NULL);
        if (!data) continue;
        for (size_t i = 0; i < sh.sh_size / sh.sh_entsize; ++i) {
            GElf_Sym symbol;
            if (!gelf_getsym(data, (int)i, &symbol) || symbol.st_shndx == SHN_UNDEF) continue;
            unsigned int type = GELF_ST_TYPE(symbol.st_info);
            if (type != STT_FUNC && type != STT_OBJECT && type != STT_NOTYPE) continue;
            const char *name = elf_strptr(elf, sh.sh_link, symbol.st_name);
            if (!name || !*name) continue;
            symbols = grow(symbols, symbol_count + 1, sizeof(*symbols));
            Elf_Scn *owner = elf_getscn(elf, symbol.st_shndx);
            GElf_Shdr owner_header;
            bool code = owner && gelf_getshdr(owner, &owner_header) && (owner_header.sh_flags & SHF_EXECINSTR);
            uint64_t address = symbol.st_value + (symbol.st_shndx == SHN_ABS ? 0 : bias);
            Symbol *saved = &symbols[symbol_count];
            saved->address = address;
            saved->size = symbol.st_size;
            saved->limit = code ? owner_header.sh_addr + owner_header.sh_size + bias : 0;
            saved->function = type == STT_FUNC;
            saved->code = code;
            saved->name = name;
            ++symbol_count;
        }
    }
    Dwarf *dwarf = dwarf_begin_elf(elf, DWARF_C_READ, NULL);
    image_dwarf = dwarf;
    if (dwarf) {
        Dwarf_Off offset = 0, next; size_t header_size;
        while (dwarf_nextcu(dwarf, offset, &next, &header_size, NULL, NULL, NULL) == 0) {
            Dwarf_Die cu; Dwarf_Lines *rows; size_t count;
            if (dwarf_offdie(dwarf, offset + header_size, &cu) &&
                dwarf_getsrclines(&cu, &rows, &count) == 0) {
                for (size_t i = 0; i + 1 < count; ++i) {
                    Dwarf_Line *row = dwarf_onesrcline(rows, i);
                    Dwarf_Line *following = dwarf_onesrcline(rows, i + 1);
                    Dwarf_Addr start, end; int number; bool ended;
                    if (!row || !following || dwarf_lineaddr(row, &start) ||
                        dwarf_lineaddr(following, &end) || dwarf_lineno(row, &number) ||
                        dwarf_lineendsequence(row, &ended) || ended || end <= start || number <= 0) continue;
                    const char *file = dwarf_linesrc(row, NULL, NULL);
                    if (!file) continue;
                    lines = grow(lines, line_count + 1, sizeof(*lines));
                    Line *saved = &lines[line_count];
                    saved->line = number;
                    saved->start = start + bias;
                    saved->end = end + bias;
                    saved->file = file;
                    ++line_count;
                }
            }
            offset = next;
        }
    }
}

bool info_source(uint64_t address, Source *source) {
    for (size_t i = 0; i < line_count; ++i)
        if (lines[i].start <= address && address < lines[i].end) {
            *source = (Source){lines[i].file, lines[i].line}; return true;
        }
    return false;
}

bool info_address(const char *spec, uint64_t *address) {
    bool found = false;
    for (size_t i = 0; i < symbol_count; ++i)
        if (!strcmp(spec, symbols[i].name)) {
            if (found && *address != symbols[i].address) return false;
            *address = symbols[i].address; found = true;
        }
    if (found) return true;
    const char *colon = strrchr(spec, ':');
    if (!colon || colon == spec) return false;
    char *end; long number = strtol(colon + 1, &end, 10);
    if (end == colon + 1 || *end || number <= 0) return false;
    size_t length = (size_t)(colon - spec);
    const char *matched = NULL;
    for (size_t i = 0; i < line_count; ++i) {
        const char *file = lines[i].file;
        const char *base = strrchr(file, '/'); base = base ? base + 1 : file;
        bool match = (strlen(file) == length && !strncmp(file, spec, length)) ||
                     (strlen(base) == length && !strncmp(base, spec, length));
        if (match && lines[i].line == number) {
            if (matched && strcmp(matched, file)) return false;
            matched = file;
            if (!found || lines[i].start < *address) *address = lines[i].start;
            found = true;
        }
    }
    return found;
}

static Symbol *symbol_at(uint64_t address) {
    Symbol *best = NULL;
    for (size_t i = 0; i < symbol_count; ++i) {
        Symbol *s = &symbols[i];
        if (s->code && s->address <= address && address < s->limit && (s->function || !s->size) &&
            (!s->size || address - s->address < s->size) &&
            (!best || (s->function && !best->function) ||
             (s->function == best->function && s->address > best->address))) best = s;
    }
    /* A zero-sized assembly symbol is useful only up to the next symbol. */
    return best;
}

bool info_function_start(uint64_t address) {
    Symbol *s = symbol_at(address);
    return s && s->function && s->address == address;
}

void info_describe(uint64_t address) {
    Symbol *symbol = symbol_at(address);
    Source source;
    fprintf(stderr, "0x%llx", (unsigned long long)address);
    if (symbol) fprintf(stderr, " <%s+0x%llx>", symbol->name,
                        (unsigned long long)(address - symbol->address));
    if (info_source(address, &source)) fprintf(stderr, " %s:%d", source.file, source.line);
}
