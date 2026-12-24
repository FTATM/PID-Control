# PID-Control

ระบบควบคุมและติดตาม PID ของ ESP32 ผ่านหน้าเว็บ (PHP + PostgreSQL + MQTT/Mosquitto) รันด้วย Docker

รายละเอียดเชิงลึก (MQTT topics, ESP32, ค่าใน .env, คำสั่งที่ใช้บ่อย): [`DOCKER.md`](DOCKER.md)

## image ที่ได้จาก GitHub Actions

ทุกครั้งที่ push เข้า `master` หรือสร้าง tag `v*` CI จะ build และ push **สอง image** ไปที่ GitHub Container Registry (รองรับ x86 และ ARM/Raspberry Pi):

| Image | มีอะไรอยู่ข้างใน |
|---|---|
| `ghcr.io/ftatm/pid-control` | เว็บ (PHP/Apache) + `migrate.php` และ MQTT worker (ใช้ image เดียวกัน) |
| `ghcr.io/ftatm/pid-control-mqtt` | Mosquitto broker (MQTT 1883 + WebSocket 9001) |

| ทำอะไร | Tag ของ image |
|---|---|
| push เข้า `master` | `latest` และ `sha-xxxxxxx` |
| `git tag v2.1.0 && git push origin v2.1.0` | `2.1.0` และ `sha-xxxxxxx` |

เซิร์ฟเวอร์จึงไม่ต้องมี source code

## ติดตั้งบนเซิร์ฟเวอร์ (ใช้ image จาก GitHub)

บนเซิร์ฟเวอร์ต้องมีแค่ **3 ไฟล์ในโฟลเดอร์เดียวกัน** (คัดลอกจาก repo): `docker-compose.prod.yml`, `.env.example` และสคริปต์ `deploy.sh` (Linux) หรือ `deploy.ps1` (Windows)

ลำดับ (รันในโฟลเดอร์นั้น):

1. ถ้า package เป็น private ให้ login GHCR ครั้งแรก (Personal Access Token (classic) สิทธิ์ `read:packages`):
   ```bash
   echo "<TOKEN>" | docker login ghcr.io -u <github-user> --password-stdin
   ```
2. คัดลอก `.env.example` เป็น `.env` แล้วตั้ง `DEVICES_PASSWORD` (รหัสสำหรับเพิ่ม/แก้/ลบอุปกรณ์ในหน้า Devices — เว้นว่าง = ดูได้อย่างเดียว) และแก้พอร์ต กล้อง หรือรหัสผ่าน MQTT ตามต้องการ (ไม่ทำก็ได้ สคริปต์สร้าง `.env` ให้ด้วยค่าเริ่มต้น เว็บพอร์ต 8080 แล้วค่อยแก้ทีหลังและรันสคริปต์ซ้ำ)
3. รันสคริปต์:
   ```bash
   bash deploy.sh
   ```
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\deploy.ps1
   ```
   สคริปต์สร้าง `.env`, สุ่มรหัสผ่านฐานข้อมูล (`DB_PASS`), ดึง image, เริ่มระบบ และรอจนเว็บตอบ (migration เสร็จ) — **เก็บ `.env` ไว้ให้ดี** รหัสผ่านฐานข้อมูลอยู่ในไฟล์นี้ที่เดียว
4. เปิด `http://<server>:8080/PID/`
5. เพิ่ม/แก้อุปกรณ์ที่หน้า `http://<server>:8080/PID/pages/devices.php` (ใส่ `DEVICES_PASSWORD`)
6. ให้ ESP32 / PLC ต่อ MQTT ที่ `<server>:1883` (ESP32 ตัวแรก id = 1 ถูกสร้างให้อัตโนมัติ, topic `pid/esp32/1/...`)

ข้อมูล (ฐานข้อมูล PostgreSQL, ข้อความ retain ของ MQTT) อยู่ใน Docker volume (`pgdata`, `mqttdata`) ไม่หายเมื่ออัปเดต image

