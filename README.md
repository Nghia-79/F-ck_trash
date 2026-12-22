# Bộ Công Cụ Dọn Rác Cuối Năm (v2.1)

**Tiếng Việt** | [English](README.en.md)

Bộ công cụ chạy trực tiếp trên **Windows 10 / 11** (qua **USB** hoặc **tải từ GitHub**) mà **không cần cài đặt thêm phần mềm**.  
Thiết kế dành cho nhu cầu **quét nhanh ổ `C:\` & `D:\`**, lọc ra **file lớn / rác tự sinh / thư mục bỏ lâu**, phân loại rõ mức độ an toàn để người dùng hoặc kỹ thuật viên dễ duyệt và dọn sạch cuối năm.

---

## Tính năng nổi bật (v2.1)

- **Quét đa luồng cả ổ `C:\` và `D:\` (chỉ đọc 100%):** không tự ý sửa hay xóa bất kỳ file nào khi quét.
- **Mục ưu tiên số 1 — `Nên xóa an toàn ngay`:** lọc riêng file tạm (`Temp`), báo cáo lỗi (`CrashDumps`/`CrashReports`/`WER`), cache ứng dụng/trình duyệt tự tái tạo, rác cập nhật Windows (`SoftwareDistribution\Download`, `Windows.old`) — **không ảnh hưởng chức năng máy, không mất đăng nhập và tuyệt đối không chứa dữ liệu cá nhân**. *(Riêng `C:\$WinREAgent` do Windows tự quản lý, không phải Disk Cleanup nên đã tách sang nhóm Vàng cảnh báo riêng.)*
- **Bảng lọc file lớn tương tác (`≥ 100 MB`):** tìm kiếm theo tên/đuôi file (`.mp4`, `.zip`, `.iso`, `.tmp`, ...), lọc theo ổ **`C:` / `D:`**, mức độ (**Xanh / Vàng / Đỏ**), tuổi file (**`> 180 ngày`**) và nút **`Copy`** đường dẫn (tự động **`Đã khóa`** đối với file/thư mục hệ thống).
- **Phát hiện thư mục tự sinh rác / Cache / Build Dev (`≥ 50 MB`):** thống kê dung lượng mới ghi trong **24 giờ gần nhất**, đối chiếu với tên **chương trình đang chạy**, và tự **lọc trùng** thư mục cha/con (ví dụ không in đúp `Cache` và `Cache\Cache_Data`).
- **Bảo vệ file cài đặt app & SDK:** tự động loại trừ / khóa **`Đã khóa`** đối với `AppData\Local\Programs\`, `WindowsApps\`, `\resources\app\node_modules` và `flutter\bin\cache` ở cả báo cáo quét lẫn rào chắn xóa `[8]`.
- **Phát hiện thư mục bỏ lâu không sử dụng (`≥ 180 ngày`, `≥ 100 MB`):** giúp nhận diện máy ảo, file cài đặt hay project cũ trên `D:\` và `C:\Users\...`.
- **Xóa an toàn qua Thùng rác (`Recycle Bin`):** mục `[8]` hỗ trợ cả file lẫn thư mục trên `C:\Users\...` và `D:\`, mặc định khuyên dùng **`[R]` (khôi phục được)** thay vì xóa vĩnh viễn.
- **Báo cáo Trước / Sau cho cả ổ `C:` và `D:`:** xuất phiếu HTML trực quan gửi khách, chỉ ghép đúng nhật ký `clean_log` phát sinh **sau lần quét gần nhất**.
- **Dễ dùng trên máy khách:** font cửa sổ lớn (`Consolas 22`), giao diện **tiếng Việt có dấu**, nút **`Copy`** có fallback chạy được cả khi mở bằng `file://`, và các file `.bat` tự kiểm tra/gắn lại **UTF-8 BOM** trước khi chạy.

---

## Cấu trúc thư mục

