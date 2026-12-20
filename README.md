# Bộ Công Cụ Dọn Rác Cuối Năm (Portable USB v1.0)

Bộ công cụ chạy trực tiếp từ **USB** trên mọi máy **Windows 10 / 11** mà không cần cài đặt thêm phần mềm.

## Cấu trúc thư mục (Chép cả thư mục này vào USB)

```text
don-rac-cuoi-nam/
├── 1_Scan_May.bat           # Bước 1: Quét ổ C (CHỈ ĐỌC, an toàn 100%)
├── 2_Clean_Tool.bat         # Bước 2: Menu dọn rác theo checklist (khách duyệt từng mục)
├── 3_Bao_Cao_Sau_Don.bat    # Bước 3: Xuất phiếu kết quả Trước / Sau cho khách
├── scripts/
│   ├── scan.ps1
│   ├── clean.ps1
│   └── after_report.ps1
└── reports/                 # Tự tạo khi chạy: lưu báo cáo HTML, file gửi AI, log dọn
```

---

## Quy trình làm việc trên máy khách (3 bước)

### Bước 1: Quét & cho khách xem chẩn đoán
1. Cắm USB vào máy khách, bấm chạy **`1_Scan_May.bat`**.
2. Chờ khoảng **20–50 giây**, trình duyệt sẽ tự mở file **`reports\<TênMáy>_..._report.html`** cho khách xem trực tiếp biểu đồ ổ đĩa và các mục đang ăn dung lượng.
3. Gửi file text rút gọn **`reports\<TênMáy>_..._ai.txt`** (đã tự ẩn tên file cá nhân trong Desktop/Documents/Pictures/Videos) vào khung chat AI với câu lệnh mẫu:
   > *"Phân tích báo cáo ổ cứng máy khách này giúp tôi: chia rõ Nhóm Xanh (xóa an toàn), Nhóm Vàng (nên dời sang ổ D), Nhóm Đỏ (giữ nguyên) và đề xuất thứ tự xử lý."*

### Bước 2: Khách duyệt -> Dọn an toàn
1. Giải thích ngắn gọn cho khách các mục AI đề xuất.
2. Chạy **`2_Clean_Tool.bat`** *(nếu cần tắt Hibernate hoặc nén WinSxS thì chuột phải -> **Run as administrator**)*.
3. Chỉ chọn đúng các số `[1]`–`[8]` mà khách đã đồng ý. Mọi thao tác đều có xác nhận và tự động ghi log vào `reports\`.

### Bước 3: Chốt phiếu kết quả Trước / Sau
1. Chạy **`3_Bao_Cao_Sau_Don.bat`** (mất 2 giây).
2. Trình duyệt sẽ mở **`reports\<TênMáy>_..._ket_qua.html`** hiển thị rõ **trống thêm bao nhiêu GB**, thanh so sánh Trước/Sau, nhật ký thao tác và mẹo bảo trì gửi cho khách.

---

## Nguyên tắc an toàn khi làm dịch vụ
- **Minh bạch:** Luôn cho khách nhìn màn hình lúc quét và lúc dọn.
- **Không tự ý xóa dữ liệu cá nhân:** Các thư mục như `ZaloData`, `CapCut`, `Downloads`, máy ảo Android ưu tiên **dời sang ổ D** thay vì xóa.
- **Không đụng file hệ thống:** Không xóa tay `C:\Windows`, `Program Files`, hay thư mục gốc `AppData`.
