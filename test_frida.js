/*
 * test_frida.js — xem app THẬT SỰ đọc những gì trước khi build tweak
 *
 * Chạy (máy đã cài frida-server trên iPhone):
 *   frida -U -f ph.telegra.Telegraph -l test_frida.js --no-pause
 *   frida -U -f com.viber            -l test_frida.js --no-pause
 *   frida -U -f com.vng.zalo         -l test_frida.js --no-pause
 *
 * Mục đích: biết app gọi MGCopyAnswer với key nào, có gọi sysctl không,
 * có tự check jailbreak không. Dựa vào log này để biết tweak đã phủ đủ chưa.
 */

var LOG_KEYS = [
    "ProductType", "ProductName", "ModelNumber", "HardwareModel",
    "SerialNumber", "UniqueDeviceID", "UniqueDeviceIDData",
    "WifiAddress", "BluetoothAddress", "EthernetMacAddress",
    "InternationalMobileEquipmentIdentity", "MLBSerialNumber",
    "BatterySerialNumber", "RegionCode", "DeviceClassNumber"
];

var JB_PATHS = ["Cydia", "Sileo", "Zebra", "/var/jb", ".jbroot", "frida", "/bin/bash", "substrate", "ellekit"];

function log() {
    var a = Array.prototype.slice.call(arguments);
    console.log("[RFP] " + a.join(" "));
}

/* ---------- 1. MobileGestalt ---------- */
try {
    var mg = Module.findExportByName("/usr/lib/libMobileGestalt.dylib", "MGCopyAnswer") ||
             Module.findExportByName(null, "MGCopyAnswer");
    if (mg) {
        Interceptor.attach(mg, {
            onEnter: function (args) {
                try { this.k = new ObjC.Object(args[0]).toString(); } catch (e) { this.k = "?"; }
            },
            onLeave: function (ret) {
                if (LOG_KEYS.indexOf(this.k) < 0) return;
                var v = "?";
                try { v = new ObjC.Object(ret).toString(); } catch (e) {}
                log("MGCopyAnswer", this.k, "=", v);
            }
        });
        log("đã hook MGCopyAnswer");
    } else {
        log("KHÔNG tìm thấy MGCopyAnswer");
    }
} catch (e) { log("MG error:", e); }

/* ---------- 2. sysctl / uname ---------- */
try {
    var sn = Module.findExportByName(null, "sysctlbyname");
    if (sn) {
        var WANT = ["hw.machine", "hw.model", "hw.memsize", "kern.boottime", "hw.ncpu"];
        Interceptor.attach(sn, {
            onEnter: function (args) {
                try { this.k = args[0].readUtf8String(); } catch (e) { this.k = "?"; }
                this.oldp = args[1];
            },
            onLeave: function (ret) {
                if (WANT.indexOf(this.k) < 0 || !this.oldp) return;
                var out = "?";
                try { out = this.oldp.readUtf8String(); } catch (e) { out = this.oldp.readU64().toString(); }
                log("sysctlbyname", this.k, "=", out);
            }
        });
        log("đã hook sysctlbyname");
    }
} catch (e) { log("sysctl error:", e); }

/* ---------- 3. IDFV / IDFA ---------- */
try {
    var UIDevice = ObjC.classes.UIDevice;
    if (UIDevice) {
        var m = UIDevice["- identifierForVendor"];
        if (m) {
            Interceptor.attach(m.implementation, {
                onLeave: function (ret) {
                    var v = "nil";
                    try { if (!ret.isNull()) v = new ObjC.Object(ret).UUIDString().toString(); } catch (e) {}
                    log("identifierForVendor =", v);
                }
            });
            log("đã hook identifierForVendor");
        }
    }
} catch (e) { log("IDFV error:", e); }

/* ---------- 4. dò check jailbreak ---------- */
try {
    var acc = Module.findExportByName(null, "access");
    if (acc) {
        Interceptor.attach(acc, {
            onEnter: function (args) {
                try {
                    var p = args[0].readUtf8String();
                    for (var i = 0; i < JB_PATHS.length; i++) {
                        if (p.indexOf(JB_PATHS[i]) >= 0) {
                            log("!! app đang dò đường dẫn JB:", p);
                            break;
                        }
                    }
                } catch (e) {}
            }
        });
        log("đã hook access (dò JB path)");
    }
} catch (e) { log("access error:", e); }

log("sẵn sàng — bấm vào app, log sẽ chạy ra ở đây");
