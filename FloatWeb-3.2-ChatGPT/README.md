# FloatWeb 3.2 — HLS relay (experimental)

Đây là nhánh thử nghiệm riêng `experiment/floatweb-3.2-hls-relay` trong repo `letuanhuy580-cmyk/Huy`. Nhánh này dùng nguồn FloatWeb 3.2 trong ZIP và workflow riêng của repo; không cần tạo repository mới.

## Thay đổi chính

- Ghi nhận playlist HLS mà trang đã tải và thử phát bằng AVPlayer của iOS.
- Nếu cần, iPhone phục vụ playlist và các segment cho thiết bị AirPlay qua mạng nội bộ.
- Giữ nguyên phương án tải trực tiếp khi nguồn có URL HTTP(S) phù hợp.
- Không gỡ `disableRemotePlayback`, không bỏ qua chính sách DRM/FairPlay hoặc quyền truy cập của website.
- Video FairPlay được phát hiện và từ chối ngay trong luồng truyền này.
- Sửa lỗi tạm dừng quá sớm: video trang chỉ bị tạm dừng sau khi AVPlayer xác nhận AirPlay đang hoạt động; khi route ngắt hoặc đóng màn truyền, app yêu cầu khôi phục video trang.

## Build

Mở GitHub Actions trong repo `Huy`, chọn workflow **FloatWeb 3.2 HLS Relay (Experimental)**. Workflow tạo artifact `FloatWeb-iOS-unsigned-IPA` để ký bằng ESign.

## Kiểm thử

1. iPhone và TV cùng mạng Wi-Fi.
2. Mở video và phát vài giây để app nhận playlist.
3. Mở menu FloatWeb → **Truyền video lên TV**.
4. Chọn TV bằng nút AirPlay trong màn hình truyền.
5. Kiểm tra hình, tiếng và log `cast.*` trong Nhật ký AirPlay.

## Giới hạn cần biết

- Đây là bản thử nghiệm; ZIP ban đầu chưa được xác nhận biên dịch và chưa được thử trên iPhone/TV thật.
- HLS relay có thể bị máy chủ từ chối (ví dụ HTTP 401/403) nếu URL hết hạn hoặc yêu cầu xác thực/ngữ cảnh mà app không có. Mã không cố vượt qua các kiểm soát đó.
- DRM/FairPlay không được hỗ trợ.
- Khi truyền qua iPhone, cần giữ FloatWeb mở và thiết bị trong cùng mạng nội bộ.
- Thành công của CI chỉ xác nhận biên dịch/đóng gói IPA; cần thử trên iPhone và TV để xác nhận AirPlay thực tế.
