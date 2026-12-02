// vkdiag.m — AL125 副屏独立诊断工具
// 目的：把 HID 每条命令的真实返回码、端点属性、bulk 写入策略结果全部打印出来，
// 用于定位「USB 写入不报错但屏幕黑」的问题。
// 编译：clang -fobjc-arc -framework Foundation -framework IOKit -o vkdiag vkdiag.m

#import <Foundation/Foundation.h>
#import <IOKit/hid/IOHIDManager.h>
#import <IOKit/hid/IOHIDDevice.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/IOCFPlugIn.h>
#import <IOKit/usb/IOUSBLib.h>
#include <stdint.h>
#include <string.h>

#define VID 0x345F
#define PID 0x9132
#define W 240
#define H 240
#define PIXLEN (W * H * 2)
#define FRAMELEN (8 + PIXLEN + 8)

static IOHIDDeviceRef gHID = NULL;
static IOUSBInterfaceInterface245 **gIface = NULL;
static IOCFPlugInInterface **gPlug = NULL;
static UInt8 gPipe = 0;

static const char *kr(IOReturn r) {
    switch (r) {
        case kIOReturnSuccess: return "OK";
        case kIOReturnNoDevice: return "NoDevice";
        case kIOReturnNotOpen: return "NotOpen";
        case kIOReturnExclusiveAccess: return "ExclusiveAccess";
        case kIOReturnTimeout: return "Timeout";
        case kIOReturnNotResponding: return "NotResponding";
        case kIOReturnAborted: return "Aborted";
        case kIOReturnUnderrun: return "Underrun";
        case kIOReturnOverrun: return "Overrun";
        case kIOReturnError: return "Error";
        case kIOUSBPipeStalled: return "PipeStalled";
        default: return "Other";
    }
}

// MARK: - HID

static BOOL openHID(void) {
    IOHIDManagerRef mgr = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
    NSDictionary *match = @{
        @kIOHIDVendorIDKey: @(VID),
        @kIOHIDProductIDKey: @(PID),
    };
    IOHIDManagerSetDeviceMatching(mgr, (__bridge CFDictionaryRef)match);
    IOReturn r = IOHIDManagerOpen(mgr, kIOHIDOptionsTypeNone);
    printf("[hid] IOHIDManagerOpen = 0x%x (%s)\n", r, kr(r));
    if (r != kIOReturnSuccess) return NO;

    CFSetRef set = IOHIDManagerCopyDevices(mgr);
    if (!set) { printf("[hid] CopyDevices = NULL\n"); return NO; }
    CFIndex count = CFSetGetCount(set);
    printf("[hid] 匹配到 %ld 个 HID 设备\n", (long)count);
    void *values[64];
    if (count > 64) count = 64;
    CFSetGetValues(set, values);
    for (CFIndex i = 0; i < count; i++) {
        IOHIDDeviceRef d = (IOHIDDeviceRef)values[i];
        CFTypeRef mfs = IOHIDDeviceGetProperty(d, CFSTR(kIOHIDMaxFeatureReportSizeKey));
        CFTypeRef rd = IOHIDDeviceGetProperty(d, CFSTR(kIOHIDReportDescriptorKey));
        int mfsv = 0;
        if (mfs && CFGetTypeID(mfs) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)mfs, kCFNumberIntType, &mfsv);
        printf("[hid]   #%ld MaxFeatureReportSize=%d ReportDescriptor=%@\n", (long)i, mfsv, rd);
        if (mfsv >= 8 && !gHID) gHID = d;
    }
    if (!gHID && count > 0) gHID = (IOHIDDeviceRef)values[0];
    if (!gHID) { printf("[hid] 没有可用设备\n"); return NO; }
    CFRetain(gHID);
    r = IOHIDDeviceOpen(gHID, kIOHIDOptionsTypeNone);
    printf("[hid] IOHIDDeviceOpen = 0x%x (%s)\n", r, kr(r));
    return r == kIOReturnSuccess;
}

// 返回 (set 结果, get 结果)。payload 固定 8 字节。
static void cmd(BOOL needRead, int n, const uint8_t *bytes, int *setOK, int *getOK) {
    uint8_t buf[8] = {0};
    memcpy(buf, bytes, n > 8 ? 8 : n);
    IOReturn s = IOHIDDeviceSetReport(gHID, kIOHIDReportTypeFeature, 0, buf, 8);
    if (s == kIOReturnSuccess) (*setOK)++;
    IOReturn g = kIOReturnSuccess;
    if (needRead) {
        uint8_t scratch[64] = {0};
        CFIndex len = 8;   // 与 MaxFeatureReportSize 对齐
        g = IOHIDDeviceGetReport(gHID, kIOHIDReportTypeFeature, 0, scratch, &len);
        if (g == kIOReturnSuccess) (*getOK)++;
    }
    (void)g;
}

