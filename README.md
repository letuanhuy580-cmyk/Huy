# FloatWeb 3.2 — ChatGPT

Trình duyệt iOS có hỗ trợ truyền video lên TV qua AirPlay. Bản phát hành hiện tại là bản thử nghiệm; khả năng hoạt động phụ thuộc website, codec và thiết bị nhận.

## Tải bản mới nhất

**[Tải FloatWeb 3.2 — ChatGPT (IPA unsigned)](https://github.com/letuanhuy580-cmyk/Huy/releases/latest/download/FloatWeb-3.2-ChatGPT-unsigned.ipa)**

[ xem tất cả bản phát hành và ghi chú ](https://github.com/letuanhuy580-cmyk/Huy/releases)

IPA chưa ký, cần tự ký trước khi cài đặt.

## Hướng dẫn nhanh

1. Mở video trên website và chạm nút AirPlay của trình phát.
2. Khi khung phát FloatWeb xuất hiện, chạm nút AirPlay **bên trái** để chọn TV.
3. Nếu luồng AirPlay bị ngắt, mở Trung tâm điều khiển → **Phản chiếu màn hình** → chọn TV. Đây là phương án dự phòng khi player của website thay đổi hoặc không tương thích ổn định.

## Gửi log khi gặp lỗi

Vào **Cài đặt → Chẩn đoán → Nhật ký AirPlay** rồi:

1. Chạm **Chuẩn bị log** để xóa log cũ và tự tải lại trang hiện tại.
2. Phát video, thử AirPlay và chờ lỗi xảy ra.
3. Mở Nhật ký AirPlay, chạm **Gửi log** và chia sẻ tệp `FloatWeb-AirPlay-Diagnostics.log` cho nhà phát triển.

## Mã nguồn

Mã nguồn FloatWeb 3.2 — ChatGPT nằm tại [nhánh thử nghiệm](https://github.com/letuanhuy580-cmyk/Huy/tree/experiment/floatweb-3.2-hls-relay/FloatWeb-3.2-ChatGPT).

Build thành công chỉ xác nhận IPA được biên dịch và đóng gói. Cần kiểm thử trên iPhone và TV thật để xác nhận khả năng truyền video/âm thanh.
