<?php
require_once __DIR__ . '/../configs/config.php';

$pageTitle = "PID Control";
$subTitle = "Realtime Control Project";

// ค่าสำหรับต่อ MQTT over WebSocket จากหน้าเว็บ (host = เครื่องเดียวกับที่เปิดเว็บ)
// หมายเหตุ: user/pass จะมองเห็นได้ในหน้าเว็บ ถ้าเปิดสู่ internet ควรใช้ user ที่อ่านได้อย่างเดียว
$mqttWebConfig = [
    'port' => (int) ($_ENV['MQTT_WS_PORT'] ?? 9001),
    'user' => $_ENV['MQTT_USER'] ?? '',
    'pass' => $_ENV['MQTT_PASS'] ?? '',
];

// แสดง Relay เฉพาะเมื่อ RELAY_ENABLED=on (ใช้ใน js-home.html และ popup-mqtt-guide.php ด้วย)
$relayEnabled = strtolower(trim($_ENV['RELAY_ENABLED'] ?? '')) === 'on';

// ตัวเลือกอุปกรณ์ในส่วนหัว: แสดงอุปกรณ์ที่กำลังดู + รายการให้สลับ (ถ้ามีมากกว่า 1 ตัว) เติมโดย js-home.html
$headerExtra = <<<'HTML'
<div class="relative ml-4 pl-4 border-l border-stone-200 dark:border-slate-700">
    <button id="device-switch-btn" type="button" onclick="toggleDeviceMenu()"
        class="flex items-center gap-2 px-3 py-1.5 rounded-lg bg-stone-100 dark:bg-slate-800 text-stone-700 dark:text-white">
        <span class="material-icons-outlined text-base text-primary">memory</span>
        <span class="flex flex-col items-start leading-tight">
            <span class="text-[10px] uppercase tracking-wider text-stone-400">กำลังดู</span>
            <span id="device-current" class="text-sm font-bold">-</span>
        </span>
        <span id="device-caret" class="material-icons-outlined text-base hidden">expand_more</span>
    </button>
    <div id="device-menu" class="hidden absolute left-4 top-full mt-1 z-50 min-w-[14rem] max-h-72 overflow-y-auto rounded-lg border border-stone-200 dark:border-slate-700 bg-white dark:bg-slate-900 shadow-xl"></div>
</div>
HTML;
?>

<!DOCTYPE html>
<html class="dark" lang="th">
<?php include("../scripts/ref.html"); ?>
<?php include("../styles/css-default.html"); ?>
<?php include("../styles/css-icon.html"); ?>

<head>
    <title><?php echo $pageTitle ?></title>
</head>

