#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <CoreAudio/CoreAudio.h>
#include <sys/sysctl.h>
#include <sys/stat.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <net/if.h>
#include <ifaddrs.h>
#include <string.h>
#include <stdint.h>

// ============================================================================
// 原生传感器采集（与 AppleMonitorCenter / valkyrie-hud-macos 同源）
//
// AppleMonitorCenter 的 Helper 通过 XPC 提供 SMC 读写，但带有代码签名绑定，
// 外部进程实测无法连接（"Couldn't communicate with a helper application"），
// 且它不对外导出数据文件。因此这里直接读同一批数据源：AppleSMC、
// IOAccelerator PerformanceStatistics、getifaddrs、statfs、CoreAudio。
// 上层另有一个本地 JSON 桥接（vk03-panel 的接口逻辑），二者可叠加。
// ============================================================================

typedef struct { char major, minor, build, reserved[1]; uint16_t release; } SMCVers;
typedef struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } SMCPLimit;
typedef struct { uint32_t dataSize, dataType; char dataAttributes; } SMCKeyInfo;
typedef struct {
    uint32_t key;
    SMCVers vers;
    SMCPLimit pLimit;
    SMCKeyInfo keyInfo;
    char result, status, data8;
    uint32_t data32;
    uint8_t bytes[32];
} SMCKeyData;

static io_connect_t gSMC = 0;
static uint64_t gPrevIn = 0, gPrevOut = 0;
static double gPrevNetTime = 0;

int vk_sensors_init(void) {
    io_service_t svc = IOServiceGetMatchingService(
        kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!svc) return -1;
    IOReturn r = IOServiceOpen(svc, mach_task_self(), 0, &gSMC);
    IOObjectRelease(svc);
    return r == kIOReturnSuccess ? 0 : (int)r;
}

static uint32_t smc_key(const char *s) {
    return ((uint32_t)(uint8_t)s[0] << 24) | ((uint32_t)(uint8_t)s[1] << 16)
         | ((uint32_t)(uint8_t)s[2] << 8)  | (uint32_t)(uint8_t)s[3];
}

/// 读一个 SMC 键并解码常见类型（sp78 / flt / fpe2 / ui16 / ui8）。失败返回 -1。
double vk_smc_read(const char *key) {
    if (!gSMC || !key || strlen(key) < 4) return -1;
    SMCKeyData in, out;
    memset(&in, 0, sizeof(in)); memset(&out, 0, sizeof(out));
    size_t outSize = sizeof(out);
    in.key = smc_key(key);
    in.data8 = 9;                       // kSMCGetKeyInfo
    if (IOConnectCallStructMethod(gSMC, 2, &in, sizeof(in), &out, &outSize)
        != kIOReturnSuccess) return -1;
    uint32_t dsize = out.keyInfo.dataSize, dtype = out.keyInfo.dataType;
    if (dsize == 0 || dsize > 32) return -1;

    memset(&in, 0, sizeof(in)); memset(&out, 0, sizeof(out));
    in.key = smc_key(key);
    in.keyInfo.dataSize = dsize;
    in.data8 = 5;                       // kSMCReadKey
    outSize = sizeof(out);
    if (IOConnectCallStructMethod(gSMC, 2, &in, sizeof(in), &out, &outSize)
        != kIOReturnSuccess) return -1;

    char ts[5] = {(char)(dtype >> 24), (char)(dtype >> 16),
                  (char)(dtype >> 8), (char)dtype, 0};
    if (!strcmp(ts, "sp78") && dsize == 2) {
        return (int16_t)((out.bytes[0] << 8) | out.bytes[1]) / 256.0;
    }
    if (!strcmp(ts, "flt ") && dsize == 4) {
        float f = 0; memcpy(&f, out.bytes, 4); return (double)f;
    }
    if (!strcmp(ts, "fpe2") && dsize == 2) {
        return (double)(((out.bytes[0] << 8) | out.bytes[1]) >> 2);
    }
    if (!strcmp(ts, "ui16") && dsize == 2) {
        return (double)((out.bytes[0] << 8) | out.bytes[1]);
    }
    if (!strcmp(ts, "ui8 ") && dsize == 1) {
        return (double)out.bytes[0];
    }
    return -1;
}

