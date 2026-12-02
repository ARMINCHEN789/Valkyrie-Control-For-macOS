#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/IOCFPlugIn.h>
#import <IOKit/usb/IOUSBLib.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <stdarg.h>
#include <unistd.h>

// ============================================================================
// VALKYRIE / MacroSilicon MS912C USB 驱动总成
//
// 与 traxy111/valkyrie-hud-macos（同芯片 345F:9132、macOS 真机 30–60FPS 验证）
// 保持一致的接口逻辑：
//   * 控制命令用 IOUSBDeviceInterface300::DeviceRequestTO（设备级 control 传输，
//     bmRequestType 0x21/0xA1、bRequest 0x09/0x01、wValue 0x0300、wIndex 0），
//     而不是 IOHIDLib 的 SetReport —— 后者只会返回成功，固件状态机并未推进。
//   * 每条关键命令后用 poll_zero 轮询 B5 状态直到 rsp[3]==0，等固件真正 ready。
//   * IOUSBInterfaceInterface300 + ClearPipeStallBothEnds（仅打开时一次）。
//   * 一帧一次性 WritePipeTO 提交（8B 头 + W*H*2 UYVY + 8B 尾），末尾短包
//     由 IOKit 自动产生，是设备判定帧结束的标志；绝不在字节流中间清 stall。
//   * 首帧成功后补发一组「解除 mem freeze / 打开显示」命令；每 90 帧保活。
//
// 面板几何为 AL125 的 240×240 / VIC 156 (0x9C) / UYVY，与参考的 480×272
// 只是尺寸不同，命令结构与帧封装完全一致。
// 严禁对本设备调用 USB reset —— 固件会永久挂死（见上游 PITFALLS.md）。
// ============================================================================

#define VK_VID 0x345F
#define VK_PID 0x9132

static IOUSBDeviceInterface300   **gDev  = NULL;
// 300 的 vtable 前段与 245 完全兼容，统一按 245 的方法集调用；
// 优先 QueryInterface(300)，失败回退 245 —— 本机实测 245 可稳定整帧写入。
static IOUSBInterfaceInterface245 **gIntf = NULL;
static int gIntfIs300 = 0;
static IOCFPlugInInterface       **gDevPlug  = NULL;
static IOCFPlugInInterface       **gIntfPlug = NULL;
static io_service_t               gDevService  = 0;
static io_service_t               gIntfService = 0;
static UInt8  gPipe = 0;
static int    gFirstFrame = 1;
static long   gFrameIdx = 0;
static int    gWidth = 240, gHeight = 240, gVIC = 0x9C;

void vk_usb_close(void);   // 供 vk_usb_init 在定义前调用

static void vk_trace(const char *fmt, ...) {
    FILE *f = fopen("/tmp/vk_usb_trace.log", "a");
    if (!f) return;
    va_list ap; va_start(ap, fmt);
    vfprintf(f, fmt, ap);
    va_end(ap);
    fputc('\n', f);
    fclose(f);
}

// MARK: - HID 控制通道（设备级 control 传输）

static int vk_hid_set(const uint8_t buf[8]) {
    if (!gDev) return -1;
    uint8_t tmp[8];
    memcpy(tmp, buf, 8);
    IOUSBDevRequestTO r;
    memset(&r, 0, sizeof(r));
    r.bmRequestType   = 0x21;   // host->device, class, interface
    r.bRequest        = 0x09;   // SET_REPORT
    r.wValue          = 0x0300; // Feature report, report ID 0
    r.wIndex          = 0;
    r.wLength         = 8;
    r.pData           = tmp;
    r.noDataTimeout   = 2000;
    r.completionTimeout = 2000;
    IOReturn kr = (*gDev)->DeviceRequestTO(gDev, &r);
    if (kr != kIOReturnSuccess) vk_trace("hid_set FAIL ret=0x%08x cmd=%02x%02x", kr, buf[0], buf[1]);
    return kr == kIOReturnSuccess ? 0 : -1;
}

