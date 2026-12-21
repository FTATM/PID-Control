<?php
header('Content-Type: application/json; charset=utf-8');

require_once __DIR__ . '/../configs/config.php';
require_once __DIR__ . '/../services/auth.php';

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    http_response_code(405);
    echo json_encode(["success" => false, "message" => "Method not allowed"]);
    exit;
}

authLogout();
echo json_encode(["success" => true]);