```text
don-rac-cuoi-nam/
├── 1_Scan_May.bat              # Bước 1: Quét ổ C & D (CHỈ ĐỌC, an toàn 100%)
├── 2_Clean_Tool.bat            # Bước 2: Menu dọn rác theo checklist (có xác nhận)
├── 3_Bao_Cao_Sau_Don.bat       # Bước 3: Xuất phiếu kết quả Trước / Sau (C & D)
├── scripts/
│   ├── scan.ps1                # Bộ quét đa luồng C# + xuất HTML, _ai.txt, baseline
│   ├── clean.ps1               # Menu dọn rác [1]–[8] kèm rào chắn an toàn & log
│   ├── after_report.ps1        # Tạo phiếu so sánh Trước / Sau
│   └── console_ui.ps1          # Tự chỉnh font cửa sổ cmd to, dễ đọc
├── reports/                    # Tự tạo khi chạy (bị chặn bởi .gitignore)
│   ├── <Máy>_<Ngày>_report.html
│   ├── <Máy>_<Ngày>_ai.txt
│   ├── <Máy>_latest_baseline.json
│   ├── <Máy>_clean_log_<Ngày>.txt
│   └── <Máy>_<Ngày>_ket_qua.html
├── .gitignore                  # Không đẩy dữ liệu quét cá nhân lên GitHub
├── README.md                   # Hướng dẫn tiếng Việt
└── README.en.md                # Hướng dẫn tiếng Anh
```

---

## Cách cài / chạy trên máy khách

### Cách 1: Chạy từ USB (khuyên dùng khi không có mạng)
Chép toàn bộ thư mục `don-rac-cuoi-nam/` vào USB, cắm vào máy khách và chạy trực tiếp.

