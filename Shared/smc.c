#include "smc.h"
#include <IOKit/IOKitLib.h>
#include <string.h>

typedef struct { char major, minor, build, reserved[1]; UInt16 release; } SMCVers;
typedef struct { UInt16 version, length; UInt32 cpuPLimit, gpuPLimit, memPLimit; } SMCPLimit;
typedef struct { UInt32 dataSize, dataType; char dataAttributes; } SMCKeyInfo;
typedef struct {
    UInt32 key; SMCVers vers; SMCPLimit pLimitData; SMCKeyInfo keyInfo;
    char result, status, data8; UInt32 data32; unsigned char bytes[32];
} SMCParam;

enum { kSMCHandleYPCEvent = 2, kSMCReadKey = 5, kSMCWriteKey = 6, kSMCGetKeyInfo = 9 };
static io_connect_t g_conn = 0;

static UInt32 k2u(const char *s) { return ((UInt32)s[0]<<24)|((UInt32)s[1]<<16)|((UInt32)s[2]<<8)|(UInt32)s[3]; }

static int call(SMCParam *in, SMCParam *out) {
    size_t o = sizeof(SMCParam);
    kern_return_t kr = IOConnectCallStructMethod(g_conn, kSMCHandleYPCEvent, in, sizeof(SMCParam), out, &o);
    if (kr != kIOReturnSuccess) return (int)kr;
    return out->result;
}

bool smc_open(void) {
    if (g_conn) return true;
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!s) return false;
    kern_return_t kr = IOServiceOpen(s, mach_task_self(), 0, &g_conn);
    IOObjectRelease(s);
    return kr == kIOReturnSuccess;
}

void smc_close(void) { if (g_conn) { IOServiceClose(g_conn); g_conn = 0; } }

static int key_info(const char *key, SMCKeyInfo *info) {
    SMCParam in = {0}, out = {0};
    in.key = k2u(key); in.data8 = kSMCGetKeyInfo;
    int r = call(&in, &out);
    if (r) return r;
    *info = out.keyInfo;
    return 0;
}

int smc_read(const char *key, uint8_t *buf) {
    if (!smc_open()) return -1;
    SMCKeyInfo info;
    if (key_info(key, &info) || info.dataSize == 0 || info.dataSize > 32) return -2;
    SMCParam in = {0}, out = {0};
    in.key = k2u(key); in.keyInfo.dataSize = info.dataSize; in.data8 = kSMCReadKey;
    if (call(&in, &out)) return -3;
    memcpy(buf, out.bytes, info.dataSize);
    return (int)info.dataSize;
}

int smc_write(const char *key, const uint8_t *buf, uint32_t size) {
    if (!smc_open()) return -1;
    SMCKeyInfo info;
    if (key_info(key, &info)) return -2;
    if (info.dataSize != size) return -4;
    SMCParam in = {0}, out = {0};
    in.key = k2u(key); in.keyInfo.dataSize = size; in.data8 = kSMCWriteKey;
    memcpy(in.bytes, buf, size);
    int r = call(&in, &out);
    return r ? r : 0;
}

#include <stdio.h>
#include <stdlib.h>
int pm_sleep_disabled(void) {
    FILE *fp = popen("/usr/bin/pmset -g", "r");
    if (!fp) return -1;
    char line[512]; int result = -1;
    while (fgets(line, sizeof line, fp)) {
        char *p = strstr(line, "SleepDisabled");
        if (p) { p += strlen("SleepDisabled"); while (*p == ' ' || *p == '\t') p++; result = (*p == '1') ? 1 : 0; break; }
    }
    pclose(fp);
    return result;
}

int pm_manual_charge_limit(void) {
    FILE *fp = popen("/usr/bin/pmset -g battlimit", "r");
    if (!fp) return -1;
    char line[512]; int result = 0, manual = 0;
    while (fgets(line, sizeof line, fp)) {
        if (strstr(line, "chargeSocLimitReason")) manual = strstr(line, "manualChargeLimit") != NULL;
        char *p = strstr(line, "chargeSocLimitSoc");
        if (p && manual) {
            p = strchr(p, '=');
            if (p) { result = atoi(p + 1); break; }
        }
    }
    pclose(fp);
    return result;
}