static int vk_hid_get(uint8_t buf[8]) {
    if (!gDev) return -1;
    IOUSBDevRequestTO r;
    memset(&r, 0, sizeof(r));
    r.bmRequestType   = 0xA1;   // device->host, class, interface
    r.bRequest        = 0x01;   // GET_REPORT
    r.wValue          = 0x0300;
    r.wIndex          = 0;
    r.wLength         = 8;
    r.pData           = buf;
    r.noDataTimeout   = 2000;
    r.completionTimeout = 2000;
    IOReturn kr = (*gDev)->DeviceRequestTO(gDev, &r);
    if (kr != kIOReturnSuccess) vk_trace("hid_get FAIL ret=0x%08x", kr);
    return kr == kIOReturnSuccess ? 0 : -1;
}

static int vk_hc(int read_reply,
                 uint8_t b0, uint8_t b1, uint8_t b2, uint8_t b3,
                 uint8_t b4, uint8_t b5, uint8_t b6, uint8_t b7,
                 uint8_t *reply_out) {
    uint8_t req[8] = {b0, b1, b2, b3, b4, b5, b6, b7};
    if (vk_hid_set(req) != 0) return -1;
    if (read_reply) {
        uint8_t rsp[8] = {0};
        if (vk_hid_get(rsp) != 0) return -1;
        if (reply_out) memcpy(reply_out, rsp, 8);
    }
    return 0;
}

/// 轮询固件状态寄存器，直到 rsp[3] == 0 表示上一条命令已被处理完。
/// 这一步是「写入全部成功但黑屏」与「真正点亮」的分界。
static void vk_poll_zero(uint8_t hi, uint8_t lo) {
    uint8_t rsp[8] = {0};
    for (int i = 0; i < 200; i++) {
        if (vk_hc(1, 0xB5, hi, lo, 0, 0, 0, 0, 0, rsp) != 0) return;
        if (rsp[3] == 0) return;
        usleep(5000);
    }
    vk_trace("poll_zero TIMEOUT hi=%02x lo=%02x last=%02x%02x%02x%02x",
             hi, lo, rsp[0], rsp[1], rsp[2], rsp[3]);
}

// MARK: - 冷启动初始化序列

