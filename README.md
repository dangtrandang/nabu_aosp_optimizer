# Nabu (Xiaomi Pad 5) AOSP 16 Performance Optimizer

Module KernelSU / KernelSU-Next tối ưu chuyên biệt cho **Xiaomi Pad 5 (`nabu`, SM8150, 6 GB RAM)** chạy **crDroid 12.14 / AOSP Android 16 (kernel 4.14)**.

## Tính năng chính

### 1. Hiển thị & Đồ họa (`system.prop` + `optimizer.sh`)
- Tắt hoàn toàn Window Blur (`supports_background_blur=0`, `disable_window_blurs=1`) để giảm tải GPU Adreno 640 ở độ phân giải 2.5K 120Hz.
- Khóa tần số quét **120Hz** (`min/peak_refresh_rate=120`) và nới thời gian giữ 120Hz (`set_touch_timer_ms=2000`, `set_idle_timer_ms=3000`).
- Bật `debug.sf.latch_unsignaled=1` giảm rớt frame ở ngưỡng 8.5–9ms.
- Giữ mặc định **UBWC** và **HWUI `SkiaGL`** ổn định (không ép Vulkan gây lỗi màu video).
- Tắt lỗi dọn rác `userfaultfd` CMC GC (`enable_uffd_gc=false`, `force_disable_uffd_gc=true`) gây `UFFDIO_MOVE: Connection timed out` trên kernel 4.14.
- Tốc độ hiệu ứng `0.75x`.
- Tự động bỏ qua nhóm hiệu ứng riêng của Lunaris/Axion khi chạy trên crDroid sạch.

### 2. Kernel EAS / ZRAM / UFS
- `top-app`: `schedtune.prefer_idle=1`, `schedtune.boost=5`; `foreground`: `prefer_idle=1`.
- Ngưỡng chuyển nhân `sched_downmigrate=65 75`, `sched_upmigrate=80 85`.
- ZRAM / VM: `page-cluster=0`, `swappiness=60`, `vfs_cache_pressure=60`, `watermark_scale_factor=30`.
- UFS `sd*`: `read_ahead_kb=128`, `scheduler=noop`, `rq_affinity=1`, `add_random=0`, `iostats=0`.
- `tcp_fastopen=3`, tắt `traced` / `traced_probes`.

### 3. Event-driven Watchdog (`launcher_watchdog.sh` — v1.5.1)
Lắng nghe trực tiếp sự kiện hệ thống `screen_toggled: 0` (ngủ sâu, ~0% CPU / ~0% pin chờ, không polling):
- **Auto-Sleep thông minh (30 giây sau khi tắt màn hình):**
  - Tự đọc bậc sử dụng (`standby-bucket`) của Android cho mọi app ngoài đang chạy nền.
  - App nào **ít dùng (`bucket >= 30`, ~2–3+ ngày không mở)** sẽ bị `force-stop` hoàn toàn (**0 MB RAM, 0% CPU**) và chặn tự chạy nền (`RUN_IN_BACKGROUND`, `RUN_ANY_IN_BACKGROUND`, `BOOT_COMPLETED`, `WAKE_LOCK` = `ignore`).
  - **Không disable / không ẩn icon**, không mất dữ liệu hay đăng nhập.
  - **Tự mở lại (Auto-unrestrict):** Khi bạn mở dùng lại thường xuyên (Android kéo xuống `bucket < 30`) hoặc đưa app vào danh sách *Không hạn chế*, module tự trả toàn bộ quyền chạy nền về `allow`.
- **Auto-flush Launcher3 mỗi 4 tiếng khi tắt màn hình:** Giải phóng ảnh đệm / ngữ cảnh rác trên Launcher mà không làm nháy icon khi bật/tắt màn liên tục.
- **Version-aware Smart DEXOpt (tự chạy khi cắm sạc + tắt màn tối đa 1 lần/ngày):**
  - Theo dõi theo **`package:versionCode`**, nên hễ game/app mới cài hoặc **vừa cập nhật bản mới từ CH Play** sẽ tự biên dịch lại.
  - Game nằm trong danh sách **Game Space** (`gamespace_game_list`) được biên dịch mức tối đa **`speed`**; app thường giữ **`speed-profile`** (bỏ qua nếu đã đạt chuẩn).

