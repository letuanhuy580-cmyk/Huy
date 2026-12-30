# FloatWeb 3.2 — Log Inbox

Thư mục nhận log kiểm tra FloatWeb 3.2 ChatGPT.

## Cách gửi log từ iPhone

1. Mở thư mục `debug-logs/inbox` trên nhánh `logs/floatweb-3.2-inbox`.
2. Chọn **Add file → Upload files**.
3. Chọn file log `.txt` hoặc `.log`. Nếu log quá lớn, nén thành `.zip` rồi tải lên.
4. Đợi GitHub tải xong, nhập mô tả ngắn (ví dụ: `Log lỗi mất phụ đề rời sau khi AirPlay`) rồi chọn **Commit changes** trên chính nhánh này.

## Đặt tên file

Nên dùng dạng:

`YYYY-MM-DD-mo-ta-ngan-session.log`

Ví dụ: `2026-12-30-airplay-mat-sub-roi-session-A9096121.log`

## Trước khi tải lên

- Xóa hoặc che API key, mật khẩu, access token, header Authorization, cookie và URL có chữ ký/token riêng tư.
- Che email, số điện thoại, serial/UDID hoặc thông tin cá nhân nếu có.
- Giữ lại timestamp, event name, error code, captureID, sequence/mediaSequence, trạng thái phát và host/domain cần cho việc chẩn đoán.
- Không cần sửa hay rút gọn log; log đầy đủ thường hữu ích hơn. Có thể gửi nhiều file nếu chúng thuộc các lần thử khác nhau.

## Lưu ý quan trọng

Đây là nhánh chỉ để nhận log, tách khỏi nhánh build `experiment/floatweb-3.2-hls-relay`. Hãy tải log lên nhánh `logs/floatweb-3.2-inbox`; không tải log vào nhánh build hoặc nhánh baseline.

Nhánh baseline `baseline/floatweb-3.2-working-2026-12-30` được giữ tại commit hoạt động ngày 30/12/2026. Không dùng nhánh này để tải log hay thử sửa mã nguồn.