static int vk_run_init(void) {
    uint8_t rsp[8] = {0};
    int W = gWidth, H = gHeight;

    vk_hc(0, 0xA6, 0x03, 0x03, 0, 0, 0, 0, 0, NULL);
    vk_poll_zero(0xC5, 0x58);
    vk_hc(0, 0xB6, 0xDE, 0xEE, 0x01, 0, 0, 0, 0, NULL);
    vk_hc(0, 0xA6, 0x07, 0x01, 0x02, 0, 0, 0, 0, NULL);
    usleep(100000);                       // 固件切换模式需要时间，不能省
    vk_poll_zero(0xC4, 0x54);
    vk_hc(0, 0xA6, 0x05, 0x00, 0, 0, 0, 0, 0, NULL);
    vk_poll_zero(0xC5, 0x55);
    vk_hc(1, 0xB5, 0xF0, 0x04, 0, 0, 0, 0, 0, rsp);
    vk_hc(0, 0xB6, 0xF0, 0x04, 0x6D, 0, 0, 0, 0, NULL);

    // 面板寄存器 / gamma 表
    vk_hc(1, 0xF5, 0x00, 0x1F, 0xE0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xF5, 0x00, 0x1F, 0xE8, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xF5, 0x00, 0x1F, 0xF0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xF5, 0x00, 0x1F, 0xF8, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xB5, 0xC4, 0x24, 0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xB5, 0xC6, 0x50, 0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xB5, 0xC3, 0x0F, 0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xB5, 0xFF, 0x00, 0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xB5, 0xF0, 0x00, 0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xB5, 0x00, 0x31, 0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xB5, 0x00, 0x30, 0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xB5, 0x00, 0x32, 0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xB5, 0x00, 0x32, 0, 0, 0, 0, 0, rsp);
    for (int v = 0x00; v <= 0x7C; v += 0x04) {
        vk_hc(1, 0xB5, 0xC0, (uint8_t)v, 0, 0, 0, 0, 0, rsp);
    }
    vk_hc(1, 0xF5, 0x00, 0x1F, 0xE0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xF5, 0x00, 0x1F, 0xE8, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xF5, 0x00, 0x1F, 0xF0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xF5, 0x00, 0x1F, 0xF8, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xB5, 0x00, 0x32, 0, 0, 0, 0, 0, rsp);

    vk_hc(0, 0xA6, 0x05, 0x00, 0, 0, 0, 0, 0, NULL);
    vk_poll_zero(0xC5, 0x55);
    vk_hc(1, 0xB5, 0xF5, 0x07, 0, 0, 0, 0, 0, rsp);
    vk_hc(0, 0xB6, 0xF5, 0x07, 0x02, 0, 0, 0, 0, NULL);
    vk_hc(0, 0xA6, 0x04, 0x00, 0, 0, 0, 0, 0, NULL);
    vk_poll_zero(0xC5, 0x55);
    vk_hc(1, 0xB5, 0x00, 0x32, 0, 0, 0, 0, 0, rsp);
    vk_hc(0, 0xA6, 0x03, 0x03, 0, 0, 0, 0, 0, NULL);
    vk_poll_zero(0xC5, 0x58);

    // 几何：240×240、UYVY(0x22)
    vk_hc(0, 0xA6, 0x01,
          (uint8_t)(W >> 8), (uint8_t)(W & 0xFF),
          (uint8_t)(H >> 8), (uint8_t)(H & 0xFF),
          0x22, 0x00, NULL);
    vk_poll_zero(0xC5, 0x55);

    // VIC（AL125 方屏 = 156 / 0x9C）
    vk_hc(0, 0xA6, 0x02, (uint8_t)gVIC, 0x00,
          (uint8_t)(W >> 8), (uint8_t)(W & 0xFF),
          (uint8_t)(H >> 8), (uint8_t)(H & 0xFF), NULL);
    vk_poll_zero(0xC5, 0x57);

    vk_hc(0, 0xA6, 0x04, 0x01, 0x00, 0, 0, 0, 0, NULL);
    vk_poll_zero(0xC5, 0x55);
    vk_hc(0, 0xB6, 0xF2, 0x4E, 0x00, 0, 0, 0, 0, NULL);
    vk_hc(1, 0xB5, 0x00, 0x32, 0, 0, 0, 0, 0, rsp);
    vk_hc(1, 0xB5, 0xF2, 0x42, 0x00, 0, 0, 0, 0, rsp);

    vk_trace("init DONE %dx%d VIC=0x%02x", W, H, gVIC);
    return 0;
}

// MARK: - 打开设备 / 找 bulk 接口

