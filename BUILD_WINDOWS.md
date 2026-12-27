# Build file .deb chỉ với máy Windows

Có 2 cách thật sự chạy được. Cách A không cần cài gì cả.

---

## A. GitHub Actions (khuyên dùng, ~5 phút, không cài gì)

Máy build là macOS của GitHub, chạy một lần là ra .deb.

1. Tạo tài khoản GitHub (nếu chưa có) → **New repository** → đặt tên ví dụ `rfp-tweak`
   → chọn **Public** (Public không bị trừ phút Actions; Private thì macOS bị tính
   hệ số ×10 phút) → **Create repository**.
2. Trên máy Windows: mở thư mục project, chọn **toàn bộ file + thư mục** (kể cả thư mục
   ẩn `.github`), kéo thả vào trang repo trên web → **Commit changes**.
   - Nếu không thấy `.github`: trong Explorer bật View → Show → **Hidden items**.
   - Cách khác: GitHub Desktop → Add local repository → Publish.
3. Vào tab **Actions** → chọn workflow **build-deb** → **Run workflow** → **Run**.
4. Đợi ~6–10 phút (lần đầu cài Theos + SDK hơi lâu). Ô xanh = xong.
5. Bấm vào lần chạy đó → kéo xuống mục **Artifacts** → tải **rfp-deb** → giải nén ra
   file `com.zaka.rfp_1.1.0_iphoneos-arm64e.deb`.
6. Chuyển file sang iPhone (xem mục "Cài lên máy" bên dưới).

Nếu bước **Verify toolchain** báo `roothide scheme missing` → nghĩa là Theos đang là bản
gốc chứ không phải bản fork roothide; workflow trong repo này đã cài đúng fork rồi, lỗi đó
chỉ xảy ra khi bạn tự sửa lại bước cài.

---

## B. WSL2 + Theos (khi muốn build offline, không đưa code lên mạng)

Windows thuần (CMD/PowerShell/Cygwin/MinGW) **không build được** tweak — phải có toolchain
Darwin + ldid, nên cần WSL2.

1. PowerShell **Administrator**:
   ```
   wsl --install -d Ubuntu-22.04
   ```
   Khởi động lại máy, mở Ubuntu, đặt user/password.
2. Trong Ubuntu:
   ```
   sudo apt update
   sudo apt install -y git make clang ldid fakeroot dpkg xz-utils curl unzip \
                       libssl-dev libcurl4-openssl-dev libplist-dev zlib1g-dev pkg-config

   # QUAN TRỌNG: phải là fork roothide, không phải theos/theos
   git clone --recursive https://github.com/roothide/theos.git ~/theos
   ~/theos/bin/install-sdk latest

   echo 'export THEOS=$HOME/theos' >> ~/.bashrc
   echo 'export PATH=$THEOS/bin:$PATH' >> ~/.bashrc
   source ~/.bashrc
   ```
3. Copy thư mục project vào WSL: mở `\\wsl$\Ubuntu-22.04\home\<user>\` trong Explorer rồi
   kéo thả thư mục `RFPDeviceRandomizer` vào.
4. ```
   cd ~/RFPDeviceRandomizer && chmod +x build.sh && ./build.sh
   ```
   → `packages/com.zaka.rfp_1.1.0_iphoneos-arm64e.deb`
5. File nằm trong WSL, lấy ra Windows bằng `\\wsl$\...` như bước 3.

---

## Cài lên máy (iPhone đã jailbreak roothide)

Cách 1 – qua Sileo/Filza (không cần SSH):
- Gửi file .deb qua Telegram (chat với chính mình) → trên iPhone tải về → bấm file
  → **Chia sẻ** → **Sileo** (hoặc mở bằng Filza rồi Install).
- Hoặc copy vào `/var/mobile/` bằng Filza rồi bấm vào file → Install.

Cách 2 – qua SSH (nhanh nhất nếu máy có OpenSSH):
```
scp com.zaka.rfp_1.1.0_iphoneos-arm64e.deb root@<ip-iphone>:/var/mobile/
ssh root@<ip-iphone> "dpkg -i /var/mobile/com.zaka.rfp_1.1.0_iphoneos-arm64e.deb && killall -9 SpringBoard"
```

Sau khi cài: mở Telegram/Viber/Zalo → sau ~2 giây thấy nút tròn **RFP** góc phải trên.

---

## Vài điểm kỹ thuật đã kiểm chứng (để không phải mò lại)

| Việc | Sự thật |
|---|---|
| `THEOS_PACKAGE_SCHEME=roothide` | Chỉ có trong fork `roothide/theos` (`vendor/mod/roothide`). Theos gốc chỉ có `vendor/mod/rootless` → báo lỗi *"'roothide' package scheme does not exist"* |
| Kiến trúc gói | Fork roothide **ép** `iphoneos-arm64e` (file `vendor/mod/roothide/package/deb.mk`), nên control ghi `arm64e` cho khớp |
| SDK | `~/theos/bin/install-sdk latest` (lấy từ repo `theos/sdks`) |
| Đóng gói .deb trên macOS | Dùng `dm.pl` có sẵn trong `~/theos/bin`, không cần `dpkg-deb` |
| Hook runtime | Trên roothide dùng ElleKit (cung cấp API substrate), `Depends: mobilesubstrate \| ellekit` |