<body class="h-screen flex flex-col overflow-hidden main-container">

    <?php include "../components/header.php"; ?>
    <!-- Main Content -->
    <main class="flex-1 relative overflow-hidden grid-bg bg-[#f5f5f5] dark:bg-canvas-dark">

        <div class="flex items-center w-full p-[3vw]">
            <!-- ==== SETPOINT (SP) ==== -->
            <div
                class="w-[8vw] bg-red-50 boxx dark:bg-red-950 border-2 border-red-400 dark:border-red-900 rounded-2xl p-4 shadow-md dark:shadow-xl dark:shadow-black/50">
                <div class="flex items-center justify-between mb-2">
                    <span class="text-[10px] font-bold text-red-500 dark:text-red-400 uppercase tracking-tight">Setpoint
                        (SP)</span>
                    <span class="material-icons-outlined text-red-400 text-sm">track_changes</span>
                </div>
                <div id="sp" class="text-3xl font-mono font-bold text-red-600 dark:text-red-400">30.24</div>
            </div>
            <div class="arrow-line flex-1"></div>
            <div
                class="w-[2vw] h-[2vw] rounded-full bg-gradient-to-br from-gray-700 via-white to-gray-700 shadow-xl dark:shadow-black/50 border border-gray-400 flex items-center justify-center z-10">
                <span class="text-[0.75vw] font-bold">Σ</span>
            </div>
            <div class="arrow-line flex-1"></div>

            <!-- ==== Error ==== -->
            <div
                class="w-[8vw] bg-orange-50 boxx dark:bg-orange-950 border-2 border-orange-200 dark:border-orange-900 rounded-2xl p-4 shadow-xl dark:shadow-black/50">
                <div class="flex items-center justify-between mb-2">
                    <span
                        class="text-[10px] font-bold text-orange-500 dark:text-orange-100 uppercase tracking-tight">Error
                        (ERR)</span>
                    <span class="material-icons-outlined text-orange-400 text-sm">warning_amber</span>
                </div>
                <div id="error" class="text-3xl font-mono font-bold text-orange-600 dark:text-white">157.24</div>
            </div>
            <div class="arrow-line flex-1">
                <div class="absolute -top-[20vh] left-[1.4145vw] min-h-[40vh] flex flex-col justify-between">
                    <div class="w-[1.4145vw] h-[10vh] max-h-[100px] flex items-center">
                        <div class="arrow-line flex-1"> </div>
                    </div>
                    <div class="w-[1.4145vw] h-[10vh] max-h-[100px] flex items-center">
                        <div class="flex-1"></div>
                    </div>
                    <div class="w-[1.4145vw] h-[10vh] max-h-[100px] flex items-center">
                        <div class="arrow-line flex-1"> </div>
                    </div>
                </div>
                <div class="absolute -top-[15vh] left-[1.4145vw] h-[30vh] max-h-[40vh] flex flex-col">
                    <div class="h-[15vh] flex">
                        <div class="vertical-line flex-1"></div>
                    </div>
                    <div class="h-[15vh] flex">
                        <div class="vertical-line flex-1"></div>
                    </div>
                </div>
                <div class="absolute -top-[0.25vw] left-[1.2vw] bg-stone-400 w-[0.5vw] h-[0.5vw] rounded-full"></div>
            </div>
            <div class="min-h-[40vh] flex gap-[0.25vw]">
                <div class="flex flex-col justify-between">

                    <!-- ==== KP ==== -->
                    <div
                        class="w-[8vw] bg-white boxx dark:bg-white/5 border-2 border-slate-200 dark:border-white/5 rounded-2xl p-4 shadow-xl dark:shadow-black/50">
                        <div class="flex items-center justify-between mb-2">
                            <span
                                class="text-[10px] font-bold text-black-500 dark:text-stone-200 uppercase tracking-tight">KP
                                (PROP)</span>
                            <span
                                class="material-symbols-outlined text-slate-700 dark:text-slate-200 text-sm">settings</span>
                        </div>
                        <div class="flex justify-between">
                            <div id="kp" class="text-3xl font-mono font-bold text-stone-600 dark:text-white">0.00</div>
                            <div class="flex flex-col gap-2 items-end">
                                <div id="multi-kp" class="text-[0.75vw] dark:text-white">x1</div>
                                <input value="kp" type="checkbox" class="allow-checkbox z-10 bg-gray-400" />
                            </div>
                        </div>
                    </div>

                    <!-- ==== KI ==== -->
                    <div
                        class="w-[8vw] bg-white boxx dark:bg-white/5 border-2 border-slate-200 dark:border-white/5 rounded-2xl p-4 shadow-xl dark:shadow-black/50">
                        <div class="flex items-center justify-between mb-2">
                            <span
                                class="text-[10px] font-bold text-black-500 dark:text-stone-200 uppercase tracking-tight">KI
                                (INTEG)</span>
                            <span
                                class="material-symbols-outlined text-slate-700 dark:text-slate-200 text-sm">tune</span>
                        </div>
                        <div class="flex justify-between">
                            <div id="ki" class="text-3xl font-mono font-bold text-stone-600 dark:text-white">0.00</div>
                            <div class="flex flex-col gap-2 items-end">
                                <div id="multi-ki" class="text-[0.75vw] dark:text-white">x1</div>
                                <input value="ki" type="checkbox" class="allow-checkbox z-10 bg-gray-400" />
                            </div>
                        </div>
                    </div>

                    <!-- ==== KD ==== -->
                    <div
                        class="w-[8vw] bg-white boxx dark:bg-white/5 border-2 border-slate-200 dark:border-white/5 rounded-2xl p-4 shadow-xl dark:shadow-black/50">
                        <div class="flex items-center justify-between mb-2">
                            <span
                                class="text-[10px] font-bold text-black-500 dark:text-stone-200 uppercase tracking-tight">KD
                                (DERIV)</span>
                            <span
                                class="material-symbols-outlined text-slate-700 dark:text-slate-200 text-sm">show_chart</span>
                        </div>
                        <div class="flex justify-between">
                            <div id="kd" class="text-3xl font-mono font-bold text-stone-600 dark:text-white">0.00</div>
                            <div class="flex flex-col gap-2 items-end">
                                <div id="multi-kd" class="text-[0.75vw] dark:text-white">x1</div>
                                <input value="kd" type="checkbox" class="allow-checkbox z-10 bg-gray-400" />
                            </div>
                        </div>
                    </div>
                </div>
                <div class="flex flex-col justify-between">
                    <div class="w-[5vw] h-[10vh] max-h-[100px] flex items-center">
                        <div class="arrow-line flex-1"></div>
                    </div>
                    <div class="w-[5vw] h-[10vh] max-h-[100px] flex items-center">
                        <div class="arrow-line flex-1"></div>
                    </div>
                    <div class="w-[5vw] h-[10vh] max-h-[100px] flex items-center">
                        <div class="arrow-line flex-1"></div>
                    </div>
                </div>
                <div
                    class="w-[30vw] flex flex-col bg-white boxx dark:bg-white/5 border-2 border-slate-200 dark:border-white/20 p-[0.5vw] rounded-2xl shadow-xl dark:shadow-black/50">
                    <div class="p-[0.25vw] flex items-center justify-between dark:text-white">
                        <span>Graph</span>
                        <div class="flex items-center gap-2">
                        <button id="btn-resetlogs" onclick="resetLogs()" title="Clear lines in graph (logs in database are kept)"
                            class="text-xs py-0.5 px-2 rounded-lg border border-slate-200 dark:border-white/20 bg-slate-100 dark:bg-slate-800 hover:bg-slate-200 dark:hover:bg-slate-700 dark:text-white flex items-center gap-1 transition-colors">
                            <span class="material-icons-outlined text-sm">restart_alt</span>
                            Reset
                        </button>
                        <select id="chart-window"
                            class="text-xs py-0.5 pl-2 pr-7 rounded-lg border border-slate-200 dark:border-white/20 bg-white dark:bg-slate-800 dark:text-white">
                            <option value="30">30 sec</option>
                            <option value="60">1 min</option>
                            <option value="300">5 min</option>
                            <option value="900">15 min</option>
                            <option value="1800">30 min</option>
                            <option value="3600">1 hour</option>
                            <option value="21600">6 hours</option>
                            <option value="86400">24 hours</option>
                        </select>
                        </div>
                    </div>
                    <div class="flex-1">
                        <canvas id="chart"></canvas>
                    </div>
                </div>
            </div>
            <div class="arrow-line flex-1"></div>

            <!-- ==== MV ==== -->
            <div
                class="w-[8vw] boxx bg-green-50 dark:bg-green-950 border-2 border-green-200 dark:border-green-900 rounded-2xl p-4 z-10 shadow-xl dark:shadow-black/50">
                <div class="flex items-center justify-between mb-2">
                    <span
                        class="text-[10px] font-bold text-green-500 dark:text-white-400 uppercase tracking-tight">MV</span>
                    <span class="material-icons-outlined text-green-400 text-sm">track_changes</span>
                </div>
                <div id="mv" class="text-3xl font-mono font-bold text-stone-600 dark:text-white">0.00</div>
            </div>
            <div class="arrow-line flex-1"></div>
            <div class="relative w-[2vw] h-[2vw] rounded-full bg-gradient-to-br from-gray-700 via-white to-gray-700 shadow-xl dark:shadow-black/50 border border-gray-400 flex items-center justify-center z-10">
                <span class="text-[0.75vw] font-bold">Σ</span>

                <?php if ($relayEnabled): ?>
                <!-- ==== RELAY (อยู่บนปลายเส้นแนวตั้งที่ชี้ลงเข้า Σ: เส้นสูง 10vh จากกึ่งกลาง สูงสุด 100px) ==== -->
                <div class="absolute left-1/2 -translate-x-1/2 bottom-[calc(50%_+_min(10vh,100px))] z-10">
                    <div
                        class="w-[8vw] boxx bg-amber-50 dark:bg-amber-950 border-2 border-amber-200 dark:border-amber-900 rounded-2xl p-4 shadow-xl dark:shadow-black/50">
                        <div class="flex items-center justify-between mb-2">
                            <span
                                class="text-[10px] font-bold text-amber-500 dark:text-white-400 uppercase tracking-tight">Relay</span>
                            <span class="material-icons-outlined text-amber-400 text-sm">electrical_services</span>
                        </div>
                        <div class="flex justify-between">
                            <div id="relay" class="text-3xl font-mono font-bold text-stone-600 dark:text-white">0.00</div>
                            <div class="flex flex-col gap-2 items-end justify-end">
                                <input value="relay" type="checkbox" class="allow-checkbox z-10 bg-gray-400" />
                            </div>
                        </div>
                    </div>
                </div>
                <?php endif; ?>
                <!-- เส้นด้านบน (กราฟ -> Σ) แสดงเฉพาะเมื่อเปิด Relay แต่คงช่องว่างไว้ให้เส้นด้านล่างอยู่ที่เดิม -->
                <div class="absolute right-[1vw] flex flex-col justify-between">
                    <div class="w-[14.856vw] h-[10vh] max-h-[100px] flex items-center">
                        <div class="<?php echo $relayEnabled ? 'horizontal-line ' : ''; ?>flex-1"></div>
                    </div>
                    <div class="w-[14.856vw] h-[10vh] max-h-[100px] flex items-center">
                        <div class="flex-1"></div>
                    </div>
                    <div class="w-[14.856vw] h-[10vh] max-h-[100px] flex items-center">
                        <div class="horizontal-line flex-1"></div>
                    </div>
                </div>
                <div class="absolute h-[20vh] max-h-[200px] flex flex-col justify-between">
                    <div class="h-[7vh] flex">
                        <div class="<?php echo $relayEnabled ? 'vertical-line arrow-down ' : ''; ?>flex-1"></div>
                    </div>
                    <div class="h-[7vh] flex">
                        <div class="vertical-line arrow-up flex-1"></div>
                    </div>
                </div>
            </div>
            <div class="arrow-line flex-1"></div>
            <div class="w-[2vw] h-[2vw] relative text-[2vw] flex justify-center items-center shadow-sm z-10">
                <span class="text-[0.5vw] font-bold dark:text-white">Output</span>
            </div>
            <div class="arrow-line flex-1"></div>

        </div>
        <!-- เส้นโยงกลับ -->
        <div class="feedback-line"></div>

        <!-- ==== PROCESS (PV) ==== -->
        <div class="absolute right-[42.01%] top-[63%]">
            <div
                class="w-[8vw] bg-blue-50 boxx dark:bg-blue-950 border-2 border-blue-200 dark:border-blue-900 rounded-2xl p-4 z-10 shadow-xl dark:shadow-black/50">
                <div class="flex items-center justify-between mb-2">
                    <span class="text-[10px] font-bold text-blue-500 dark:text-blue-50 uppercase tracking-tight">PROCESS
                        (PV)</span>
                    <span class="material-icons-outlined text-blue-400 text-sm">track_changes</span>
                </div>
                <div id="pv" class="text-3xl font-mono font-bold text-blue-950 dark:text-white">0</div>
            </div>
        </div>

        <!-- ==== Floating box ==== -->
        <div class="absolute bottom-6 left-6 flex items-center gap-3">
            <div class="bg-white box rounded-xl p-4 border border-stone-400 dark:shadow-black/50 min-w-[280px]">
                <div class="flex items-center justify-between mb-3">
                    <div class="flex items-center gap-2">
                        <span class="material-icons-outlined text-xl text-slate-400 dark:text-white">sensors</span>
                        <span
                            class="text-[10px] font-bold uppercase tracking-wider text-slate-500 dark:text-white">Connectivity</span>
                    </div>
                    <div class="flex items-center gap-1">
                        <div id="is_status" class="w-2 h-2 rounded-full bg-green-500"></div>
                        <span id="is_connect" class="text-[10px] font-medium text-slate-400 dark:text-white">-</span>
                    </div>
                </div>
                <div class="grid grid-cols-2 gap-2 mb-3">
                    <div
                        class="bg-slate-50 export-btn dark:bg-slate-800/50 rounded-lg p-2 flex items-center justify-between">
                        <span class="text-[0.75vw] font-mono dark:text-white">IOT</span>
                        <span class="w-1.5 h-1.5 rounded-full bg-green-300 dark:text-white"></span>
                    </div>
                    <div
                        class="bg-slate-50 export-btn dark:bg-slate-800/50 rounded-lg p-2 flex items-center justify-between">
                        <span class="text-[0.75vw] font-mono dark:text-white">USB</span>
                        <span class="w-1.5 h-1.5 rounded-full bg-slate-300 dark:bg-white"></span>
                    </div>
                </div>
            </div>
        </div>
        <div class="absolute bottom-6 right-6 flex flex-col gap-3">
            <a href="devices.php" class="export-btn">
                <span class="material-icons-outlined text-purple-400 text-lg">devices</span>
                <span class="export-btn__label">Devices</span>
            </a>

            <button class="export-btn" onclick="showPopup('popup-mqtt-guide')">
                <span class="material-icons-outlined text-orange-400 text-lg">hub</span>
                <span class="export-btn__label">MQTT Guide</span>
            </button>

            <button class="export-btn" onclick="exportLogs('csv')">
                <span class="material-icons-outlined text-blue-400 text-lg">description</span>
                <span class="export-btn__label">CSV Report</span>
            </button>

            <button class="export-btn" onclick="exportLogs('xlsx')">
                <span class="material-icons-outlined text-green-400 text-lg">grid_on</span>
                <span class="export-btn__label">Excel Data</span>
            </button>
        </div>
    </main>

    <?php include "../components/popup-mqtt-guide.php"; ?>
    <?php include "../components/footer.php"; ?>
    <?php include "../scripts/js.html"; ?>
    <script src="https://cdn.jsdelivr.net/npm/mqtt@5/dist/mqtt.min.js"></script>
    <script src="https://cdn.jsdelivr.net/npm/xlsx@0.18.5/dist/xlsx.full.min.js"></script>
    <script>const MQTT_CONFIG = <?php echo json_encode($mqttWebConfig); ?>;</script>
    <?php include "../scripts/js-home.html"; ?>


</body>

</html>