double vk_smc_temp(const char *key) {
    double v = vk_smc_read(key);
    return (v > 5.0 && v < 120.0) ? v : -1;
}

double vk_smc_fan(const char *key) {
    double v = vk_smc_read(key);
    return (v > 50.0 && v < 20000.0) ? v : -1;
}

/// 遍历常用键找第一个合理温度。
double vk_cpu_temp_any(void) {
    static const char *keys[] = {"TC0P","TC0D","TC0E","TC0F","TC0C","Tp09","Tp01","Tp05",NULL};
    for (int i = 0; keys[i]; i++) {
        double v = vk_smc_temp(keys[i]);
        if (v > 0) return v;
    }
    return -1;
}

double vk_gpu_temp_any(void) {
    static const char *keys[] = {"TG0P","TG0D","TG0T","Tg05","Tg0f",NULL};
    for (int i = 0; keys[i]; i++) {
        double v = vk_smc_temp(keys[i]);
        if (v > 0) return v;
    }
    return -1;
}

double vk_fan_any(void) {
    static const char *keys[] = {"F0Ac","F1Ac","F2Ac","F3Ac",NULL};
    for (int i = 0; keys[i]; i++) {
        double v = vk_smc_fan(keys[i]);
        if (v > 0) return v;
    }
    // Hackintosh SMCSuperIO fallback
    io_iterator_t it = 0;
    if (IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane,
                                 kIORegistryIterateRecursively, &it) == kIOReturnSuccess) {
        io_registry_entry_t entry;
        while ((entry = IOIteratorNext(it))) {
            io_name_t cname;
            if (IOObjectGetClass(entry, cname) == kIOReturnSuccess
                && strcmp(cname, "SMCSuperIO") == 0) {
                CFMutableDictionaryRef props = NULL;
                if (IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0)
                    == kIOReturnSuccess && props) {
                    NSDictionary *dict = (__bridge NSDictionary *)props;
                    NSDictionary *sens = dict[@"Sensors"];
                    NSNumber *n = sens[@"CPUFAN"] ?: sens[@"FANIN0"];
                    if (n && n.intValue > 0) {
                        CFRelease(props); IOObjectRelease(entry); IOObjectRelease(it);
                        return n.doubleValue;
                    }
                    CFRelease(props);
                }
                IOObjectRelease(entry);
                break;
            }
            IOObjectRelease(entry);
        }
        IOObjectRelease(it);
    }
    return -1;
}

/// GPU 名称与显存总量（IOPCIDevice）。
void vk_gpu_info(char *name, int nameLen, double *vramTotalGB) {
    if (name && nameLen > 0) name[0] = 0;
    if (vramTotalGB) *vramTotalGB = -1;
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault,
            IOServiceMatching("IOPCIDevice"), &it) != kIOReturnSuccess) return;
    io_service_t svc;
    while ((svc = IOIteratorNext(it))) {
        CFTypeRef model = IORegistryEntryCreateCFProperty(svc, CFSTR("model"), kCFAllocatorDefault, 0);
        CFTypeRef vram  = IORegistryEntryCreateCFProperty(svc, CFSTR("VRAM,totalMB"), kCFAllocatorDefault, 0);
        if (!vram) vram = IORegistryEntryCreateCFProperty(svc, CFSTR("VRAM,totalsize"), kCFAllocatorDefault, 0);
        if (model && vram) {
            NSString *ms = nil;
            if (CFGetTypeID(model) == CFDataGetTypeID()) {
                NSData *d = (__bridge NSData *)model;
                ms = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
                ms = [ms stringByTrimmingCharactersInSet:
                      [NSCharacterSet characterSetWithCharactersInString:@"\0 \n\r\t"]];
            } else if (CFGetTypeID(model) == CFStringGetTypeID()) {
                ms = (__bridge NSString *)model;
            }
            if (ms.length && name && nameLen > 0) {
                snprintf(name, nameLen, "%s", ms.UTF8String);
            }
            double v = -1;
            if (CFGetTypeID(vram) == CFNumberGetTypeID()) {
                v = [(__bridge NSNumber *)vram doubleValue];
            } else if (CFGetTypeID(vram) == CFDataGetTypeID()) {
                NSData *d = (__bridge NSData *)vram;
                if (d.length >= 4) { uint32_t u = 0; memcpy(&u, d.bytes, 4); v = u; }
            }
            if (vramTotalGB) {
                if (v > 65536) *vramTotalGB = v / (1024.0 * 1024.0 * 1024.0);
                else if (v > 0) *vramTotalGB = v / 1024.0;
            }
            if (model) CFRelease(model);
            if (vram) CFRelease(vram);
            IOObjectRelease(svc);
            break;
        }
        if (model) CFRelease(model);
        if (vram) CFRelease(vram);
        IOObjectRelease(svc);
    }
    IOObjectRelease(it);
}

