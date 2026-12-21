<?php
// รหัสผ่านสำหรับแก้ไขอุปกรณ์ (DEVICES_PASSWORD ใน .env) เก็บสถานะ login ใน PHP session
// ต้อง require configs/config.php ก่อน (อ่าน .env)

const AUTH_IDLE_SECONDS = 1800;   // ไม่ได้ใช้งานเกินนี้ต้องใส่รหัสใหม่

function authPassword(): string
{
    return (string) ($_ENV['DEVICES_PASSWORD'] ?? '');
}

function authIsConfigured(): bool
{
    return authPassword() !== '';
}

function authStartSession(): void
{
    if (session_status() === PHP_SESSION_ACTIVE) {
        return;
    }
    // ค่าเริ่มต้นของ PHP คือ 1440 วินาที ซึ่งสั้นกว่า AUTH_IDLE_SECONDS
    ini_set('session.gc_maxlifetime', (string) (AUTH_IDLE_SECONDS * 2));
    ini_set('session.use_strict_mode', '1');
    session_name('PIDSESSID');
    session_set_cookie_params([
        'lifetime' => 0,          // หมดอายุเมื่อปิด browser
        'path' => '/',
        'httponly' => true,
        'samesite' => 'Strict',
    ]);
    session_start();
}

function authIsLoggedIn(): bool
{
    // ไม่มี cookie = ยังไม่ login ไม่ต้องสร้าง session (เช่น ESP32 ที่ส่งผ่าน HTTP)
    if (!authIsConfigured() || empty($_COOKIE['PIDSESSID'])) {
        return false;
    }

    authStartSession();
    $lastActive = $_SESSION['devices_auth_at'] ?? 0;
    if (time() - $lastActive > AUTH_IDLE_SECONDS) {
        unset($_SESSION['devices_auth_at']);
        return false;
    }

    $_SESSION['devices_auth_at'] = time();
    return true;
}

function authLogin(string $password): bool
{
    if (!authIsConfigured() || !hash_equals(authPassword(), $password)) {
        return false;
    }

    authStartSession();
    session_regenerate_id(true);
    $_SESSION['devices_auth_at'] = time();
    return true;
}

function authLogout(): void
{
    if (empty($_COOKIE['PIDSESSID'])) {
        return;
    }
    authStartSession();
    $_SESSION = [];
    session_destroy();
}

// ใช้ใน API: ถ้ายังไม่ login ตอบ error แล้วจบการทำงาน
function authRequireLogin(): void
{
    if (authIsLoggedIn()) {
        return;
    }

    $configured = authIsConfigured();
    http_response_code($configured ? 401 : 403);
    echo json_encode([
        "success" => false,
        "message" => $configured ? "กรุณาใส่รหัสผ่านก่อน" : "ยังไม่ได้ตั้ง DEVICES_PASSWORD ใน .env"
    ], JSON_UNESCAPED_UNICODE);
    exit;
}