/// 找 bulk 接口：沿用本机真机验证过的 IOUSBHostInterface + MI_03 精确匹配路径。
/// 顺序也很关键：先 USBInterfaceOpen，再 GetNumEndpoints / GetPipeProperties。
static int vk_find_bulk_interface(void) {
    io_iterator_t it = 0;
    IOReturn r = IOServiceGetMatchingServices(
        kIOMainPortDefault, IOServiceMatching("IOUSBHostInterface"), &it
    );
    if (r != kIOReturnSuccess) { vk_trace("iface matching FAIL 0x%x", r); return -1; }

    io_service_t svc;
    while ((svc = IOIteratorNext(it))) {
        CFTypeRef vRef = IORegistryEntryCreateCFProperty(svc, CFSTR("idVendor"), kCFAllocatorDefault, 0);
        CFTypeRef pRef = IORegistryEntryCreateCFProperty(svc, CFSTR("idProduct"), kCFAllocatorDefault, 0);
        CFTypeRef nRef = IORegistryEntryCreateCFProperty(svc, CFSTR("bInterfaceNumber"), kCFAllocatorDefault, 0);
        int v = 0, p = 0, n = -1;
        if (vRef) { CFNumberGetValue((CFNumberRef)vRef, kCFNumberIntType, &v); CFRelease(vRef); }
        if (pRef) { CFNumberGetValue((CFNumberRef)pRef, kCFNumberIntType, &p); CFRelease(pRef); }
        if (nRef) { CFNumberGetValue((CFNumberRef)nRef, kCFNumberIntType, &n); CFRelease(nRef); }
        if (!(v == VK_VID && p == VK_PID && n == 3)) { IOObjectRelease(svc); continue; }

        SInt32 score = 0;
        IOCFPlugInInterface **plug = NULL;
        r = IOCreatePlugInInterfaceForService(svc, kIOUSBInterfaceUserClientTypeID,
                                              kIOCFPlugInInterfaceID, &plug, &score);
        if (r != kIOReturnSuccess || !plug) {
            vk_trace("iface plugin FAIL 0x%x", r);
            IOObjectRelease(svc);
            continue;
        }
        // 先试 300（参考项目用法），失败回退 245（本机验证可用）
        void *raw = NULL;
        r = (*plug)->QueryInterface(plug,
                CFUUIDGetUUIDBytes(kIOUSBInterfaceInterfaceID300), &raw);
        if (r == kIOReturnSuccess && raw) gIntfIs300 = 1;
        else {
            raw = NULL;
            r = (*plug)->QueryInterface(plug,
                    CFUUIDGetUUIDBytes(kIOUSBInterfaceInterfaceID245), &raw);
            gIntfIs300 = 0;
        }
        if (r != kIOReturnSuccess || !raw) {
            vk_trace("iface QI FAIL 0x%x", r);
            (*plug)->Release(plug);
            IOObjectRelease(svc);
            continue;
        }
        IOUSBInterfaceInterface245 **iface = (IOUSBInterfaceInterface245 **)raw;

        r = (*iface)->USBInterfaceOpen(iface);
        vk_trace("iface USBInterfaceOpen = 0x%x (v300=%d)", r, gIntfIs300);
        if (r != kIOReturnSuccess) {
            (*iface)->Release(iface); (*plug)->Release(plug);
            IOObjectRelease(svc); continue;
        }
        (*iface)->SetAlternateInterface(iface, 0);

        UInt8 count = 0;
        (*iface)->GetNumEndpoints(iface, &count);
        UInt8 foundPipe = 0;
        for (UInt8 i = 1; i <= count; i++) {
            UInt8 dir = 0, num = 0, xfer = 0, interval = 0;
            UInt16 mps = 0;
            if ((*iface)->GetPipeProperties(iface, i, &dir, &num, &xfer, &mps, &interval)
                == kIOReturnSuccess) {
                vk_trace("  pipe=%u dir=%u ep=0x%02x type=%u mps=%u", i, dir, num, xfer, mps);
                if (dir == kUSBOut && (num == 4 || xfer == kUSBBulk)) foundPipe = i;
            }
        }
        if (!foundPipe) {
            (*iface)->USBInterfaceClose(iface);
            (*iface)->Release(iface); (*plug)->Release(plug);
            IOObjectRelease(svc); continue;
        }
        if (gIntfIs300) {
            IOUSBInterfaceInterface300 **i300 = (IOUSBInterfaceInterface300 **)iface;
            (*i300)->ClearPipeStallBothEnds(i300, foundPipe);
        } else {
            (*iface)->ClearPipeStall(iface, foundPipe);
        }

        gIntf = iface;
        gIntfPlug = plug;
        gPipe = foundPipe;
        gIntfService = svc;
        IOObjectRelease(it);
        vk_trace("interface OPEN pipe=%u", foundPipe);
        return 0;
    }
    IOObjectRelease(it);
    vk_trace("iface NOT FOUND (MI_03 / bulk)");
    return -2;
}

