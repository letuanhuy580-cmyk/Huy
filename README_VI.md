# FloatingBrowser Universal v1.2.0

FloatingBrowser là lớp trình duyệt nổi dùng `WKWebView`, được biên dịch thành một thư viện iOS `.dylib` để tích hợp vào IPA tương thích.

## Tính năng

- Cửa sổ trình duyệt có viền vàng, thanh công cụ cuộn ngang và WKWebView tải website thật.
- Tự thích ứng với kích thước màn hình dọc/ngang của iPhone.
- Kéo cửa sổ bằng tay nắm nhỏ ở giữa mép trên của khung.
- Hai nút `−` và `＋` trên thanh công cụ để thu nhỏ/phóng to theo nấc 10% (giới hạn 55%–120%).
- Nút `PiP nhỏ` chuyển nhanh sang kích thước nhỏ; nhấn `Phóng` để trở lại.
- Nhấn `✕` để ẩn khung; nút nổi `WEB` xuất hiện. Nhấn `WEB` để mở lại.
- Nút `WEB` cũng có thể kéo đến vị trí khác khi khung đang ẩn.
- Vị trí, kích thước và vị trí nút WEB được lưu riêng trong từng ứng dụng.
- Menu có lệnh đặt lại vị trí và kích thước.

## Điều khiển

| Thao tác | Cách dùng |
|---|---|
| Di chuyển khung | Kéo tay nắm nhỏ ở chính giữa mép trên |
| Thu nhỏ/phóng to | Nhấn `−` hoặc `＋`; thanh công cụ có thể cuộn ngang |
| Chế độ nhỏ | Nhấn `PiP nhỏ`; nhấn `Phóng` để trở lại |
| Ẩn trình duyệt | Nhấn `✕`; nút `WEB` nổi sẽ xuất hiện |
| Mở lại | Nhấn nút `WEB` |
| Di chuyển nút WEB | Giữ và kéo nút WEB khi khung đang ẩn |
| Khôi phục bố cục | Menu → Đặt lại vị trí và kích thước |

## Build trên GitHub Actions

1. Đưa các file trong project lên repository GitHub của anh.
2. Giữ workflow tại `.github/workflows/build.yml`.
3. Mở tab **Actions**; workflow tự chạy sau mỗi commit vào `main`, hoặc chạy thủ công bằng `Run workflow`.
4. Tải artifact `FloatingBrowser-dylib` và giải nén để lấy `FloatingBrowser.dylib`.

Workflow kiểm tra file đầu ra là Mach-O dynamic library, loại trừ file debug `.dSYM`, rồi mới upload artifact.

## Tích hợp IPA

Dylib được thiết kế để dùng lại trong nhiều IPA; không có nghĩa mọi ứng dụng đều tương thích tuyệt đối. Cần thử từng IPA, ký lại bằng chứng chỉ phù hợp và kiểm tra app khởi chạy ổn định. Không inject vào app extension.

## Lưu ý

- Đây là mã nguồn; binary phải được build từ GitHub Actions.
- Chưa có kiểm thử runtime trên thiết bị thật cho mọi ứng dụng.
- Nút `QC` chỉ áp dụng bộ lọc CSS cơ bản, không phải trình chặn quảng cáo toàn diện.
- Các thiết lập bố cục được lưu theo sandbox của từng ứng dụng đích.
