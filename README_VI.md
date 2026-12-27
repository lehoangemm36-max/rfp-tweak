# RFP — Device Randomizer (roothide · iOS 15)

Tweak đổi "dấu vân tay thiết bị" **theo từng app**, có **nút bấm 1 phát là random lại toàn bộ**,
có **bảng tự kiểm tra** cho biết trường nào đã đổi thật, trường nào chưa, và có thêm
**nút xoá sạch toàn bộ dữ liệu của app** (container + keychain + app group).

Viết cho: iPhone 7 Plus, iOS 15.8.3 / 15.8.8, jailbreak roothide.
App đích (mặc định): **Telegram, Viber, Zalo**, WhatsApp, Messenger, Facebook, Instagram.

---

## 1. Nó đổi được những gì

| Trường | Nguồn app hay đọc | Ghi chú |
|---|---|---|
| ProductType (`iPhone9,2`…) | `sysctlbyname("hw.machine")`, `uname`, MobileGestalt | đổi được |
| ProductName (`iPhone 7 Plus`) | MobileGestalt | đổi khớp với ProductType |
| HardwareModel (`N71AP`) | `sysctl hw.model`, MobileGestalt | đổi |
| ModelNumber (`MN4A2ZP/A`) | MobileGestalt | random |
| SerialNumber | MobileGestalt, IORegistry | random 12 ký tự |
| UniqueDeviceID (UDID) | MobileGestalt | random 40 hex |
| UniqueDeviceIDData | MobileGestalt | 20 byte random khớp với UDID |
| WifiAddress / BluetoothAddress / EthernetMacAddress | MobileGestalt | random, prefix OUI Apple |
| IMEI | MobileGestalt | 15 số, **đúng chuẩn Luhn** |
| MLBSerialNumber / BatterySerialNumber | MobileGestalt | random |
| identifierForVendor (IDFV) | `UIDevice` | random, **mỗi app 1 giá trị riêng**, giữ nguyên giữa các lần mở |
| advertisingIdentifier (IDFA) | `ASIdentifierManager` | random — **trừ khi bạn chưa bật ATT**, khi đó giữ nguyên toàn số 0 (đúng thực tế) |
| `hw.memsize`, `hw.ncpu` | sysctl | đổi khớp với model được chọn |
| `kern.boottime` | sysctl | lùi về 1 giờ – 5 ngày trước |
| `UIDevice.name` | `UIDevice` | thành `iPhone` |
| Dấu vết jailbreak | `access`, `stat`, `lstat`, `fopen`, `opendir`, `NSFileManager`, `NSURL`, `_dyld_get_image_name` | giấu đường dẫn JB + giấu tên dylib của tweak |

**Mỗi app một bộ fingerprint riêng** — Telegram thấy một máy, Zalo thấy một máy khác.
Cái này an toàn hơn là dùng chung, vì mỗi app lưu state trong container của nó.

---

## 2. Build

**Có máy Windows?** Xem `BUILD_WINDOWS.md` — cách nhanh nhất là để GitHub Actions build hộ
(không cài gì, ~10 phút), hoặc WSL2 + Theos.

Trên macOS / WSL2, **bắt buộc dùng fork roothide của Theos**, không phải `theos/theos` gốc:

```bash
git clone --recursive https://github.com/roothide/theos.git ~/theos
~/theos/bin/install-sdk latest
export THEOS=~/theos

cd RFPDeviceRandomizer
chmod +x build.sh
./build.sh
```

Ra file: `packages/com.zaka.rfp_1.1.0_iphoneos-arm64e.deb`

Build tay:

```bash
make package THEOS_PACKAGE_SCHEME=roothide FINALPACKAGE=1
```

> **Vì sao phải là fork roothide:** scheme `roothide` chỉ tồn tại ở `~/theos/vendor/mod/roothide`.
> Theos gốc chỉ có `vendor/mod/rootless`, chạy với `THEOS_PACKAGE_SCHEME=roothide` sẽ báo
> `'roothide' package scheme does not exist`.
>
> **Kiến trúc gói là `iphoneos-arm64e`** (không phải `arm64`) — fork roothide ép giá trị này
> trong `vendor/mod/roothide/package/deb.mk`. `build.sh` đã kiểm tra sẵn, thiếu module là dừng ngay.

---

## 3. Cài lên máy

Cách 1 — Sileo / Zebra: mở file .deb → Install → respring.

Cách 2 — terminal (SSH vào máy):

```bash
scp packages/com.zaka.rfp_1.1.0_iphoneos-arm64e.deb root@<IP-May>:/var/mobile/
ssh root@<IP-May>
# roothide:
jbroot dpkg -i /var/mobile/com.zaka.rfp_1.1.0_iphoneos-arm64e.deb
# hoặc: sileo/dpkg theo setup của bạn
killall -9 SpringBoard
```

Máy cần có **ElleKit** (roothide bootstrap đã có sẵn) — đó là thứ load tweak.

---

## 4. Dùng

1. Mở **Telegram** (hoặc Viber / Zalo).
2. Sau ~2 giây, góc phải trên có **nút tròn xanh ghi `RFP`**. Kéo được đi chỗ khác.
3. Bấm vào → bảng điều khiển:

- **Bật giả lập thiết bị** — công tắc tổng.
- **Đổi mọi dòng iPhone** — tắt (mặc định): chỉ đổi trong nhóm máy **cùng màn hình 414×736**
  (7 Plus / 8 Plus / 6s Plus) nên không bị lộ mâu thuẫn màn hình.
  Bật: đổi sang mọi dòng iPhone (X, XS, 11, 12, 13, 14, 15…) — nhưng **màn hình vẫn là 414×736**,
  app nào đối chiếu model với kích thước màn hình sẽ thấy lệch. Chỉ bật khi cần.
- **🎲 RANDOM NGAY** — tạo fingerprint mới. App hiện tại vẫn dùng bộ cũ trong RAM;
  lần mở sau mới dùng bộ mới.
- **♻️ RANDOM + RESTART APP** — random rồi tự thoát app. Mở lại là máy "mới". **Đây là nút bạn cần.**
- **🧹 XOÁ SẠCH DỮ LIỆU APP** — xoá toàn bộ dữ liệu app đang mở (xem mục 5).
- **🔍 KIỂM TRA LẠI DỮ LIỆU + THIẾT BỊ** — đếm lại container/keychain hiện tại và chạy lại
  bảng real/fake. Không cần thoát app.
- Khung đen bên dưới: **bảng tự kiểm tra** — mỗi trường hiện `real` (giá trị thật) và `fake`
  (giá trị app sẽ thấy), kèm ✅/❌. Cuối bảng có dòng `KẾT QUẢ: x/y trường đã đổi`.
  Nếu tất cả ✅ nghĩa là app **không thể** đọc được giá trị thật nữa.

---

## 5. Xoá sạch dữ liệu app (mới ở 1.1.0)

Bấm **🧹 XOÁ SẠCH DỮ LIỆU APP** → xác nhận → app bị xoá dữ liệu và thoát ngay.
Mở lại là trạng thái **như vừa cài**, phải đăng nhập lại.

**Nó xoá thật (đã implement trong code):**

| Xoá gì | Chi tiết |
|---|---|
| Nội dung `Documents/`, `Library/`, `tmp/` | tin nhắn, media, database, cache, cookie, dữ liệu WebKit, log — tất cả |
| Mọi thứ khác trong container | kể cả file state `.rfpstate_v1.plist`, `.rfpui.plist` |
| Keychain | toàn bộ item app được phép thấy: generic password, internet password, key, certificate, identity |
| App Group container | mọi group mà app có entitlement (dữ liệu dùng chung với extension/share sheet) |

**Nó KHÔNG xoá được (giới hạn của iOS, không phải tweak dở):**
- **Dữ liệu trên server**: phiên đăng nhập, danh sách "thiết bị đang đăng nhập", lịch sử chat
  trên cloud. Muốn xoá cái đó phải vào **Settings → Devices** của app và remove từng máy.
- **Container của app khác** — mỗi app nằm trong sandbox riêng, tweak chạy trong app A
  không có quyền đụng container app B (trừ app group chung).
- **Snapshot, notification settings, quyền TCC** (camera/mic/vị trí) — do hệ thống giữ.

**Bằng chứng nó đã xoá:** sau khi mở lại app, bảng RFP hiện mục **LẦN XOÁ GẦN NHẤT**:
thời gian, số mục đã xoá, số mục còn sót, keychain trước→sau, số container app group.
Báo cáo này lưu trong **keychain** nên không bị chính lần xoá đó xoá mất.
Nút **🔍 KIỂM TRA LẠI** đếm lại container thật tại thời điểm bấm (chỉ còn vài file do app
vừa tạo lại — đó là bình thường).

**Lưu ý an toàn trong code:** trước khi xoá, tweak kiểm tra đường dẫn home phải nằm trong
`/Containers/Data/Application/` và không chứa `/Containers/Bundle/`; sai là **không xoá gì cả**
và ghi lý do vào báo cáo. Đây là chốt chặn để một lỗi hook không bao giờ xoá sai thư mục.

---

## 6. Tự kiểm tra kiểu "làm đến đâu, xác nhận đến đó"

Bảng trong app đã làm việc này, nhưng nếu muốn kiểm tra độc lập (không tin tweak tự báo):

**Cách A — trước/sau khi cài tweak, chạy Frida để xem app đọc gì:**

```bash
frida -U -f ph.telegra.Telegraph -l test_frida.js --no-pause
```

Script sẽ log ra `MGCopyAnswer ProductType = ...`, `identifierForVendor = ...` v.v.
Chạy 1 lần khi **chưa bật** tweak, 1 lần khi **đã bật** → so sánh là biết ngay.

**Cách B — dùng app kiểm tra thiết bị.** Cài một app xem thông tin máy (ví dụ một app
"Device Info" bất kỳ), thêm bundle id của nó vào `RFPCore.plist` (mục `Filter` → `Bundles`),
cài lại tweak, rồi mở app đó xem nó báo model/serial/UDID gì.

---

## 7. Giới hạn — đọc kỹ phần này