### Cách 2: Tải từ GitHub (không cần USB)
1. Mở repo: https://github.com/Nghia-79/F-ck_trash
2. Bấm **`Code`** → **`Download ZIP`**.
3. **Bắt buộc giải nén** ra Desktop hoặc `D:\` *(không chạy trực tiếp trong file `.zip`)*.
4. Nếu Windows SmartScreen hiện *"Windows protected your PC"*: bấm **`More info`** → **`Run anyway`** *(hoặc trước khi giải nén: chuột phải file `.zip` → `Properties` → tick **`Unblock`** → `OK`)*.

---

## Quy trình làm việc chuẩn (3 bước)

### Bước 1: Quét & chẩn đoán (`1_Scan_May.bat`)
1. Double-click **`1_Scan_May.bat`**.
2. Chờ khoảng **20–60 giây** (tùy dung lượng ổ `C:` và `D:`).
3. Trình duyệt tự mở **`reports\<TênMáy>_<Ngày>_report.html`**.
   - **Mục 1 (`Nên xóa an toàn ngay`):** xử lý trước vì không ảnh hưởng máy hay dữ liệu cá nhân.
   - **Mục 2 (`Lọc file lớn`):** dùng thanh tìm kiếm và các nút lọc để rà cùng khách.
   - **Mục 3–4:** xem app đang tự sinh cache/log nặng và các thư mục bỏ lâu `≥ 180 ngày`.
4. *(Tùy chọn)* Gửi file **`reports\<TênMáy>_<Ngày>_ai.txt`** (đã tự ẩn tên file cá nhân trong `Desktop / Documents / Pictures / Videos / Music`) cho AI với câu lệnh mẫu:
   > *"Phân tích báo cáo ổ cứng máy khách này giúp tôi: chia rõ Nhóm Xanh (xóa an toàn), Nhóm Vàng (nên dời sang ổ D hoặc lọc cùng khách), Nhóm Đỏ (giữ nguyên) và đề xuất thứ tự xử lý."*

**Ý nghĩa màu phân loại:**
| Nhãn | Ý nghĩa |
| --- | --- |
| **Xanh (An toàn)** | Rác tạm, báo cáo lỗi, cache tự tái tạo, rác cập nhật Windows |
| **Vàng (Cần duyệt)** | File/thư mục nặng (video, file nén, ảnh đĩa, máy ảo, Zalo, CapCut, bộ cài…) — **phải hỏi khách** trước khi xóa/dời |
| **Đỏ / `Đã khóa`** | File/thư mục hệ thống & file cài đặt app/SDK (`Windows`, `Program Files`, `ProgramData`, `AppData\Local\Programs\`, `WindowsApps\`, `flutter\bin\cache`, `pagefile.sys`, `hiberfil.sys`, `System Volume Information`) — **không cho phép copy để xóa** |

---

### Bước 2: Dọn an toàn theo checklist (`2_Clean_Tool.bat`)
*(Nếu cần tắt Hibernate `[6]` hoặc nén WinSxS `[4] → b`, hãy **chuột phải `2_Clean_Tool.bat` → Run as administrator**.)*

| Mục | Chức năng | Ghi chú an toàn |
| --- | --- | --- |
| **`[1]`** | Dọn `User Temp`, `Windows Temp`, `CrashDumps` | An toàn 100%, file đang dùng tự bỏ qua |
| **`[2]`** | Dọn cache trình duyệt (Chrome, Edge, Cốc Cốc) | Nên đóng trình duyệt trước; dọn cả cache profile lẫn **`Storage\ext`** (extension), **giữ nguyên mật khẩu & đăng nhập** |
| **`[3]`** | Dọn sạch Thùng rác (`Recycle Bin`) cả ổ C & D | Chỉ chạy sau khi khách đã kiểm tra kỹ Thùng rác |
| **`[4]`** | Disk Cleanup (`a`) / DISM WinSxS (`b` — cần Admin) | Dọn file cập nhật Windows cũ, `Windows.old`, `Delivery Optimization` |
| **`[5]`** | Dọn cache Dev / Đồ họa (`npm`, `pip`, `Adobe`, `Gradle`) | Mục `[5c]` chỉ xóa `Media Cache`, `Media Cache Files` & `Peak Files` (giữ nguyên `.mogrt`/LUTs); `npm`/`pip`/`Gradle` sẽ tải lại khi build |
| **`[6]`** | Tắt / Bật Hibernate (`C:\hiberfil.sys`) | Cần Admin; giải phóng 3–8 GB nếu không dùng chế độ ngủ đông |
| **`[7]`** | Dời thư mục nặng sang `D:\` (`npm-cache`, Android AVD) | Kiểm tra `ReparsePoint` (tránh vòng lặp junction) và **cảnh báo khi thư mục đích trên `D:\` đã tồn tại** (cho chọn đổi tên mới / gộp / hủy); không tự xóa bản cũ |
| **`[8]`** | Xóa file lớn hoặc thư mục rác theo đường dẫn `Copy` | Cho phép trong `C:\Users\<User>\...` hoặc `D:\...` (chặn `AppData\Local\Programs\`, `WindowsApps\`, `flutter\bin\cache`); chọn **`R`** (đẩy vào Thùng rác — **khuyên dùng**) hoặc **`X`** (gõ đúng **`XOA`** để xóa vĩnh viễn) |

> **Lưu ý khi dùng mục `[8]`:**
> - Chọn **`[R]`** thì dung lượng ổ đĩa **chỉ trống thêm sau khi chạy `[3]` (dọn Thùng rác)**.
> - Báo cáo HTML là **ảnh chụp tĩnh lúc quét**, muốn thấy danh sách cập nhật sau khi xóa thì chạy lại `1_Scan_May.bat`.

#### Hướng dẫn dọn bằng Disk Cleanup (`[4] → a`)
1. Chọn **`[4]` → `a`** *(hoặc `Win + R` → gõ `cleanmgr` → chọn ổ `C:`)*.
2. Bấm nút **`Clean up system files`** *(biểu tượng khiên Admin ở góc dưới trái)* → chọn lại **`C:`** → **OK**.
3. Tick các mục an toàn:
   - **Windows Update Cleanup** *(thường nặng nhất)*
   - **Temporary Windows installation files / Previous Windows installation(s)** *(nếu có)*
   - **Temporary files**
   - **Delivery Optimization Files**
   - **Windows Error Reporting Files / DirectX Shader Cache**
4. **Bỏ tick `Downloads`** (tránh mất file khách vừa tải) và chỉ tick `Recycle Bin` khi đã kiểm tra.
5. Bấm **`OK`** → **`Delete Files`** và chờ hoàn tất (có thể mất 2–5 phút).

---

### Bước 3: Xuất phiếu kết quả Trước / Sau (`3_Bao_Cao_Sau_Don.bat`)
1. Chạy **`3_Bao_Cao_Sau_Don.bat`** *(không xóa `reports\` trước bước này vì tool cần file `*_latest_baseline.json` và `*_clean_log_*.txt`)*.
2. Trình duyệt mở **`reports\<TênMáy>_<Ngày>_ket_qua.html`**, hiển thị:
   - Tổng số **GB đã giải phóng** trên cả ổ **`C:`** và **`D:`**.
   - Thanh so sánh **Trước / Sau**.
   - Nhật ký các thao tác đã thực hiện.
   - Mẹo bảo trì tránh đầy ổ trở lại.

---

## Quản lý thư mục `reports/` & bảo mật

- File trong `reports/` chỉ nặng vài chục KB/máy nhưng có thể chứa **tên máy, đường dẫn thư mục cá nhân**.
- **Khi đi dọn máy khách:** sau khi gửi phiếu `*_ket_qua.html` cho khách, hãy **xóa các file báo cáo trong `reports\`** *(và xóa thư mục tool nếu tải từ GitHub về máy khách)*.
- **Khi đẩy code lên GitHub:** file [`.gitignore`](.gitignore) đã tự chặn toàn bộ nội dung trong `reports/`.

---

## Nguyên tắc an toàn & lưu ý quan trọng

- **Minh bạch:** luôn cho khách xem báo cáo và xác nhận trước khi xóa các mục Vàng.
- **Không xóa mù dữ liệu app/cá nhân:** `ZaloData`, `CapCut`, `Downloads`, ảnh gia đình, video cá nhân nên kiểm tra cùng khách hoặc **dời sang ổ `D:\`**.
- **Cẩn thận với thư mục `.git`:** không xóa lẻ các file `*.pack` bên trong `.git\objects\pack\` của các project đang dùng, kẻo hỏng lịch sử Git.
- **Cẩn thận khi chuyển thư mục từ `C:\` sang `D:\`:** nếu trên ổ `D:\` đã tồn tại thư mục trùng tên (ví dụ từng chuyển 1 lần bằng tool/AI khác), mục `[7b]` sẽ cảnh báo và cho bạn tạo tên mới (`D:\AndroidAVD_2`) thay vì ghi đè mù. Không tự ý dùng `Move-Item` hoặc `mklink` đè lên thư mục trùng tên.
- **Không xóa tay thư mục hệ thống / cài đặt app:** `C:\Windows`, `Program Files`, `ProgramData`, `AppData\Local\Programs`, `flutter\bin\cache`, hay thư mục gốc `AppData`.
- **Tắt phần mềm đang khóa file trước khi xóa:** đóng trình duyệt khi chạy `[2]`, tắt VMware/VirtualBox trước khi xóa máy ảo.
- **Nếu cửa sổ chữ nhỏ:** tool đã tự phóng font `Consolas 22` trên Command Prompt cổ điển; nếu máy dùng Windows Terminal mới thì bấm **`Ctrl +`** hoặc **`Ctrl + lăn chuột`** để phóng to.

---

## Cập nhật mã nguồn lên GitHub

```powershell
git add .
git status   # Kiểm tra chắc chắn không có file trong reports/
git commit -m "Mô tả thay đổi"
git push
```