## Cách quản lý Whitelist (KHÔNG cần file `.txt`)
- **Thêm vào Whitelist:** Nhấn giữ icon app → **Thông tin ứng dụng → Pin → Không hạn chế (Unrestricted)**. Module tự đọc danh sách `deviceidle whitelist` gốc của Android và bỏ qua app đó ngay.
- **Bỏ khỏi Whitelist:** Chuyển lại về **Tối ưu hóa**.
- **Tự bảo vệ mặc định:** Bàn phím đang dùng (IME), app root (`KernelSU Next` / `KernelSU` / `Magisk`), `Neo Backup`, `Tăng cường Video`, `MicroG` / `GMS` / `Play Store`, `Launcher3`, `Game Space`, `NabuExtensions`, app đang phát âm thanh và VPN đang hoạt động.

## Kiểm tra trạng thái & nhật ký
Mở **KernelSU Next → Mô-đun → bấm nút `Action`** trên module `Nabu (Xiaomi Pad 5) AOSP 16 Performance Optimizer` để xem:
- Trạng thái các thông số hệ thống & kernel.
- `launcher_watchdog = RUNNING (pid=...)`.
- Danh sách `unrestricted_whitelist` (app đang Whitelist).
- Danh sách `auto_restricted_apps` (app đang bị ép ngủ nền).
- 8 dòng nhật ký hoạt động gần nhất của `watchdog.log`.

## Lệnh thủ công (tùy chọn qua root shell)
```sh
sh /data/adb/modules/nabu_aosp_optimizer/optimizer.sh status  # Xem trạng thái & log
sh /data/adb/modules/nabu_aosp_optimizer/optimizer.sh dexopt  # Quét & biên dịch lại app/game vừa update
sh /data/adb/modules/nabu_aosp_optimizer/optimizer.sh sleep   # Quét ép ngủ app ít dùng ngay
sh /data/adb/modules/nabu_aosp_optimizer/optimizer.sh flush   # Xả Launcher3 ngay
```

## Lịch sử phiên bản
- **v1.5.1:** Nâng cấp `smart_dexopt` theo dõi `package:versionCode` (tự phát hiện app/game vừa update từ CH Play), ưu tiên biên dịch `speed` cho game trong `Game Space` và `speed-profile` cho app thường, tự chạy khi cắm sạc + tắt màn tối đa 1 lần/ngày (hoặc kích hoạt thủ công qua nút `Action`), thêm `.gitattributes` ép `eol=lf`.
- **v1.5.0:** Chuyển `launcher_watchdog.sh` sang lắng nghe sự kiện `screen_toggled: 0` (0% pin chờ), thêm Auto-Sleep sau 30s tắt màn theo `standby-bucket >= 30` với Whitelist trực tiếp từ *Cài đặt Pin → Không hạn chế*, tự mở lại khi dùng lại app, bổ sung hiển thị Whitelist/log trong `status` & `Action`, thêm `README.md`.
- **v1.4.1:** Tách điều kiện riêng cho hiệu ứng Lunaris/Axion để giữ sạch DB trên crDroid 12.14.
- **v1.4.0:** Thêm `launcher_watchdog.sh` tự xả `Launcher3` mỗi 4h khi tắt màn hình.
- **v1.3.1:** Hạ `swappiness=60`, bỏ `debug.hwui.renderer=skiavk` không hiệu lực, giữ `SkiaGL` + UBWC mặc định.
- **v1.2.0:** Khôi phục UBWC và `hwc.min.duration=8400000` sau khi đo regression trên v1.1.x.

## Gỡ cài đặt
Gỡ hoặc tắt module trong **KernelSU Next → Mô-đun** rồi khởi động lại máy.
