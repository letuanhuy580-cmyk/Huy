# FloatingBrowser Universal — build bằng iPhone, không cần máy tính

## Mục tiêu

Tạo `FloatingBrowser.dylib` để dùng lại khi inject vào các IPA tương thích khác nhau. Mã nguồn hiện có runtime guard bỏ qua app extension và một số tiến trình hệ thống. Đây là thư viện được biên dịch một lần, sau đó có thể chọn lại trong Feather cho từng IPA; không có nghĩa bảo đảm chạy trên mọi ứng dụng.

## Không cần cài a-Shell

Project đã có GitHub Actions workflow tại `.github/workflows/build.yml`. GitHub sẽ dùng máy chủ macOS trên cloud để chạy Theos và tạo artifact. Anh thao tác bằng Safari trên iPhone.

## Các bước trên iPhone

1. Mở https://github.com và đăng nhập/tạo tài khoản.
2. Tạo repository mới, nên chọn **Private**.
3. Giải nén ZIP này trong ứng dụng Tệp (Files) của iPhone.
4. Trên repository, dùng **Add file → Upload files** và tải các file nguồn ở thư mục gốc project lên (Tweak.xm, Makefile, control, FloatingBrowser.plist, Makefile.deb, README_VI.md, BUILD_STATUS.txt). Không cần tải thư mục project lồng thêm một tầng.
5. Tạo workflow: chọn **Add file → Create new file**, đặt tên file chính xác là `.github/workflows/build.yml`. Mở `BUILD_WORKFLOW_COPY.txt` trong Files, sao chép toàn bộ nội dung, dán vào file mới trên GitHub rồi **Commit changes**. (GitHub sẽ tự tạo các thư mục `.github/workflows`.)
6. Mở tab **Actions** của repository. Chọn workflow **Build FloatingBrowser dylib**. Nếu workflow chưa hiện, tải lại trang sau khi commit.
7. Chọn **Run workflow → Run workflow**. Mở lần chạy mới nhất và đợi đến khi trạng thái hoàn tất.
8. Trong trang chạy workflow, mở **Artifacts**, tải `FloatingBrowser-dylib.zip`, rồi giải nén trong Files. Bên trong phải có `FloatingBrowser.dylib`.
9. Mở Feather, import IPA đích và trong phần chỉnh sửa/tweak injection, thêm `FloatingBrowser.dylib`; sau đó ký lại bằng certificate của anh và cài bản IPA đã xử lý.

## Quan trọng về bảo mật

- Chỉ đưa **mã nguồn** vào GitHub. Không tải `.p12`, `.mobileprovision`, mật khẩu chứng chỉ, IPA riêng tư hoặc dữ liệu cá nhân lên repository hay GitHub Actions.
- Repository Private được khuyến nghị để giữ source riêng tư.
- Workflow chỉ biên dịch dylib; không ký IPA và không tự inject vào ứng dụng.
- Feather có hỗ trợ inject `.dylib`/`.deb` bằng Ellekit trên iOS 16+ theo tài liệu dự án; cần certificate pair hợp lệ.

## Giới hạn tương thích

- Cấu hình biên dịch đang đặt `arm64 arm64e` và deployment target iOS 14.0. Build thành công không đồng nghĩa mọi IPA sẽ chạy được.
- Một số ứng dụng/game có thể xung đột với overlay, giới hạn WebKit, có cấu trúc app đặc biệt hoặc tự bảo vệ tiến trình.
- Hãy thử trên một IPA thử nghiệm/ứng dụng không quan trọng trước. Không dùng bản inject trên ứng dụng chứa dữ liệu quan trọng cho đến khi đã kiểm tra.
- Chưa có xác nhận runtime trên iPhone 12 Pro Max iOS 26.5. Cần kiểm tra log nếu app crash hoặc dylib không được nạp.

## Nếu GitHub báo build failed

Mở lần chạy đỏ trong Actions → mở bước lỗi → chụp màn hình phần log lỗi gửi lại. Đừng gửi certificate, private key hoặc mật khẩu.

## Trạng thái hiện tại

Đây là source project có workflow build cloud. Chưa có binary `.dylib` được biên dịch và chưa thử thực tế trên thiết bị.
