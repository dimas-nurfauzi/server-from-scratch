# Belajar PR 5: Monitoring dan alert

Tujuan PR 5: **server ngasih tahu sendiri kalau ada yang rusak.** Buktinya:
container app dimatiin, alert `AppDown` nyala, app dinyalain lagi, alert-nya
hilang sendiri.

Isi:

1. [Gambaran besar](#1-gambaran-besar)
2. [Jalanin dari nol](#2-jalanin-dari-nol)
3. [Cara bikinnya, file per file](#3-cara-bikinnya-file-per-file)
4. [Operasional sehari-hari](#4-operasional-sehari-hari)
5. [Error yang ketemu waktu bikin](#5-error-yang-ketemu-waktu-bikin)
6. [Cek pemahaman](#6-cek-pemahaman)

Alasan tiap keputusan ada di
[decisions/0004](../decisions/0004-monitoring.md).

---

## 1. Gambaran besar

```
sfs-app                                  sfs-backup (juga jadi server monitoring)
───────                                  ────────────────────────────────────────
node_exporter :9100  ◄─── scrape 30s ─── Prometheus 127.0.0.1:9090
  ├─ CPU, RAM, disk                        ├─ alerts.yml (aturan alert)
  └─ backup.prom (hasil backup)            │
                                           ├─► blackbox exporter 127.0.0.1:9115
Caddy :443  ◄──── HTTPS /readyz ───────────┘     (nyoba buka app kayak user)
                                           │
                                           ├─► Alertmanager 127.0.0.1:9093
                                           │     → Telegram / email (kalau di-set)
                                           └─◄ Grafana 127.0.0.1:3000 (dashboard)

laptop: make monitoring = SSH tunnel → buka localhost:3000 / 9090 / 9093
```

Yang perlu dipegang:

- **Yang ngawasin ada di server lain.** Kalau sfs-app mati, yang harus
  teriak itu server yang masih hidup.
- **Prometheus narik (pull), bukan dikirimin.** Tiap 30 detik dia nanya ke
  tiap target. Target yang nggak jawab = `up == 0`. Itu juga sinyal.
- **Blackbox exporter nyoba app dari luar**, lewat Caddy dan HTTPS, persis
  kayak browser. Satu probe nge-cover DNS, TLS, Caddy, app, dan database
  (karena `/readyz` ngecek Postgres).
- **Alert = query yang hasilnya "ada".** `probe_success == 0` selama 2
  menit → `AppDown`. Alertmanager yang ngurus kirim, ngelompokin, dan
  nahan alert yang dobel.
- **Semua dashboard cuma bisa dibuka dari localhost.** Nggak ada halaman
  login yang kebuka ke internet.

---

## 2. Jalanin dari nol

Syarat: PR 1–4 udah jalan.

```bash
make monitoring-setup   # node_exporter di semua VM, sisanya di sfs-backup
make monitoring         # buka tunnel, biarin terminalnya kebuka
```

Terus buka:

- Grafana: http://localhost:3000 (user `admin`, password: `make grafana-password`)
- Prometheus: http://localhost:9090 → Status → Targets (semua harus UP)
- Alertmanager: http://localhost:9093

Tes alert-nya beneran nyala:

```bash
make alert-test   # matiin app → tunggu AppDown → nyalain → tunggu hilang
make alerts       # alert yang lagi nyala sekarang
```

Biar alert dikirim ke Telegram: bikin bot di @BotFather, ambil chat ID, isi
`alert_telegram_bot_token` dan `alert_telegram_chat_id` (token-nya simpen
di vault: `make vault-edit`, terus rujuk dari `group_vars/backup/vars.yml`),
lalu `make monitoring-setup`.

---

## 3. Cara bikinnya, file per file

### `ansible/monitoring.yml`

Dua play: role `node_exporter` di semua server, role `monitoring` di
sfs-backup.

### Role `node_exporter`

- Paket Ubuntu `prometheus-node-exporter`, setting lewat
  `/etc/default/prometheus-node-exporter` (cara Debian: unit systemd baca
  variabel `ARGS` dari situ).
- `--collector.textfile.directory`: folder tempat `backup-run` dan
  `backup-snapshot` nulis hasilnya. node_exporter tinggal nampilin isi file
  `.prom` di situ.
- `--collector.systemd` cuma buat unit backup, docker, ssh, fail2ban.
- **ufw:** port 9100 cuma dibuka buat IP server monitoring.

### Role `monitoring`

| File | Isinya |
|---|---|
| `prometheus.yml.j2` | target scrape: node_exporter tiap server, probe app & n8n lewat blackbox |
| `alerts.yml.j2` | aturan alert, tiap alert ada link runbook |
| `alertmanager.yml.j2` | ke mana alert dikirim; `HostDown` nahan alert lain di server yang sama |
| `blackbox.yml.j2` | modul `app_ready`: wajib 200 **dan** body ada `"status":"UP"` |
| `default-*.j2` | semua service listen di 127.0.0.1 |
| `grafana.ini.j2` + provisioning | data source Prometheus + dashboard "Stack overview" otomatis |
| `files/stack-dashboard.json` | dashboard: status app/n8n/server, umur backup, CPU, RAM, disk |

Config dicek dulu sebelum dipasang (`validate: promtool check config`,
`promtool check rules`, `amtool check-config`). Config yang salah nggak
pernah nyampe ke service.

Kenapa body-nya dicek, bukan cuma status 200? Kalau route Caddy salah, dia
bakal nge-serve `index.html` React dengan status 200. Probe yang cuma liat
status bakal bilang "UP" padahal API-nya mati.

Kenapa `for: 2m`? Biar satu probe yang gagal (misalnya waktu deploy) nggak
langsung bikin alert. Yang dikirim cuma masalah yang bertahan.

### `scripts/alert-test.sh`

Stop container `app` → nunggu sampai `amtool` nunjukin `AppDown` →
start lagi → nunggu sampai hilang. Kalau script-nya keputus di tengah,
`trap` tetap nyalain app lagi.

---

## 4. Operasional sehari-hari

```bash
make alerts                              # yang lagi nyala
make ssh HOST=sfs-backup
promtool query instant http://127.0.0.1:9090 'probe_success'
promtool query instant http://127.0.0.1:9090 'time() - backup_last_success_timestamp_seconds'
amtool --alertmanager.url=http://127.0.0.1:9093 silence add alertname=AppDown -d 1h -c "maintenance"
```

Silence dipakai waktu maintenance yang direncanain, biar nggak ada alert
palsu.

---

## 5. Error yang ketemu waktu bikin

- **`Could not get lock /var/lib/dpkg/lock-frontend`**: di VM yang baru
  nyala, `unattended-upgrades` lagi jalan. Ditambahin `lock_timeout: 600`
  di task apt yang baru.
- **Grafana download cuma 100–300 KB/s** dari `apt.grafana.com` (paketnya
  400 MB, jadi sekitar 40 menit), padahal image Docker dari Docker Hub
  ~15 MB/s di jaringan yang sama. Cuma kejadian sekali per VM, jadi tetap
  pakai apt. Kalau sfs-backup dibangun ulang, waktu ini ikut kehitung.
- **Metrik backup kosong setelah drill.** sfs-app yang dibangun ulang belum
  pernah backup (drill cuma restore), jadi `backup.prom` belum ada. Ini
  persis kasus yang ditangkep `BackupMetricsMissing`. Hilang setelah
  `make backup`.

### Hasil tes di lab

`make alert-test`: app dimatiin → `AppDown` nyala setelah **155 detik**
(2 menit `for:` + jeda scrape), app dinyalain → hilang setelah **21 detik**.
RAM sfs-backup dengan semua service: ~560 MB kepakai dari 955 MB.

---

## 6. Cek pemahaman

<details>
<summary>1. Kenapa Prometheus nggak dipasang di sfs-app aja, biar simpel?</summary>

Kalau sfs-app mati, Prometheus-nya ikut mati, jadi nggak ada yang ngirim
alert. Yang ngawasin harus ada di luar yang diawasin.
</details>

<details>
<summary>2. Apa bedanya alert <code>BackupFailed</code> dan <code>BackupTooOld</code>?</summary>

`BackupFailed`: backup jalan tapi gagal. `BackupTooOld`: nggak ada backup
sukses selama 26 jam. Ini juga nangkep kasus timer-nya mati dan backup
nggak pernah jalan sama sekali, yang nggak bakal ketangkep `BackupFailed`.
</details>

<details>
<summary>3. Kenapa ada inhibit rule buat <code>HostDown</code>?</summary>

Kalau servernya mati, semua alert lain di server itu juga nyala (app down,
backup telat). Yang penting cuma satu: servernya mati. Inhibit rule nahan
yang lain biar nggak banjir notifikasi.
</details>

<details>
<summary>4. Kenapa port 9100 di sfs-app nggak dibuka buat semua orang?</summary>

node_exporter nampilin banyak info tentang server (versi kernel, mount,
service yang jalan). Info itu berguna buat penyerang. Cukup server
monitoring yang boleh baca.
</details>
