# PPV Photo (`cam-ios-ppv`) — Native Swift iOS App

Ứng dụng chụp ảnh tiến độ **PPV Photo** được xây dựng thuần **Swift / SwiftUI + AVFoundation + CoreGraphics** dành cho iOS (16.0+), kế thừa đầy đủ giao diện và tính năng của bản web `Loading-Container`.

## Tính năng chính
- **Camera thuần AVFoundation (60fps):** Khung ngắm cố định tỉ lệ `2:3` (dọc) / `3:2` (ngang), hỗ trợ chạm lấy nét, đổi ống kính (1x / 0.5x / Camera trước), chuyển hướng Dọc / Ngang.
- **Watermark 100% WYSIWYG (CoreGraphics):** Đóng dấu 2 cột thông tin có bóng mềm + logo PicoPlay tích hợp sẵn offline góc trên-phải.
- **2 chế độ nhập liệu:**
  - `Item`: Hạng mục (`Item`), Tên dự án (`Project`), Thời gian (`Time`).
  - `Loading`: Container / Seal (`Container No`, `Seal No`), Tên dự án (`Project`), `Shipment`, `Package`, Thời gian (`Time`).
- **Ô nhập phóng to (Big Edit Overlay):** Nổi trên khung camera, không bị bàn phím che; riêng Container / Seal hiển thị thẻ nhập đôi.
- **Lưu tối đa 5 cấu hình (Presets):** Lưu/tải nhanh chế độ và toàn bộ trường nhập liệu.
- **Tải ảnh từ Album (1 ảnh hoặc hàng loạt tối đa 60 ảnh):** Đóng dấu tự động, xem trước, duyệt lưới, phóng to vuốt trái/phải, lưu về Thư viện ảnh iOS và Chia sẻ gốc.
- **Thư viện ảnh 3 ngày:** Gom nhóm theo ngày (`Hôm nay`, `Hôm qua`, `dd/MM`), chọn nhiều ảnh để Xoá / Lưu về máy / Chia sẻ.

## Build IPA tự động bằng GitHub Actions
Mỗi khi push lên nhánh `main`, tạo tag `v*`, hoặc chạy thủ công trong tab **Actions**, workflow `.github/workflows/release-ipa.yml` sẽ tự động:
1. Sinh file `.xcodeproj` bằng `XcodeGen` từ `project.yml`.
2. Build bản `Release` cho `iphoneos` (unsigned).
3. Đóng gói `PPVPhoto-iOS.ipa` và đính kèm trực tiếp vào **GitHub Releases**.