#define C(need, ...) do { \
    uint8_t b[] = {__VA_ARGS__}; \
    cmd(need, sizeof(b), b, &setOK, &getOK); \
} while(0)

static int runInit(void) {
    int setOK = 0, getOK = 0, total = 0, needReads = 0;
    // 段 1
    C(0, 0xA6,0x03,0x03); C(1, 0xB5,0xC5,0x58); C(0, 0xB6,0xDE,0xEE,0x01);
    C(0, 0xA6,0x07,0x01,0x02); C(1, 0xB5,0xC4,0x54); C(0, 0xA6,0x05,0x00);
    C(1, 0xB5,0xC5,0x55); C(1, 0xB5,0xF0,0x04); C(0, 0xB6,0xF0,0x04,0x6D);
    // 段 2 gamma
    C(1, 0xF5,0x00,0x1F,0xE0); C(1, 0xF5,0x00,0x1F,0xE8);
    C(1, 0xF5,0x00,0x1F,0xF0); C(1, 0xF5,0x00,0x1F,0xF8);
    C(1, 0xB5,0xC4,0x24); C(1, 0xB5,0xC6,0x50); C(1, 0xB5,0xC3,0x0F);
    C(1, 0xB5,0xFF,0x00); C(1, 0xB5,0xF0,0x00); C(1, 0xB5,0x00,0x31);
    C(1, 0xB5,0x00,0x30); C(1, 0xB5,0x00,0x32); C(1, 0xB5,0x00,0x32);
    for (int v = 0; v <= 0x7C; v += 4) C(1, 0xB5,0xC0,(uint8_t)v);
    C(1, 0xF5,0x00,0x1F,0xE0); C(1, 0xF5,0x00,0x1F,0xE8);
    C(1, 0xF5,0x00,0x1F,0xF0); C(1, 0xF5,0x00,0x1F,0xF8);
    C(1, 0xB5,0x00,0x32);
    // 段 3 几何
    C(0, 0xA6,0x05,0x00); C(1, 0xB5,0xC5,0x55); C(1, 0xB5,0xF5,0x07);
    C(0, 0xB6,0xF5,0x07,0x02); C(0, 0xA6,0x04,0x00); C(1, 0xB5,0xC5,0x55);
    C(1, 0xB5,0x00,0x32); C(0, 0xA6,0x03,0x03); C(1, 0xB5,0xC5,0x58);
    C(0, 0xA6,0x01,0x00,0xF0,0x00,0xF0,0x22,0x00);
    C(1, 0xB5,0xC5,0x55);
    C(1, 0xA6,0x02,0x9C,0x00,0x00,0xF0,0x00,0xF0);
    // 段 4 收尾
    C(0, 0xA6,0x04,0x01,0x00); C(1, 0xB5,0xC5,0x55); C(0, 0xB6,0xF2,0x4E,0x00);
    C(1, 0xB5,0x00,0x32); C(1, 0xB5,0xF2,0x42,0x00);
    // 统计 needRead 数量用于打印
    (void)needReads;
    printf("[init] 命令发出完成；setReport 成功 %d 条，getReport 成功 %d 条\n", setOK, getOK);
    return setOK;
}

// MARK: - Bulk