**แนะนำสำหรับใช้งานจริง:** ตั้ง `MQTT_USER` / `MQTT_PASS` ใน `.env` (และใน firmware ของ ESP32) ไม่งั้นใครก็ต่อ broker ได้ (สคริปต์จะเตือนถ้ายังไม่ได้ตั้ง)
Windows: ถ้า ESP32 ต่อไม่ได้ ให้เปิด firewall พอร์ต 1883, 9001, 8080 (ดู [`DOCKER.md`](DOCKER.md#mqtt-mosquitto))

### อัปเดตเวอร์ชันใหม่

```bash
bash deploy.sh          # Windows: .\deploy.ps1
```

ค่าใน `.env` ไม่ถูกแก้ (เพิ่มให้เฉพาะ key ใหม่ที่ยังไม่มี และเปลี่ยนชื่อ key เดิม `IMAGE_TAG` → `APP_VERSION`) ทำเองโดยไม่ใช้สคริปต์ก็ได้:
`docker compose -f docker-compose.prod.yml pull && docker compose -f docker-compose.prod.yml up -d`

| ตัวเลือก (`deploy.sh` / `deploy.ps1`) | ทำอะไร |
|---|---|
| `--version 2.1.0` / `-Version 2.1.0` | ล็อกเวอร์ชัน (เขียน `APP_VERSION` ใน `.env`, ใส่ `v2.1.0` ก็ได้) — `latest` = กลับไปตาม `master` |
| `--build` / `-Build` | build จาก source ด้วย `docker-compose.yml` แทนการดึง image (ต้อง clone repo) |
| `--down` / `-Down` | เตรียมทุกอย่างให้เสร็จแล้วหยุด container (ข้อมูลยังอยู่) |
| `--refresh-env` / `-RefreshEnv` | จัด `.env` เดิมให้เรียงตาม `.env.example` ล่าสุด ค่าเดิมอยู่ครบ (ไฟล์เก่าสำรองเป็น `.env.bak-<เวลา>` — มีรหัสผ่าน ลบได้เมื่อไม่ใช้) |

ไม่ต้อง `git pull` ไม่ต้องรัน SQL เอง: container `web` รัน `php migrate.php` ให้ทุกครั้งที่เริ่ม (รันเฉพาะ migration ใหม่) ดูผลได้ด้วย
`docker compose -f docker-compose.prod.yml logs web` (ปกติขึ้น `All migrations complete.`)

ย้อนกลับ: `bash deploy.sh --version <เวอร์ชันก่อนหน้า>` (ดู tag ได้ที่หน้า Packages ของ GitHub) — ถ้าเวอร์ชันที่ใหม่กว่าเพิ่ม migration ไปแล้ว ฐานข้อมูลจะยังเป็นโครงสร้างใหม่

### เริ่มใหม่หมด (ลบข้อมูลทั้งหมด)

`docker compose -f docker-compose.prod.yml down -v` ลบ **ทุก volume รวมฐานข้อมูล** ใช้เฉพาะเมื่อไม่มีข้อมูลที่ต้องเก็บ แล้วรันสคริปต์ deploy ใหม่

ถ้าจะเปลี่ยน `DB_PASS` หลังติดตั้งแล้ว ต้องเปลี่ยนในฐานข้อมูลด้วย (`ALTER USER`) หรือเริ่มใหม่หมด เพราะ PostgreSQL ตั้งรหัสผ่านแค่ตอนสร้างครั้งแรก

### เมื่ออัปเดต `docker-compose.prod.yml`

ไฟล์ compose, `.env.example` และสคริปต์ deploy ไม่ได้อยู่ใน image ต้องคัดลอกไฟล์ใหม่จาก repo ไปเองเมื่อมีการเปลี่ยน แล้วรันสคริปต์ deploy ซ้ำ

## รันบนเครื่อง (build เอง, ต้องมี source)

```bash
git clone https://github.com/FTATM/PID-Control.git
cd PID-Control
bash deploy.sh --build        # Windows: .\deploy.ps1 -Build
```

เปิด `http://localhost:8080/PID/` (เปลี่ยนพอร์ตด้วย `WEB_PORT` ใน `.env`)

สคริปต์สร้าง `.env` และสุ่มรหัสผ่านให้ (ทำเอง: `cp .env.example .env`, ตั้ง `DB_PASS` แล้ว `docker compose up -d --build`)
ต่อฐานข้อมูลจาก DBeaver/pgAdmin ได้ที่ `localhost:5433` (`DB_EXPOSE_PORT`) ด้วย `DB_USER` / `DB_PASS` ใน `.env`

## ติดตั้งแบบไม่ใช้ Docker (XAMPP / Apache + PHP + PostgreSQL)

1. วาง source ไว้ใน `htdocs/PID` (ต้องชื่อ `PID` เพราะหน้าเว็บอ้างอิง path `/PID/`) แล้วรัน `composer install` ถ้า `vendor/` ไม่ครบ — PHP ต้องเปิด extension `pgsql`
2. คัดลอก `.env.example` เป็น `.env` แล้วตั้ง `DB_*` ให้ตรงกับ PostgreSQL ในเครื่อง (`DB_HOST`, `DB_PORT` อยู่หมวด InContainer ท้ายไฟล์)
3. สร้างฐานข้อมูลตาม `DB_NAME` และตาราง `migrations` (ครั้งเดียว):
   ```sql
   CREATE TABLE IF NOT EXISTS public.migrations (
       id SERIAL PRIMARY KEY,
       version VARCHAR(255) NOT NULL UNIQUE,
       executed_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
   );
   ```
4. รัน `php migrate.php` ที่โฟลเดอร์โปรเจกต์ (รันซ้ำทุกครั้งหลัง `git pull` ได้ ไม่เสียหาย)
5. ถ้าใช้ MQTT: ต้องมี Mosquitto ที่เปิด MQTT 1883 และ WebSocket 9001 แล้วรัน worker ค้างไว้: `php workers/mqtt_worker.php`
6. เปิด `http://localhost/PID/`

## ออกเวอร์ชัน

```bash
git switch master
git tag v2.2.0 && git push origin v2.2.0     # ได้ image tag 2.2.0 (ทั้งเว็บและ -mqtt)
```

เซิร์ฟเวอร์ที่ตั้ง `APP_VERSION=latest` จะได้เวอร์ชันล่าสุดของ `master` ทุกครั้งที่รันสคริปต์ deploy ส่วนที่ล็อกเวอร์ชันไว้จะไม่เปลี่ยนจนกว่าจะสั่ง `--version` ใหม่

## สำหรับนักพัฒนา: เพิ่ม migration

สร้างไฟล์ใน `database/migrations/` ชื่อ `YYYYMMDD-HHMMSS_ชื่อ.php` (ตัวรันเรียงตามชื่อไฟล์ และจดชื่อไฟล์ที่รันแล้วลงตาราง `migrations`) — ดูตัวอย่างจากไฟล์ที่มีอยู่
