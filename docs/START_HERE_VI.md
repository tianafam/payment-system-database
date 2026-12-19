# Hướng dẫn chạy Payment System Database Project (Tiếng Việt)

## Bạn đang xây dựng cái gì?

Đây là **database project mô phỏng**, không phải app thanh toán thật. Dự án thể hiện kỹ năng **SQL, relational modelling, data integrity, transactions, audit, reconciliation**. Trong portfolio, bạn có thể giải thích như một Business Analyst/Data Analyst: đâu là vấn đề nghiệp vụ, quy tắc để tránh ghi nhận sai tiền, mô hình dữ liệu, cách kiểm tra và những insights có thể rút ra.

## Công cụ cần cài

- **Docker Desktop** (đã bật và đăng nhập nếu cần).
- **VS Code** hoặc một trình soạn thảo văn bản để mở SQL files.
- **DBeaver hoặc pgAdmin** (tuỳ chọn, để xem bảng và chạy SQL trực quan).

## Các bước trên Windows

1. Giải nén ZIP vào thư mục bạn chọn, ví dụ `Documents/Payment-System-Database-Portfolio`.
2. Mở thư mục đó trong File Explorer, nhấp thanh địa chỉ, gõ `powershell` rồi nhấn Enter.
3. Chạy:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\setup.ps1
   ```

4. Nếu Docker Desktop chưa chạy, mở Docker Desktop rồi thực hiện lại.
5. Khi script chạy, bạn sẽ thấy thông báo của các câu lệnh SQL và cuối cùng `PASS:` từ test script, rồi `Done.`. **Chỉ khi chạy thực tế và thấy PASS thì mới ghi rằng database tests đã pass.**

## Cách kết nối database trong DBeaver/pgAdmin

| Setting | Value |
|---|---|
| Host | localhost |
| Port | 5435 |
| Database | payment_demo |
| Username | demo |
| Password | demo_only_local_password |
| Schema | payment_demo |

Lưu ý: tài khoản này chỉ dùng trên máy cá nhân và port chỉ bind tới `127.0.0.1`, không phù hợp để đưa lên production.

## Chạy 3 câu SQL đầu tiên

```sql
SET search_path TO payment_demo, public;

-- 1. Xem các order và trạng thái
SELECT order_number, amount_minor / 100.0 AS amount_aud, status FROM orders;

-- 2. Xem lịch sử thanh toán thất bại rồi thử lại
SELECT p.payment_id, a.attempt_number, a.status, a.failure_code
FROM payment_attempts a JOIN payments p ON p.payment_id = a.payment_id
ORDER BY p.payment_id, a.attempt_number;

-- 3. Tìm sự khác biệt giữa database nội bộ và báo cáo payment provider
SELECT * FROM v_payment_reconciliation
WHERE reconciliation_status <> 'MATCHED';
```

## Khi muốn đưa lên GitHub

- Tạo repository riêng, ví dụ `payment-system-database-sql`.
- Upload **nội dung thư mục đã giải nén**, không phải chỉ nguyên file ZIP.
- Không upload mật khẩu thật, `.env`, tài khoản payment, dữ liệu khách hàng, hay thông tin thẻ thật.
- Gắn `README.md` làm trang giới thiệu ở root repository.
- Chụp hình kết quả chạy các query và tests (nếu bạn đã chạy) và thêm vào `screenshots/`, rồi dẫn link trong README.
- Chỉ nói đã chạy test nếu bạn thực sự thấy kết quả `PASS`.

## Ý tưởng để làm project mạnh hơn

1. Tạo dashboard Power BI từ các views: payment success rate, refund amounts, reconciliation exceptions.
2. Viết data dictionary và giải thích từng entity, PK/FK, business rules.
3. Thiết kế thêm sequence diagram cho quá trình `begin_payment → record_payment_attempt → ledger`.
4. Bổ sung 2-session concurrency tests khi bạn đã quen PostgreSQL.

## Điểm phải nêu rõ với recruiter

Đây là một **self-directed database project** sử dụng dữ liệu synthetic. Nó chứng minh năng lực thiết kế mô hình, SQL và kiểm soát dữ liệu, **không có bằng chứng xử lý tiền thực tế hoặc triển khai hệ thống production**.