int vk_usb_init(int width, int height, int vic) {
    vk_usb_close();
    gWidth = width; gHeight = height; gVIC = vic;
    gFirstFrame = 1; gFrameIdx = 0;

    CFMutableDictionaryRef match = IOServiceMatching(kIOUSBDeviceClassName);
    int vid = VK_VID, pid = VK_PID;
    CFNumberRef v = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &vid);
    CFNumberRef p = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &pid);
    CFDictionarySetValue(match, CFSTR(kUSBVendorID), v);
    CFDictionarySetValue(match, CFSTR(kUSBProductID), p);
    CFRelease(v); CFRelease(p);

    io_iterator_t iter = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) != kIOReturnSuccess) return -1;
    io_service_t devSvc = IOIteratorNext(iter);
    IOObjectRelease(iter);
    if (!devSvc) return -2;
    gDevService = devSvc;

    SInt32 score = 0;
    IOReturn dkr = IOCreatePlugInInterfaceForService(devSvc, kIOUSBDeviceUserClientTypeID,
                                                     kIOCFPlugInInterfaceID, &gDevPlug, &score);
    if (dkr != kIOReturnSuccess || !gDevPlug) {
        vk_trace("device plugin FAIL 0x%x", dkr); return -3;
    }
    dkr = (*gDevPlug)->QueryInterface(gDevPlug,
            CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID300), (LPVOID *)&gDev);
    vk_trace("device QI300 = 0x%x", dkr);
    if (dkr != kIOReturnSuccess || !gDev) return -4;

    int fr = vk_find_bulk_interface();
    if (fr != 0) { vk_trace("init abort at interface (%d)", fr); return -5; }
    if (vk_run_init() != 0) return -6;
    return 0;
}

int vk_usb_present(void) {
    CFMutableDictionaryRef match = IOServiceMatching(kIOUSBDeviceClassName);
    int vid = VK_VID, pid = VK_PID;
    CFNumberRef v = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &vid);
    CFNumberRef p = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &pid);
    CFDictionarySetValue(match, CFSTR(kUSBVendorID), v);
    CFDictionarySetValue(match, CFSTR(kUSBProductID), p);
    CFRelease(v); CFRelease(p);
    io_iterator_t iter = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) != kIOReturnSuccess) return 0;
    io_service_t svc = IOIteratorNext(iter);
    IOObjectRelease(iter);
    if (svc) { IOObjectRelease(svc); return 1; }
    return 0;
}

// MARK: - 帧写入

int vk_usb_write_frame(const uint8_t *data, uint32_t length) {
    if (!gIntf || !gPipe || !data) return -3;
    // 一次性提交整帧：IOKit 自动拆成 512 字节满包 + 末尾短包，
    // 设备靠末尾短包判定「一帧结束、可以扫描输出」。
    IOReturn kr = (*gIntf)->WritePipeTO(gIntf, gPipe, (void *)data, length, 2000, 4000);
    if (kr != kIOReturnSuccess) {
        vk_trace("write FAIL len=%u ret=0x%08x", length, kr);
        return (int)kr;
    }
    return 0;
}

void vk_usb_first_frame(void) {
    uint8_t rsp[8] = {0};
    vk_hc(1, 0xB5, 0xF5, 0x07, 0, 0, 0, 0, 0, rsp);
    vk_hc(0, 0xB6, 0xF5, 0x07, 0x00, 0, 0, 0, 0, NULL);
    vk_hc(0, 0xA6, 0x05, 0x01, 0x00, 0, 0, 0, 0, NULL);
    vk_poll_zero(0xC5, 0x55);
    gFirstFrame = 0;
    vk_trace("first_frame DONE (display enabled)");
}

void vk_usb_keepalive(void) {
    uint8_t rsp[8] = {0};
    vk_hc(1, 0xB5, 0x00, 0x32, 0, 0, 0, 0, 0, rsp);
}

void vk_usb_close(void) {
    if (gIntf) {
        (*gIntf)->USBInterfaceClose(gIntf);
        (*gIntf)->Release(gIntf);
        gIntf = NULL;
    }
    if (gIntfPlug) { (*gIntfPlug)->Release(gIntfPlug); gIntfPlug = NULL; }
    if (gDev)      { (*gDev)->Release(gDev);           gDev = NULL; }
    if (gDevPlug)  { (*gDevPlug)->Release(gDevPlug);   gDevPlug = NULL; }
    if (gIntfService) { IOObjectRelease(gIntfService); gIntfService = 0; }
    if (gDevService)  { IOObjectRelease(gDevService);  gDevService = 0; }
    gPipe = 0;
    gFirstFrame = 1;
    gFrameIdx = 0;
}
