# FloatingBrowser Universal v1.3.0

FloatingBrowser là trình duyệt nổi dùng `WKWebView`, được đóng gói dưới dạng thư viện iOS `.dylib` để tích hợp vào IPA tương thích.

## Giao diện và điều khiển

- Cửa sổ gọn hơn, thanh trên chỉ còn tải lại, địa chỉ, dấu trang, Menu và ẩn.
- Có thanh điều hướng dưới với Quay lại, Tiến, Tab mới và bộ đếm tab.
- Nhấn bộ đếm tab để mở bảng quản lý, chuyển sang tab khác hoặc đóng từng tab.
- Nút `target=_blank` từ trang web sẽ mở thành tab mới.
- Kéo tay nắm ở giữa mép trên để di chuyển cửa sổ.
- Nhấn `×` để ẩn khung; nút nổi `WEB` xuất hiện. Nhấn `WEB` để mở lại.
- Nút `WEB` có thể kéo đến vị trí khác khi khung đang ẩn.
- Vị trí, kích thước cửa sổ và vị trí nút WEB được lưu trong ứng dụng chủ.

## Tính năng trong Menu

- Bật/tắt âm thanh web.
- Bật/tắt bộ lọc quảng cáo CSS cơ bản.
- Thu nhỏ/phóng cửa sổ nhanh.
- Thu nhỏ hoặc phóng to kích thước theo nấc.
- Ẩn bàn phím, mở trang chủ Google hoặc DuckDuckGo.
- Mở dấu trang, đặt lại bố cục và xóa dữ liệu website.
- Đóng tab hiện tại hoặc mở bảng quản lý tab.

## Cách hoạt động của tab

Mỗi tab dùng một `WKWebView` riêng, trong khi dùng `WKWebsiteDataStore.defaultDataStore` để chia sẻ cookie và dữ liệu website trong cùng ứng dụng. Trạng thái trang vẫn được giữ khi chuyển tab trong phiên ứng dụng hiện tại. Số tab thực tế phụ thuộc bộ nhớ và tài nguyên của ứng dụng chủ; chưa có cơ chế khôi phục toàn bộ phiên tab sau khi ứng dụng chủ bị đóng hoàn toàn.

## Build trên GitHub Actions

1. Đưa các file trong project lên repository GitHub.
2. Giữ workflow tại `.github/workflows/build.yml`.
3. Mở tab **Actions**; workflow tự chạy sau mỗi commit vào `main`, hoặc chạy thủ công bằng `Run workflow`.
4. Tải artifact `FloatingBrowser-dylib` và giải nén để lấy `FloatingBrowser.dylib`.

Workflow kiểm tra file đầu ra là Mach-O dynamic library, loại trừ file debug `.dSYM`, rồi mới upload artifact.

## Tích hợp IPA

Dylib được thiết kế để tái sử dụng trong nhiều IPA, nhưng không bảo đảm mọi ứng dụng đều tương thích. Cần thử từng IPA, ký lại bằng chứng chỉ phù hợp và kiểm tra ứng dụng khởi chạy ổn định. Không inject vào app extension hoặc tiến trình hệ thống.

## Lưu ý

- Đây là project mã nguồn; cần chạy GitHub Actions để biên dịch binary.
- Bản v1.3.0 chưa được biên dịch lại và kiểm thử runtime trên thiết bị thật trong môi trường này.
- Bộ lọc QC chỉ là bộ lọc CSS đơn giản, không phải trình chặn quảng cáo toàn diện.
