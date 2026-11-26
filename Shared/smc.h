#ifndef SMC_H
#define SMC_H
#include <stdint.h>
#include <stdbool.h>
// SMC bağlantısını açar. Başarılıysa true.
bool smc_open(void);
void smc_close(void);
// Anahtarı okur; buf'a en fazla 32 bayt yazar, boyutu döndürür (<0 hata).
int smc_read(const char *key, uint8_t *buf);
// Anahtara yazar (root gerekir). 0 = başarılı.
int smc_write(const char *key, const uint8_t *buf, uint32_t size);
// Sistemin gerçek SleepDisabled ayarı (pmset -g): 1/0, okunamazsa -1.
int pm_sleep_disabled(void);
// macOS yerel şarj sınırı (pmset -g battlimit, manualChargeLimit): yüzde, yoksa 0, okunamazsa -1.
int pm_manual_charge_limit(void);
#endif