static BOOL openBulk(void) {
    io_iterator_t it = 0;
    IOReturn r = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostInterface"), &it);
    if (r != kIOReturnSuccess) { printf("[bulk] matching 失败 0x%x\n", r); return NO; }
    io_service_t svc = 0;
    while ((svc = IOIteratorNext(it))) {
        NSNumber *v = (__bridge_transfer NSNumber *)IORegistryEntryCreateCFProperty(svc, CFSTR("idVendor"), kCFAllocatorDefault, 0);
        NSNumber *p = (__bridge_transfer NSNumber *)IORegistryEntryCreateCFProperty(svc, CFSTR("idProduct"), kCFAllocatorDefault, 0);
        NSNumber *n = (__bridge_transfer NSNumber *)IORegistryEntryCreateCFProperty(svc, CFSTR("bInterfaceNumber"), kCFAllocatorDefault, 0);
        if (!(v.intValue == VID && p.intValue == PID && n.intValue == 3)) { IOObjectRelease(svc); continue; }
        printf("[bulk] 命中 MI_03: VID=%d PID=%d iface=%d\n", v.intValue, p.intValue, n.intValue);
        SInt32 score = 0;
        r = IOCreatePlugInInterfaceForService(svc, kIOUSBInterfaceUserClientTypeID, kIOCFPlugInInterfaceID, &gPlug, &score);
        if (r != kIOReturnSuccess || !gPlug) { printf("[bulk] plugin 0x%x\n", r); return NO; }
        r = (*gPlug)->QueryInterface(gPlug, CFUUIDGetUUIDBytes(kIOUSBInterfaceInterfaceID245), (void **)&gIface);
        if (r != kIOReturnSuccess || !gIface) { printf("[bulk] QueryInterface 0x%x\n", r); return NO; }
        r = (*gIface)->USBInterfaceOpen(gIface);
        printf("[bulk] USBInterfaceOpen = 0x%x (%s)\n", r, kr(r));
        r = (*gIface)->SetAlternateInterface(gIface, 0);
        printf("[bulk] SetAlternateInterface = 0x%x (%s)\n", r, kr(r));
        UInt8 ec = 0;
        (*gIface)->GetNumEndpoints(gIface, &ec);
        printf("[bulk] 端点数 = %d\n", ec);
        for (UInt8 i = 1; i <= ec; i++) {
            UInt8 dir=0, num=0, type=0, interval=0; UInt16 mps=0;
            if ((*gIface)->GetPipeProperties(gIface, i, &dir, &num, &type, &mps, &interval) == kIOReturnSuccess) {
                printf("[bulk]   pipe=%d dir=%d ep=0x%02X type=%d maxPacket=%d interval=%d\n",
                       i, dir, num, type, mps, interval);
                if (dir == kUSBOut && num == 4) gPipe = i;
            }
        }
        IOObjectRelease(svc);
        // 打印配置描述符，确认端点 0x04 的真实 maxPacketSize
        break;
    }
    IOObjectRelease(it);
    if (!gPipe) { printf("[bulk] 未找到 EP 0x04 OUT\n"); return NO; }
    (*gIface)->ClearPipeStall(gIface, gPipe);
    printf("[bulk] 选中 pipe=%d，已 ClearPipeStall 一次\n", gPipe);
    return YES;
}

// 构造一帧高对比画面：上半纯白、下半纯红、中央绿色方块，便于肉眼判断
static void makeFrame(uint8_t *frame) {
    uint8_t head[8] = {0xFF,0x00,0x00,0x00,0x00,0x0F,0x00,0xF0};
    uint8_t foot[8] = {0xFF,0xC0,0x00,0x00,0x00,0x00,0x00,0x00};
    memcpy(frame, head, 8);
    // UYVY: U Y0 V Y1
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x += 2) {
            uint8_t u, v, y0, y1;
            if (y < H/3) { // 白
                u=0x80; v=0x80; y0=0xEB; y1=0xEB;
            } else if (y < 2*H/3) { // 红
                u=0x5A; v=0xF0; y0=0x51; y1=0x51;
            } else { // 蓝
                u=0xF0; v=0x5A; y0=0x29; y1=0x29;
            }
            if (x > W/3 && x < 2*W/3 && y > H/3 && y < 2*H/3) { // 绿块
                u=0x36; v=0x22; y0=0x91; y1=0x91;
            }
            size_t o = 8 + (size_t)(y * W + x) * 2;
            frame[o+0]=u; frame[o+1]=y0; frame[o+2]=v; frame[o+3]=y1;
        }
    }
    memcpy(frame + 8 + PIXLEN, foot, 8);
}

