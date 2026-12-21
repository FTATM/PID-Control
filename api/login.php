<?php
// GET  = เช็กสถานะ login
// POST = login ด้วย {"password":"..."}
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');

require_once __DIR__ . '/../configs/config.php';
require_once __DIR__ . '/../services/auth.php';

$method = $_SERVER['REQUEST_METHOD'];

if ($method === 'GET') {
    $loggedIn = authIsLoggedIn();
} elseif ($method === 'POST') {
    if (!authIsConfigured()) {
        authRequireLogin();   // ตอบ 403 แล้วจบ
    }

    $data = json_decode(file_get_contents("php://input"), true);
    $password = is_array($data) ? ($data['password'] ?? '') : '';

    if (!is_string($password) || !authLogin($password)) {
        sleep(2);   // หน่วงให้เดารหัสได้ช้าลง
        http_response_code(401);
        echo json_encode(["success" => false, "message" => "รหัสผ่านไม่ถูกต้อง"], JSON_UNESCAPED_UNICODE);
        exit;
    }
    $loggedIn = true;
} else {
    http_response_code(405);
    echo json_encode(["success" => false, "message" => "Method not allowed"]);
    exit;
}

echo json_encode([
    "success" => true,
    "configured" => authIsConfigured(),
    "logged_in" => $loggedIn,
    // ค่าต่อ MQTT over WebSocket (ใช้ส่งคำสั่ง Reset WiFi) ส่งให้เฉพาะคนที่ login แล้ว
    "mqtt" => $loggedIn ? [
        'port' => (int) ($_ENV['MQTT_WS_PORT'] ?? 9001),
        'user' => $_ENV['MQTT_USER'] ?? '',
        'pass' => $_ENV['MQTT_PASS'] ?? '',
    ] : null
]);