/// 从 IOAccelerator 的 PerformanceStatistics 读一个数值字段。
double vk_gpu_stat(const char *field) {
    if (!field) return -1;
    NSString *key = [NSString stringWithUTF8String:field];
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"), &it) != kIOReturnSuccess) return -1;
    double result = -1;
    io_service_t svc;
    while ((svc = IOIteratorNext(it))) {
        CFMutableDictionaryRef props = NULL;
        if (IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0)
            == kIOReturnSuccess && props) {
            NSDictionary *dict = (__bridge NSDictionary *)props;
            NSDictionary *perf = dict[@"PerformanceStatistics"];
            if ([perf isKindOfClass:[NSDictionary class]]) {
                NSNumber *n = perf[key];
                if ([n isKindOfClass:[NSNumber class]]) result = n.doubleValue;
            }
            CFRelease(props);
        }
        IOObjectRelease(svc);
        if (result >= 0) break;
    }
    IOObjectRelease(it);
    return result;
}

/// 网络吞吐（bytes/s），基于 getifaddrs 差值。
void vk_net_bps(double *down, double *up) {
    if (down) *down = 0;
    if (up) *up = 0;
    struct ifaddrs *ifap = NULL;
    if (getifaddrs(&ifap) != 0) return;
    uint64_t inB = 0, outB = 0;
    for (struct ifaddrs *ifa = ifap; ifa; ifa = ifa->ifa_next) {
        if (!ifa->ifa_addr || ifa->ifa_addr->sa_family != AF_LINK) continue;
        if (ifa->ifa_flags & IFF_LOOPBACK) continue;
        if (!(ifa->ifa_flags & IFF_UP)) continue;
        if (strncmp(ifa->ifa_name, "en", 2) != 0) continue;
        struct if_data *d = (struct if_data *)ifa->ifa_data;
        if (d) { inB += d->ifi_ibytes; outB += d->ifi_obytes; }
    }
    freeifaddrs(ifap);
    double now = CFAbsoluteTimeGetCurrent();
    if (gPrevNetTime > 0 && now > gPrevNetTime) {
        double dt = now - gPrevNetTime;
        if (inB >= gPrevIn && down)   *down = (double)(inB - gPrevIn) / dt;
        if (outB >= gPrevOut && up)   *up   = (double)(outB - gPrevOut) / dt;
    }
    gPrevIn = inB; gPrevOut = outB; gPrevNetTime = now;
}

/// 系统盘已用比例 0...1。
double vk_disk_used_fraction(void) {
    struct statfs st;
    if (statfs("/", &st) != 0 || st.f_blocks == 0) return -1;
    double used = (double)(st.f_blocks - st.f_bavail) / (double)st.f_blocks;
    return (used >= 0 && used <= 1) ? used : -1;
}

/// 系统输出音量 0...100，失败返回 -1。
double vk_output_volume(void) {
    AudioObjectPropertyAddress devAddr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioDeviceID dev = kAudioObjectUnknown;
    UInt32 size = sizeof(dev);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &devAddr, 0, NULL,
                                   &size, &dev) != noErr) return -1;
    AudioObjectPropertyAddress volAddr = {
        'vmvc',   // kAudioHardwareServiceDeviceProperty_VirtualMainVolume (AudioToolbox)
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    if (!AudioObjectHasProperty(dev, &volAddr)) return -1;
    Float32 vol = 0;
    size = sizeof(vol);
    if (AudioObjectGetPropertyData(dev, &volAddr, 0, NULL, &size, &vol) != noErr) return -1;
    return (double)(vol * 100.0);
}