static void postFrame(void) {
    uint8_t b1[] = {0xB5,0xF5,0x07}; uint8_t b2[] = {0xB6,0xF5,0x07,0x00};
    uint8_t b3[] = {0xA6,0x05,0x01,0x00}; uint8_t b4[] = {0xB5,0xC5,0x55};
    uint8_t *bs[] = {b1,b2,b3,b4}; int ns[] = {3,4,4,3}; BOOL rd[] = {YES,NO,NO,YES};
    for (int i = 0; i < 4; i++) {
        uint8_t buf[8] = {0}; memcpy(buf, bs[i], ns[i]);
        IOReturn s = IOHIDDeviceSetReport(gHID, kIOHIDReportTypeFeature, 0, buf, 8);
        printf("[post] cmd%d setReport=0x%x (%s)\n", i, s, kr(s));
        if (rd[i]) {
            uint8_t sc[8]={0}; CFIndex len=8;
            IOReturn g = IOHIDDeviceGetReport(gHID, kIOHIDReportTypeFeature, 0, sc, &len);
            printf("[post] cmd%d getReport=0x%x (%s) len=%ld data=%02x %02x %02x\n", i, g, kr(g), (long)len, sc[0],sc[1],sc[2]);
        }
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        int mode = argc > 1 ? atoi(argv[1]) : 0;
        printf("=== vkdiag mode=%d ===\n", mode);
        if (!openHID()) { printf("HID 打开失败，退出\n"); return 1; }
        // 验证 getReport 缓冲长度 8 与 9 的差异（App 当前用 9）
        for (CFIndex len : (CFIndex[]){8, 9, 64}) {
            uint8_t buf[64] = {0};
            IOReturn s = IOHIDDeviceSetReport(gHID, kIOHIDReportTypeFeature, 0, buf, 8);
            uint8_t sc[64] = {0}; CFIndex l = len;
            IOReturn g = IOHIDDeviceGetReport(gHID, kIOHIDReportTypeFeature, 0, sc, &l);
            printf("[probe] getReport len=%ld -> 0x%x (%s) 实际len=%ld\n",
                   (long)len, g, kr(g), (long)l);
        }
        (void)0;
        runInit();
        if (!openBulk()) { printf("Bulk 打开失败，退出\n"); return 2; }

        uint8_t *frame = malloc(FRAMELEN);
        makeFrame(frame);
        printf("[frame] 长度=%d 头部=%02x %02x ... 尾部=%02x %02x\n", FRAMELEN,
               frame[0],frame[1],frame[FRAMELEN-2],frame[FRAMELEN-1]);

        IOReturn r = kIOReturnSuccess;
        if (mode == 0) {
            // 策略 A：一次性提交整帧（与 C#/Python 参考一致）
            printf("[write] 策略A：一次性 WritePipeTO 整帧 %d 字节\n", FRAMELEN);
            r = (*gIface)->WritePipeTO(gIface, gPipe, frame, FRAMELEN, 5000, 5000);
            printf("[write] 策略A 结果 = 0x%x (%s)\n", r, kr(r));
        } else if (mode == 1) {
            // 策略 B：512 分包，但包间不插 ClearPipeStall
            printf("[write] 策略B：512 分包，不插 ClearPipeStall\n");
            for (uint32_t off = 0; off < FRAMELEN; off += 512) {
                uint32_t chunk = MIN(512u, FRAMELEN - off);
                IOReturn t = (*gIface)->WritePipeTO(gIface, gPipe, frame + off, chunk, 5000, 5000);
                if (t != kIOReturnSuccess) { printf("[write] 包 off=%u 失败 0x%x (%s)\n", off, t, kr(t)); r = t; break; }
            }
            printf("[write] 策略B 结果 = 0x%x (%s)\n", r, kr(r));
        } else if (mode == 2) {
            // 策略 C：现状——512 分包 + 每包 ClearPipeStall
            printf("[write] 策略C：512 分包 + 每包 ClearPipeStall\n");
            for (uint32_t off = 0; off < FRAMELEN; off += 512) {
                uint32_t chunk = MIN(512u, FRAMELEN - off);
                IOReturn t = (*gIface)->WritePipeTO(gIface, gPipe, frame + off, chunk, 5000, 5000);
                if (t != kIOReturnSuccess) { printf("[write] 包 off=%u 失败 0x%x (%s)\n", off, t, kr(t)); r = t; break; }
                (*gIface)->ClearPipeStall(gIface, gPipe);
            }
            printf("[write] 策略C 结果 = 0x%x (%s)\n", r, kr(r));
        } else if (mode == 3) {
            // 策略 D：一次整帧，但先 ResetPipe/清 stall，且用较短超时多次重试
            printf("[write] 策略D：整帧 + 写前 ClearPipeStall\n");
            (*gIface)->ClearPipeStall(gIface, gPipe);
            r = (*gIface)->WritePipeTO(gIface, gPipe, frame, FRAMELEN, 8000, 8000);
            printf("[write] 策略D 结果 = 0x%x (%s)\n", r, kr(r));
        } else if (mode == 4) {
            // 策略 E：一次性整帧，连续 30 帧（8 FPS），验证持续推流稳定性
            printf("[write] 策略E：一次性整帧，连续 30 帧 @8FPS\n");
            int ok = 0, fail = 0;
            for (int f = 0; f < 30; f++) {
                // 每帧微调绿色块亮度，制造可见变化
                frame[8 + (H/2 * W + W/2) * 2 + 1] = (uint8_t)(0x60 + f * 4);
                IOReturn t = (*gIface)->WritePipeTO(gIface, gPipe, frame, FRAMELEN, 5000, 5000);
                if (t == kIOReturnSuccess) { ok++; } else {
                    fail++;
                    printf("[write]   帧%d 失败 0x%x (%s)\n", f, t, kr(t));
                }
                if (f == 0) postFrame();
                usleep(125000);
            }
            printf("[write] 策略E 结果：成功 %d / 失败 %d\n", ok, fail);
            r = fail == 0 ? kIOReturnSuccess : kIOReturnError;
        }

        if (r == kIOReturnSuccess) {
            postFrame();
            printf("[done] 已发送 post-frame，保持 8 秒让画面停留\n");
            sleep(8);
        }
        free(frame);
        if (gIface) { (*gIface)->USBInterfaceClose(gIface); (*gIface)->Release(gIface); }
        if (gPlug) (*gPlug)->Release(gPlug);
        if (gHID) { IOHIDDeviceClose(gHID, kIOHIDOptionsTypeNone); CFRelease(gHID); }
    }
    return 0;
}
