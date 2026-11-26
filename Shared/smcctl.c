// Küçük test aracı: smcctl KEY            -> okur
//                   smcctl KEY HEXBYTES   -> yazar (root)
#include "smc.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char **argv) {
    if (argc < 2 || strlen(argv[1]) != 4) { fprintf(stderr, "kullanım: smcctl KEY [hex]\n"); return 2; }
    if (argc == 3) {
        uint8_t b[32]; size_t n = strlen(argv[2]) / 2;
        for (size_t i = 0; i < n && i < 32; i++) { char t[3] = {argv[2][2*i], argv[2][2*i+1], 0}; b[i] = (uint8_t)strtoul(t, 0, 16); }
        int r = smc_write(argv[1], b, (uint32_t)n);
        if (r) { fprintf(stderr, "%s yazılamadı (hata %d / 0x%x)\n", argv[1], r, r); return 1; }
    }
    uint8_t b[32]; int n = smc_read(argv[1], b);
    if (n < 0) { fprintf(stderr, "%s okunamadı (%d)\n", argv[1], n); return 1; }
    printf("%s:", argv[1]); for (int i = 0; i < n; i++) printf(" %02x", b[i]); printf("\n");
    return 0;
}
