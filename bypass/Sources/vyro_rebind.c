// vyro_rebind — минимальный rebinding импортируемых функций в Mach-O образах.
// Нужен, чтобы подменить SecKeyVerifySignature в уже загруженном процессе,
// не прибегая к jailbreak-инъекциям.

#include "vyro_rebind.h"

#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <mach/vm_map.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static int vyro_make_writable(void *address, size_t size) {
    long pageSize = sysconf(_SC_PAGESIZE);
    if (pageSize <= 0) {
        pageSize = 4096;
    }
    uintptr_t start = (uintptr_t)address & ~((uintptr_t)pageSize - 1);
    uintptr_t end = ((uintptr_t)address + size + (uintptr_t)pageSize - 1) & ~((uintptr_t)pageSize - 1);
    kern_return_t kr = vm_protect(mach_task_self(), (vm_address_t)start, (vm_size_t)(end - start), false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    return kr == KERN_SUCCESS;
}

#if __LP64__
typedef struct mach_header_64 vyro_mach_header;
typedef struct segment_command_64 vyro_segment_command;
typedef struct section_64 vyro_section;
#else
typedef struct mach_header vyro_mach_header;
typedef struct segment_command vyro_segment_command;
typedef struct section vyro_section;
#endif

static int vyro_rebind_in_image(const struct mach_header *header, const char *symbol, void *replacement) {
    const vyro_mach_header *mh = (const vyro_mach_header *)header;
    if (mh == NULL || mh->magic != MH_MAGIC_64) {
        return 0;
    }

    intptr_t slide = 0;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        if (_dyld_get_image_header(i) == header) {
            slide = _dyld_get_image_vmaddr_slide(i);
            break;
        }
    }

    const struct symtab_command *symtab = NULL;
    const struct dysymtab_command *dysymtab = NULL;
    const vyro_segment_command *linkedit = NULL;
    const vyro_segment_command *firstSegment = NULL;

    const uint8_t *cursor = (const uint8_t *)mh + sizeof(vyro_mach_header);
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)cursor;
        if (lc->cmd == LC_SYMTAB) {
            symtab = (const struct symtab_command *)lc;
        } else if (lc->cmd == LC_DYSYMTAB) {
            dysymtab = (const struct dysymtab_command *)lc;
        } else if (lc->cmd == LC_SEGMENT_64) {
            const vyro_segment_command *seg = (const vyro_segment_command *)lc;
            if (strcmp(seg->segname, "__LINKEDIT") == 0) {
                linkedit = seg;
            }
            if (firstSegment == NULL) {
                firstSegment = seg;
            }
        }
        cursor += lc->cmdsize;
    }

    if (symtab == NULL || dysymtab == NULL || linkedit == NULL || firstSegment == NULL) {
        return 0;
    }

    const char *strtab = (const char *)((intptr_t)linkedit->vmaddr + slide + symtab->stroff);
    const struct nlist_64 *symbols = (const struct nlist_64 *)((intptr_t)linkedit->vmaddr + slide + symtab->symoff);

    int patched = 0;
    cursor = (const uint8_t *)mh + sizeof(vyro_mach_header);
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)cursor;
        if (lc->cmd == LC_SEGMENT_64) {
            const vyro_segment_command *seg = (const vyro_segment_command *)lc;
            const vyro_section *sections = (const vyro_section *)((const uint8_t *)seg + sizeof(vyro_segment_command));
            for (uint32_t s = 0; s < seg->nsects; s++) {
                const vyro_section *sect = &sections[s];
                uint32_t type = sect->flags & SECTION_TYPE;
                if (type != S_LAZY_SYMBOL_POINTERS && type != S_NON_LAZY_SYMBOL_POINTERS) {
                    continue;
                }
                const uint32_t *indirect = (const uint32_t *)((intptr_t)linkedit->vmaddr + slide + dysymtab->indirectsymoff);
                void **pointers = (void **)((intptr_t)sect->addr + slide);
                size_t count = sect->size / sizeof(void *);
                if (count == 0) {
                    continue;
                }
                if (!vyro_make_writable(pointers, sect->size)) {
                    continue;
                }
                for (size_t p = 0; p < count; p++) {
                    uint32_t symIndex = indirect[sect->reserved1 + p];
                    if ((symIndex & (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) != 0) {
                        continue;
                    }
                    const char *name = strtab + symbols[symIndex].n_un.n_strx;
                    if (name[0] != '_') {
                        continue;
                    }
                    if (strcmp(name + 1, symbol) != 0) {
                        continue;
                    }
                    pointers[p] = replacement;
                    patched += 1;
                }
            }
        }
        cursor += lc->cmdsize;
    }
    return patched;
}

int vyro_rebind_symbol(const char *symbol, void *replacement) {
    int total = 0;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        total += vyro_rebind_in_image(_dyld_get_image_header(i), symbol, replacement);
    }
    return total;
}
