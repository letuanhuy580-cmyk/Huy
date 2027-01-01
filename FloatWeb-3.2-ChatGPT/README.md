# FloatWeb 3.2 — ChatGPT

FloatWeb là trình duyệt iOS có hỗ trợ phát video lên TV qua AirPlay. Đây là bản thử nghiệm; việc biên dịch thành công không đồng nghĩa mọi website hoặc mọi receiver đều hoạt động ổn định.

## Tải ứng dụng

- **Tải IPA mới nhất:** https://github.com/letuanhuy580-cmyk/Huy/releases/latest/download/FloatWeb-3.2-ChatGPT-unsigned.ipa
- **Xem các bản phát hành:** https://github.com/letuanhuy580-cmyk/Huy/releases
- **Mã nguồn FloatWeb 3.2:** https://github.com/letuanhuy580-cmyk/Huy/tree/experiment/floatweb-3.2-hls-relay/FloatWeb-3.2-ChatGPT

IPA là bản unsigned; người dùng cần tự ký bằng công cụ và chứng chỉ phù hợp trước khi cài đặt. Không chia sẻ chứng chỉ ký hoặc thông tin tài khoản.

## Cách truyền video lên TV

1. Mở website và phát video.
2. Chạm nút AirPlay trong trình phát của website. FloatWeb sẽ mở khung phát video.
3. Trong khung phát của FloatWeb, chạm **nút AirPlay ở bên trái** rồi chọn TV.
4. Giữ FloatWeb mở trong lúc dùng chế độ truyền qua iPhone.

### Khi AirPlay bị ngắt

Website có thể thay đổi player, codec và cách phân phối video mà không báo trước. Vì vậy FloatWeb không thể đảm bảo luồng AirPlay native luôn ổn định trên mọi website và mọi TV.

Khi AirPlay bị ngắt hoặc hình ảnh không tiếp tục phát, phương án dự phòng được khuyến nghị là **Phản chiếu màn hình**:
1. Mở Trung tâm điều khiển trên iPhone.
2. Chọn **Phản chiếu màn hình**.
3. Chọn TV và giữ trang video đang mở trên iPhone.

Phản chiếu màn hình truyền nội dung hiển thị trên iPhone, khác với việc chỉ gửi riêng luồng video tới TV. Chất lượng và độ ổn định còn phụ thuộc mạng Wi-Fi và thiết bị nhận.

## Gửi nhật ký khi gặp lỗi

Để gửi log đầy đủ cho nhà phát triển:

1. Vào **Cài đặt → Chẩn đoán → Nhật ký AirPlay**.
2. Chạm **Chuẩn bị log**. FloatWeb sẽ xóa log cũ, đóng màn hình nhật ký và tải lại trang hiện tại.
3. Phát lại video, thử AirPlay và chờ lỗi xuất hiện hoặc bị ngắt.
4. Mở lại **Nhật ký AirPlay**, chạm **Gửi log**.
5. Chọn nơi chia sẻ tệp `FloatWeb-AirPlay-Diagnostics.log`, sau đó gửi tệp cho nhà phát triển.

Nên chuẩn bị log ngay trước khi tái hiện lỗi. Nếu xóa log sau khi lỗi đã xảy ra, các sự kiện quan trọng trước đó sẽ không còn trong tệp.

## Giới hạn và quyền riêng tư

- Hỗ trợ thực tế phụ thuộc website, codec, firmware TV và receiver AirPlay.
- DRM/FairPlay được bảo vệ không được vượt qua hoặc giải mã.
- Chế độ relay qua iPhone yêu cầu điện thoại và TV có thể liên lạc trong mạng nội bộ; nên giữ FloatWeb ở foreground khi thử.
- Log tập trung vào sự kiện kỹ thuật. Hãy xem lại tệp trước khi chia sẻ và chỉ gửi cho nơi anh tin cậy.
- Build thành công chỉ xác nhận IPA được biên dịch/đóng gói. Cần thử trên thiết bị thật để xác nhận truyền hình và âm thanh.

## Phiên bản

Mã nguồn phát triển nằm ở nhánh `experiment/floatweb-3.2-hls-relay`. Bản tải công khai được đính kèm trong GitHub Releases.
