# Xiao Audio Stage 🎵🎛️

Phần mềm phát nhạc sân khấu, âm thanh sự kiện và biểu diễn trực tiếp chuyên nghiệp dành cho macOS và Windows.

---

## 🌟 Tính Năng Nổi Bật

- **Bàn phím ma trận sân khấu trực quan**:
  - Hàng 1: Phím số `1` → `0`
  - Hàng 2: Phím chữ `Q` → `P`
  - Hàng 3: Phím chữ `A` → `L`
  - Hàng 4: Phím chữ `Z` → `M`
  - Chống lặp phím khi giữ đè (`Key Repeat Prevention`), không spawn orphan audio nodes.
- **Tự động co giãn theo chiều ngang**: Các hàng có ít hơn 10 bài sẽ tự động giãn đều lấp đầy toàn bộ cửa sổ ứng dụng.
- **Kéo & thả (Drag and Drop)**: Hỗ trợ kéo thả bài nhạc trực tiếp từ Finder / File Explorer hoặc kéo thả sắp xếp lại vị trí giữa các hàng.
- **Bộ công cụ cắt nhạc tích hợp (Audio Trimmer)**:
  - Cắt đầu & đuôi (giữ lại đoạn giữa).
  - Cắt bỏ đoạn giữa (tự động ghép nối đầu và đuôi).
  - Kéo thả mốc trực tiếp trên dạng sóng với nghe thử trước (`preview`).
  - Hỗ trợ hoàn tác / làm lại nhiều bước (`⌘Z` / `⌘⇧Z`).
- **Lưu trữ Sound Set thông minh (`.xas`)**:
  - Lưu và mở tệp định dạng `.xas`.
  - Phím tắt `⌘S` tự động ghi đè tệp đã mở mà không hỏi lại đường dẫn.
  - Lưu toàn bộ cấu hình âm thanh, tên set, màu sắc, chế độ solo/overlap, fade in/out.
- **Giao diện hiện đại phong cách Apple Native Liquid Glass**:
  - Menubar ứng dụng chuẩn Desktop: `Tệp ▾`, `Phát nhạc ▾`, `Giao diện ▾`.
  - Hỗ trợ Chế độ Sáng (`Light Mode`) và Chế độ Tối (`Dark Mode`).
  - Hỗ trợ Đa ngôn ngữ: Tiếng Việt và English.
  - Không viền cứng kiểu AI, vuốt cạnh mềm mại, bảng thông báo căn giữa in-app hiện đại.

---

## 🚀 Hướng Dẫn Cài Đặt & Phát Triển

### Yêu cầu môi trường
- **Node.js** >= 18
- **Rust & Cargo** >= 1.75 (dùng cho Tauri)

### Cài đặt dependencies
```bash
npm install
```

### Chạy chế độ Web Dev
```bash
npm run dev
```
Truy cập tại `http://localhost:5173`.

### Chạy ứng dụng Desktop (Tauri Dev)
```bash
npm run tauri:dev
```

---

## 📦 Hướng Dẫn Đóng Gói (Build)

### 1. Đóng gói cho macOS (`.app` và `.dmg`)
Chạy lệnh sau trên máy Mac:
```bash
npm run tauri:build
```
File đóng gói hoàn tất sẽ nằm tại thư mục:
`src-tauri/target/release/bundle/dmg/` (File cài đặt `.dmg`)
`src-tauri/target/release/bundle/macos/` (File ứng dụng `.app`)

### 2. Đóng gói cho Windows (`.exe` và `.msi`)
- **Cách 1: Sử dụng GitHub Actions (Khuyên dùng)**
  Dự án đã tích hợp sẵn workflow tại `.github/workflows/build.yml`. Mỗi khi bạn push code lên GitHub hoặc tạo tag (vd: `v1.0.0`), GitHub Actions sẽ tự động biên dịch và tạo file cài đặt cho cả **macOS (.dmg)** và **Windows (.exe / .msi)** trong phần GitHub Releases.

- **Cách 2: Đóng gói trực tiếp trên Windows**
  Clone dự án về máy tính Windows (đã cài Node.js và Rust), chạy:
  ```cmd
  npm install
  npm run tauri:build
  ```
  File đóng gói sẽ nằm tại `src-tauri/target/release/bundle/nsis/` (File setup `.exe`).