Đây là phần quan trọng nhất, đừng bỏ qua:

1. **Không đổi được thứ nằm ở server.** Danh sách "thiết bị đang đăng nhập" trong
   Telegram / Viber / Zalo là dữ liệu trên server của họ, gắn với **session + số điện thoại**,
   không phải thứ app đọc từ máy. Đổi fingerprint KHÔNG làm danh sách đó thay đổi,
   và cũng KHÔNG làm mất liên kết giữa tài khoản với máy cũ.

2. **App Attest / DeviceCheck**: nếu app dùng chứng thực phần cứng do Apple ký (SEP),
   giá trị giả sẽ bị server phát hiện. Telegram iOS hiện không dùng cái này cho luồng đăng nhập
   thường, nhưng các app khác có thể.

3. **App tự cache ID trong Keychain.** Nhiều app sinh UUID riêng rồi lưu vào Keychain để
   "sống sót" qua lần cài lại. Tweak đổi IDFV, nhưng nếu app đã lưu ID cũ trong Keychain
   thì nó vẫn dùng ID cũ. Cách xử lý có sẵn trong tweak: **🧹 XOÁ SẠCH DỮ LIỆU APP** ở mục 5
   (xoá cả keychain), rồi mở lại app — app sẽ sinh ID mới.

4. **Rủi ro khoá tài khoản.** Đổi danh tính thiết bị liên tục trên cùng một tài khoản là
   hành vi bất thường dưới góc nhìn chống gian lận (cùng IP, cùng hành vi, nhưng "máy" thay đổi
   liên tục). Đây là **rủi ro thật** với Telegram/Viber/Zalo: nhẹ thì bắt xác minh,
   nặng thì khoá tạm. Random **một lần rồi giữ nguyên** thì an toàn hơn nhiều so với
   bấm random mỗi lần mở app.

5. **Jailbreak cloaking chỉ là lớp phổ thông.** Nó chặn các kiểm tra đường dẫn quen thuộc.
   Nếu một app dùng cách phát hiện lạ (quét memory, so sánh timing, đọc dyld bằng syscall
   riêng), vẫn có thể phát hiện. Khi đó cần thêm lớp riêng cho app đó.

6. **Pool "cùng màn hình" chỉ có 4 model** vì máy thật là 414×736 @3x.
   Muốn nhiều lựa chọn hơn thì bật "đổi mọi dòng iPhone", chấp nhận rủi ro lệch màn hình.

---

## 8. Sửa cấu hình

**Thêm/bớt app áp dụng:** sửa `RFPCore.plist` → mục `Bundles`, thêm bundle id
(lấy bằng `frida-ps -Ua` hoặc Filza xem `Info.plist` của app), rồi build + cài lại.

**Đổi pool model:** sửa `RFPStore.m`, hàm `-sameScreenPool` / `-anyModelPool`.

**Tắt nút nổi:** xoá dòng `[RFPOverlay installLauncher];` trong `Tweak.xm` (`%ctor`),
khi đó tweak vẫn chạy nhưng không có UI (fingerprint random 1 lần đầu rồi giữ).

---

## 9. Lỗi thường gặp

| Hiện tượng | Nguyên nhân / cách xử lý |
|---|---|
| Không thấy nút RFP | Tweak chưa inject. Kiểm tra: đúng scheme `roothide`? ElleKit đã cài? Bundle id đúng trong plist? Xem log: `idevicesyslog | grep RFP` |
| Nút hiện nhưng bảng toàn ❌ | Hook MobileGestalt fail. Máy có thể chặn hook C function; thử tắt tweak bảo vệ khác (Choicy…) |
| App crash khi mở | Thường do hook `stat`/`lstat` xung đột. Tắt tweak, báo lại để mình bỏ hook đó |
| Đổi rồi nhưng app vẫn thấy máy cũ | App cache trong Keychain (mục 6.3) hoặc giá trị nằm ở server (6.1) |
| Zalo/Viber bắt xác minh sau khi đổi | Hành vi bất thường (6.4). Giữ nguyên fingerprint, đừng random liên tục |

---

## 10. Cấu trúc project

```
RFPDeviceRandomizer/
├── Makefile              # build config (roothide, arm64/arm64e, iOS 15+)
├── control               # metadata của package .deb
├── RFPCore.plist         # Filter: danh sách app được inject
├── Tweak.xm              # toàn bộ hook C + ObjC + hàm tự kiểm tra
├── RFPStore.h/.m         # sinh & lưu fingerprint (mỗi app 1 bộ, bền qua các lần mở)
├── RFPWipe.h/.m          # xoá container + keychain + app group, lưu báo cáo vào keychain
├── RFPOverlay.h/.m       # nút nổi + bảng điều khiển + báo cáo real/fake + nút xoá dữ liệu
├── test_frida.js         # script Frida để xem app thật sự đọc gì
├── build.sh              # build 1 lệnh (tự chặn nếu Theos không phải fork roothide)
├── BUILD_WINDOWS.md      # build bằng Windows: GitHub Actions / WSL2
├── .github/workflows/build-deb.yml   # build tự động trên GitHub (macOS runner)
└── README_VI.md          # file này
```
