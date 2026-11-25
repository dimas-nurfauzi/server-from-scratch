# Belajar PR 3: Deploy app, n8n, dan AI lokal

Tujuan PR 3: **invoicing-saas (backend + frontend), n8n, dan LLM lokal jalan
di `sfs-app` lewat HTTPS**, dengan database dan AI yang nggak bisa diakses dari
luar.

Isi:

1. [Gambaran besar](#1-gambaran-besar)
2. [Jalanin dari nol](#2-jalanin-dari-nol)
3. [Cara bikinnya, file per file](#3-cara-bikinnya-file-per-file)
4. [Operasional sehari-hari](#4-operasional-sehari-hari)
5. [Error yang ketemu waktu bikin](#5-error-yang-ketemu-waktu-bikin)
6. [Cek pemahaman](#6-cek-pemahaman)

Alasan tiap keputusan ada di
[decisions/0002](../decisions/0002-deploy.md).

---

## 1. Gambaran besar

```
LAPTOP                                   sfs-app (VM, 4 vCPU, 5 GB)
──────                                   ─────────────────────────────────────────
../invoicing-saas      ┐                 ufw: 22, 80, 443
../invoicing-saas-web  ┘                 ┌──────── Docker Compose (project "stack") ────────┐
        │ make build                     │                                                   │
        ▼                                │  Caddy  :80 :443  ◄── satu-satunya pintu ke luar  │
build/invoicing-saas-<sha>.tar.gz        │    ├─ app.<ip>.sslip.io/          → /srv/web/current (React)
build/web-<sha>/                         │    ├─ app.<ip>.sslip.io/api/*     → app:8080
        │ make deploy (Ansible, SSH)     │    ├─ app.<ip>.sslip.io/actuator/* → 404 (kecuali /health)
        └──────────────────────────────► │    └─ n8n.<ip>.sslip.io/          → n8n:5678
                                         │                                                   │
                                         │  app (Spring Boot) ──┐                            │
                                         │  n8n ────────────────┼──► postgres:5432           │
                                         │                      │     ├─ db invoicing        │
                                         │                      │     └─ db n8n              │
                                         │                      └──► ollama:11434            │
                                         │                            qwen2.5:1.5b (CPU)     │
                                         └───────────────────────────────────────────────────┘
```

Yang perlu dipegang:

- **Cuma Caddy yang buka port.** Postgres, app, n8n, dan Ollama cuma bisa
  diakses dari container lain di jaringan internal Docker, lewat nama service
  (`postgres`, `app`, `ollama`). Docker punya DNS internal sendiri.
- **Kode yang di-deploy = commit terakhir** di repo app, bukan file yang lagi
  lo edit. Versinya ditandai pakai git SHA.
- **Secret nggak pernah ada di git dalam bentuk terbaca.** Disimpan di Ansible
  Vault (terenkripsi), terus ditulis ke `/opt/stack/.env` di server dengan
  permission `600`.

---

## 2. Jalanin dari nol

Syarat di laptop: Multipass, Ansible, Docker, make, jq, openssl, dan repo
`invoicing-saas` + `invoicing-saas-web` di sebelah folder repo ini:

```
~/Documents/Pribadi/
├── invoicing-saas/
├── invoicing-saas-web/
└── server-from-scratch/   ← jalanin semua perintah dari sini
```

```bash
cd ~/Documents/Pribadi/server-from-scratch
```

### Langkah 1: VM

```bash
make up
```

Bikin `sfs-app` dan `sfs-backup`, lalu nulis `ansible/inventory.ini`. Sekitar
2–5 menit (lebih lama kalau image Ubuntu belum ke-cache).

Cek: `make status` → dua VM `Running`.

### Langkah 2: Secret

```bash
make vault
```

Output pertama kali:

```
Created vault password: .../server-from-scratch/.vault_pass (keep it, never commit it)
Created encrypted secrets: .../ansible/group_vars/app/vault.yml
```

Jalanin lagi → nggak ada output (udah ada, nggak dibikin ulang). Target lain
(`ping`, `harden`, `deploy`) otomatis manggil ini, jadi aman kalau lupa.

Cek isinya (kebaca karena lo punya `.vault_pass`):

```bash
cd ansible && ansible-vault view group_vars/app/vault.yml && cd ..
```

### Langkah 3: Hardening

```bash
make harden
```

PR 2. Run pertama banyak `changed`, run kedua `changed=0`.

### Langkah 4: Build

```bash
make build
```

Yang terjadi:

1. Backend: `git archive HEAD` dari `../invoicing-saas` dikirim langsung ke
   `docker build`. Image `invoicing-saas:<sha>` disimpan jadi
   `build/invoicing-saas-<sha>.tar.gz` (~220 MB).
2. Frontend: `git archive HEAD` dari `../invoicing-saas-web` dibongkar ke
   folder sementara, di-build di container `node:24-alpine`, hasilnya ke
   `build/web-<sha>/`.
3. `build/latest.env` dicatat: `APP_VERSION=...` dan `WEB_VERSION=...`.

**Pertama kali sekitar 8 menit** (Maven download semua dependency). Build
berikutnya jauh lebih cepat. Kalau SHA-nya udah pernah di-build, langsung
dilewatin.

Kalau ada perubahan yang belum di-commit, muncul:
`note: ... has uncommitted changes; building HEAD only`.

### Langkah 5: Deploy

```bash
make deploy
```

Urutan yang keliatan di output:

| Task | Pertama kali | Run kedua |
|---|---|---|
| `docker : Install Docker Engine and Compose` | changed | ok |
| `app : Is this backend version already on the server?` | ok | ok |
| `app : Copy the image archive` / `Load the image` | changed | **skipped** |
| `app : Copy the frontend bundle` | changed | ok |
| `app : Write the secrets file / Caddyfile / Compose file` | changed | ok |
| `app : Start the stack` | changed | ok |
| `app : Download the model` | changed (~1 GB) | **skipped** |
| `app : Wait until the backend is ready` | ok | ok |

Run kedua harus `changed=0`.

### Langkah 6: Buka di browser

```bash
make urls
```

```
https://app.10-97-0-216.sslip.io
https://n8n.10-97-0-216.sslip.io
```

(IP lo bisa beda.) Browser bakal bilang **"koneksi tidak aman"**. Itu wajar di
lab: sertifikatnya dari CA internal Caddy, bukan dari Let's Encrypt, karena
lab nggak punya domain publik. Klik *Advanced → Proceed*.

- **App:** daftar tenant baru lewat halaman signup, lalu login.
- **n8n:** pertama kali dibuka, n8n minta lo bikin akun owner.

### Langkah 7: Cek dari laptop

```bash
A=$(make -s urls | head -1)
curl -sk $A/readyz                             # {"status":"UP"}
curl -sk -o /dev/null -w "%{http_code}\n" $A/actuator/prometheus   # 404
curl -sk -o /dev/null -w "%{http_code}\n" $A/api/invoices          # 401 (butuh login)
```

Port yang harus ketutup:

```bash
IP=$(awk '$1=="sfs-app"{sub("ansible_host=","",$2);print $2}' ansible/inventory.ini)
for p in 22 80 443 5432 8080 5678 11434; do timeout 3 bash -c "echo > /dev/tcp/$IP/$p" 2>/dev/null && echo "$p OPEN" || echo "$p closed"; done
```

Hasil yang bener: 22, 80, 443 `OPEN`; 5432, 8080, 5678, 11434 `closed`.

---

## 3. Cara bikinnya, file per file

```
scripts/build.sh                        build dari git HEAD
scripts/vault-init.sh                   bikin password vault + secret acak
ansible/deploy.yml                      playbook deploy (host: app)
ansible/group_vars/app/vars.yml         domain, versi image, model, setting app
ansible/group_vars/app/vault.yml        secret (terenkripsi, di-ignore git)
ansible/group_vars/app/vault.yml.example  bentuk file vault, tanpa secret asli
ansible/roles/docker/                   Docker Engine + Compose
ansible/roles/app/tasks/main.yml        langkah deploy
ansible/roles/app/templates/
  compose.yml.j2                        semua service
  Caddyfile.j2                          routing + HTTPS
  env.j2                                secret → /opt/stack/.env
  10-databases.sh.j2                    bikin database + user per service
```

### `scripts/build.sh`

```bash
git -C "$BACKEND_REPO" archive --format=tar HEAD | docker build -t "invoicing-saas:$app_version" -
```

- `git archive HEAD` bikin file tar dari **commit terakhir**. File yang belum
  di-commit, `target/`, `.env` lokal lo, dan semacamnya nggak ikut.
- `docker build ... -` (tanda minus di akhir) artinya *build context* dibaca
  dari stdin. Jadi Docker nge-build persis isi commit itu.
- Tag pakai SHA 12 karakter (`git rev-parse --short=12 HEAD`). Image yang sama
  selalu punya nama yang sama, dan rollback tinggal sebut SHA lama.

```bash
docker save "invoicing-saas:$app_version" | gzip -1 > "$app_tar.tmp"
mv "$app_tar.tmp" "$app_tar"
```

Tulis ke `.tmp` dulu, baru di-rename. Kalau build kepotong di tengah, nggak ada
file setengah jadi yang dikira udah beres. Pola ini kepakai di banyak tempat.

Frontend di-build di container Node, jadi laptop lo nggak perlu Node, dan
versinya sama di laptop siapa pun. `VITE_API_BASE_URL` dikosongin supaya
browser manggil `/api` di domain yang sama.

### `scripts/vault-init.sh`

1. Kalau `.vault_pass` belum ada, isi dengan 32 byte acak
   (`openssl rand -base64 32`), permission `600` (`umask 077`).
2. Kalau `vault.yml` belum ada, bikin file YAML berisi password acak, lalu
   `ansible-vault encrypt` pakai password tadi. File polosnya dihapus otomatis
   (`trap ... EXIT`).

`ansible.cfg` punya `vault_password_file = ../.vault_pass`, jadi Ansible
otomatis bisa baca vault tanpa nanya password.

**Kenapa `vault.yml` di-ignore git di lab?** Secret lab itu sekali pakai dan
dibikin per laptop. Di production kebalikannya: `vault.yml` terenkripsi
**di-commit** biar tim punya satu sumber, dan password vault disimpan di
password manager.

Variabel di `vars.yml` nunjuk ke variabel vault:

```yaml
jwt_secret: "{{ vault_jwt_secret }}"
```

Pola `vault_` ini konvensi Ansible: dari `vars.yml` keliatan variabel apa aja
yang ada, tanpa harus buka file terenkripsi.

### `group_vars/app/vars.yml`

```yaml
base_domain: "{{ ansible_host | replace('.', '-') }}.sslip.io"
tls_internal: true
```

- **sslip.io**: layanan DNS publik yang ngembaliin IP dari namanya sendiri.
  `app.10-97-0-216.sslip.io` → `10.97.0.216`. Lab dapat nama domain tanpa
  ngedit `/etc/hosts`.
- Di VPS beneran tinggal ganti dua baris: `base_domain: fett.example` dan
  `tls_internal: false`. Role-nya nggak berubah.

Versi image ditulis lengkap (`postgres:17.12-alpine`, bukan `postgres:17`
atau `latest`). Jadi deploy hari ini dan bulan depan hasilnya sama, dan update
itu keputusan yang disengaja.

### Role `docker`

| Task | Kenapa |
|---|---|
| `apt: docker.io, docker-compose-v2, python3-docker` | Paket Ubuntu, jadi ikut security update otomatis. `python3-docker` dibutuhin modul Ansible `community.docker`. |
| `/etc/docker/daemon.json` dengan `max-size: 10m`, `max-file: 3` | Default Docker nyimpen log container tanpa batas. Tanpa ini, disk bisa penuh pelan-pelan. |
| `live-restore: true` | Container tetap jalan waktu Docker-nya di-restart (misalnya pas update paket). |
| `deploy` masuk grup `docker` | ⚠️ Anggota grup `docker` itu **setara root**, karena bisa mount `/` ke container. Cuma user otomasi yang dikasih. |

### Role `app`, langkah demi langkah

**1. `assert` versi.** Kalau `make build` belum pernah jalan, berhenti dengan
pesan jelas, bukan error aneh di tengah.

**2. Kirim image cuma kalau belum ada.**

```yaml
- community.docker.docker_image_info:
    name: "invoicing-saas:{{ app_version }}"
  register: app_image

- when: app_image.images | length == 0
  block:
    - copy: ...      # kirim .tar.gz (~220 MB)
    - docker_image_load: ...
  always:
    - file: state=absent   # hapus .tar.gz di server
```

`block` + `when` = sekelompok task yang jalan bareng kalau syaratnya terpenuhi.
`always` jalan apa pun hasilnya, mirip `finally` di Java. Ini yang bikin run
kedua nggak ngirim 220 MB lagi.

**3. Frontend + symlink `current`.**

```
/opt/stack/web/
├── d1385500f0d3/      versi sekarang
├── 9a1b2c3d4e5f/      versi sebelumnya
└── current -> d1385500f0d3
```

Caddy selalu nge-serve `current`. Ganti versi = ganti symlink, prosesnya
instan. Task terakhir ngapus versi lama, nyisain 3.

**4. Template config.** `.env` permission `0600` milik root. `compose.yml`
nggak berisi secret, cuma `${JWT_SECRET}` dan sejenisnya yang diisi Compose
dari `.env`.

**5. `docker_compose_v2` (= `docker compose up -d`).** Compose cuma bikin ulang
container yang config atau image-nya berubah. Deploy backend versi baru →
cuma container `app` yang restart. Postgres, n8n, dan Ollama nggak kesentuh.

**6. Reload Caddy** kalau `Caddyfile` berubah. `caddy reload` baca ulang config
tanpa mutus koneksi.

**7. Download model Ollama**, cuma kalau `ollama list` belum nyebut model itu.
Model disimpan di volume `ollama`, jadi nggak hilang waktu container dibikin
ulang.

**8. Smoke test.** Ansible manggil
`https://app.<domain>/readyz` dari server, lewat Caddy,
persis kayak browser. Diulang sampai 30× tiap 5 detik. Kalau backend gagal
start (misalnya password database salah), deploy-nya **gagal di sini**, bukan
dianggap sukses.

### `compose.yml.j2`

Inti tiap service:

```yaml
postgres:
  image: postgres:17.12-alpine
  volumes:
    - pgdata:/var/lib/postgresql/data              # data tetap ada walau container dibikin ulang
    - ./postgres-init:/docker-entrypoint-initdb.d:ro
  healthcheck: pg_isready                          # "sehat" = siap nerima koneksi
  mem_limit: 512m                                  # satu service nggak bisa makan RAM yang lain

app:
  image: invoicing-saas:<sha>
  depends_on:
    postgres: { condition: service_healthy }       # tunggu Postgres sehat dulu
  environment:
    DB_URL: jdbc:postgresql://postgres:5432/invoicing   # "postgres" = nama service
    SPRINGDOC_ENABLED: "false"                     # Swagger mati di server
  mem_limit: 768m                                  # JVM pakai 75% dari ini (MaxRAMPercentage)

caddy:
  ports: ["80:80", "443:443", "443:443/udp"]       # CUMA service ini yang punya ports
```

`restart: unless-stopped` di semua service: kalau crash atau VM reboot,
container nyala lagi sendiri.

### Kenapa cuma Caddy yang boleh punya `ports:`

Ini pelajaran paling penting di PR ini. **Port container yang di-publish
nembus ufw.** Docker nulis aturan iptables sendiri yang dicek **sebelum**
aturan ufw. Di lab udah dibuktiin:

```
ufw: nggak ada aturan buat 9999
docker run -p 9999:80 ...
dari laptop: port 9999 OPEN
```

Jadi kalau ada yang nulis `ports: ["5432:5432"]` di Postgres "biar gampang
debug", database lo kebuka ke internet walaupun `ufw status` keliatan aman.
Aturannya: **service internal nggak boleh punya `ports:`.** Kalau perlu akses
dari laptop, pakai SSH tunnel (lihat bagian 4).

### `Caddyfile.j2`

```
{
	local_certs                      # lab: sertifikat dari CA internal Caddy
}

app.<domain> {
	@probes path /livez /readyz
	handle @probes { reverse_proxy app:8080 }          # probe publik
	handle /actuator*     { respond 404 }              # metrics nggak keluar
	handle /api/*     { reverse_proxy app:8080 }
	handle {
		root * /srv/web/current
		try_files {path} /index.html           # route React (/invoices) → index.html
		file_server
	}
}

n8n.<domain> {
	reverse_proxy n8n:5678
}
```

- `handle` dicek berurutan, yang pertama cocok menang.
- ⚠️ Matcher path yang ditulis langsung (`handle /livez /readyz`) cuma nerima
  **satu** path. Path kedua diam-diam diabaikan, dan `/readyz` jatuh ke
  frontend (halaman React, status 200). Pakai named matcher (`@probes path
  ...`). Makanya smoke test ngecek **isi** respons (`"status":"UP"`), bukan
  cuma status 200.
- **Update setelah Paket A1:** actuator di app pindah ke port 8081 (port
  manajemen) yang nggak di-proxy Caddy. Probe publiknya jadi `/livez` dan
  `/readyz` di port 8080. Prometheus nanti scrape `app:8081` dari jaringan
  internal.
- Tanpa `local_certs` dan dengan domain asli, Caddy otomatis minta sertifikat
  Let's Encrypt dan memperpanjangnya sendiri. HTTP → HTTPS juga otomatis (308).
- Header keamanan (HSTS, `nosniff`) ditambah di semua site, dan header
  `Server` dihapus.
- **Kenapa `/actuator` tetap diblokir di Caddy?** Dulu `/actuator/prometheus`
  bisa dibaca semua user tenant yang login. Paket A1 udah benerin di kode
  (port terpisah), tapi blokir di Caddy tetap dipasang sebagai lapis kedua,
  misalnya kalau ada yang rollback ke versi app lama.

### `10-databases.sh.j2`

```sql
CREATE ROLE invoicing LOGIN PASSWORD '${APP_DB_PASSWORD}';
CREATE DATABASE invoicing OWNER invoicing;
CREATE ROLE n8n LOGIN PASSWORD '${N8N_DB_PASSWORD}';
CREATE DATABASE n8n OWNER n8n;
```

Image Postgres ngejalanin semua file di `/docker-entrypoint-initdb.d/`
**cuma sekali, waktu volume datanya masih kosong.** Satu user per service:
kalau password n8n bocor, data invoice tetap aman.

⚠️ Akibatnya: ganti password database di vault **nggak** otomatis ngubah
password di Postgres yang udah jalan. Harus `ALTER ROLE` manual (runbook di
PR 6).

---

## 4. Operasional sehari-hari

| Mau ngapain | Perintah |
|---|---|
| Deploy versi baru | Commit di repo app → `make build` → `make deploy` |
| Rollback | `ls build/` → `make deploy APP_VERSION=<sha lama> WEB_VERSION=<sha lama>` |
| Ganti model AI | Ubah `ollama_model` di `group_vars/app/vars.yml` → `make deploy` |
| Edit secret | `make vault-edit` → `make deploy` (container yang kena di-restart Compose) |
| Isi API key Claude (opsional) | `make vault-edit`, isi `vault_anthropic_api_key` → `make deploy` |
| Liat status container | `make ssh HOST=sfs-app`, lalu `cd /opt/stack && docker compose ps` |
| Liat log | `docker compose logs -f app` (atau `n8n`, `caddy`, `postgres`, `ollama`) |
| Pemakaian RAM/CPU | `docker stats --no-stream` |
| Masuk ke Postgres | `docker compose exec postgres psql -U postgres -d invoicing` |
| Restart satu service | `docker compose restart app` |
| Tes Ollama dari dalam | `docker compose exec ollama ollama run qwen2.5:1.5b "halo"` |

`deploy` udah ada di grup `docker`, jadi `docker` jalan tanpa `sudo` (setelah
login ulang).

**Akses service internal dari laptop:** service di jaringan Docker nggak ada
di `localhost` VM, jadi cara paling gampang adalah `docker compose exec` dari
dalam VM (tabel di atas). Kalau suatu saat butuh dari laptop (misalnya
Grafana di PR 5), caranya: service di-publish **cuma ke localhost VM**
(`ports: ["127.0.0.1:3000:3000"]`, nggak nembus keluar), lalu SSH tunnel:

```bash
ssh -i .ssh/lab_ed25519 -o UserKnownHostsFile=.ssh/known_hosts -N -L 3000:localhost:3000 deploy@<IP>
```

Buka `http://localhost:3000` di laptop.

---

## 5. Error yang ketemu waktu bikin

| Error | Penyebab | Solusi |
|---|---|---|
| `Unsupported parameters for (community.docker.docker_compose_v2) module: wait, wait_timeout` | Collection `community.docker` di laptop versi 3.7, opsi `wait` baru ada di versi lebih baru | Opsinya dihapus. Readiness dicek lewat task `uri` ke `/readyz` |
| `Start the stack` selalu `changed` walaupun nggak ada yang berubah | Versi 3.7 ngitung status "Waiting" (nunggu Postgres sehat) sebagai perubahan | `changed_when` yang ngabaikan aksi `Waiting` |
| `template error ... unexpected '.'` waktu `ansible -a "docker ps --format '{{.Names}}'"` | `{{ }}` dibaca Ansible sebagai Jinja2 | Jangan pakai `--format` Go template lewat Ansible ad-hoc, atau jalanin lewat `make ssh` |
| Browser: "koneksi tidak aman" | Sertifikat dari CA internal Caddy | Wajar di lab |
| Backend nggak siap, deploy gagal di `Wait until the backend is ready` | Biasanya password DB atau `JWT_SECRET` salah | `docker compose logs app` di server |

**Jebakan bind mount satu file (ketemu waktu Paket A1).** Awalnya compose
nge-mount `./Caddyfile:/etc/caddy/Caddyfile`. Ansible ngubah file dengan cara
nulis file baru lalu *rename* (inode baru), sedangkan bind mount satu file
nempel ke inode lama. Akibatnya container terus baca Caddyfile lama, dan
`caddy reload` bilang `config is unchanged`. Solusinya: mount **folder**
(`./caddy:/etc/caddy`). Gejala yang sama bisa kena ke file config apa pun
yang di-mount satu-satu.

Satu kasus pinggir yang perlu diinget: kalau `Caddyfile` berubah tapi deploy
gagal **sebelum** langkah reload Caddy, run berikutnya nggak tahu Caddyfile
pernah berubah. Benerinnya: `docker compose exec caddy caddy reload --config
/etc/caddy/Caddyfile`, atau `docker compose restart caddy`.

### Hasil tes di lab

| Cek | Hasil |
|---|---|
| `make deploy` kedua | `changed=0` ✅ |
| Frontend `/` dan route `/invoices` | 200 ✅ |
| `/readyz` | `{"status":"UP"}` ✅ |
| `/actuator/prometheus` (tanpa dan dengan token) | 404 ✅ |
| `/api/invoices` tanpa token | 401 ✅ |
| Signup tenant → login → `/api/invoices` pakai token | 201 → token → 200 ✅ |
| n8n | 200 ✅ |
| `http://` → `https://` | 308 ✅ |
| Port 5432, 8080, 5678, 11434 dari laptop | Ketutup ✅ |
| Demo `-p 9999` | Kebuka walau ufw nggak ngizinin (makanya aturan "cuma Caddy") |
| Ollama `qwen2.5:1.5b` | ~39 token/detik, 2,5 detik per jawaban pendek |
| Akurasi tes pertama | "@1,5jt" kebaca **15.000.000** ❌ (harusnya 1.500.000) |
| RAM | Ollama 1,4 GB, n8n 400 MB, app 365 MB, Postgres 90 MB, Caddy 16 MB |

Kesalahan "1,5jt" itu bukti kenapa Paket A butuh eval set dan kenapa validator
di app penting. Format JSON-schema bikin **bentuk** output-nya pasti bener,
tapi **isinya** tetap bisa salah.

---

## 6. Cek pemahaman

<details>
<summary>1. Kenapa Postgres nggak boleh punya <code>ports:</code> padahal ufw udah aktif?</summary>

Docker nulis aturan iptables sendiri yang dicek sebelum ufw. Port yang
di-publish container kebuka ke luar walaupun ufw nggak ngizinin. Service
internal cuma boleh diakses lewat jaringan Docker.
</details>

<details>
<summary>2. Kenapa build pakai <code>git archive HEAD</code>, bukan folder repo langsung?</summary>

Biar yang di-deploy persis commit tertentu, bukan file yang lagi diedit.
Versinya bisa dilacak (SHA), dan build yang sama selalu ngasilin hasil yang
sama.
</details>

<details>
<summary>3. Gimana cara rollback, dan kenapa cepat?</summary>

`make deploy APP_VERSION=<sha lama> WEB_VERSION=<sha lama>`. Image lama
masih ada di server (nggak perlu dikirim ulang), dan frontend lama masih ada
di `web/<sha>`. Compose cuma ganti container `app`, symlink `current` dipindah.
</details>

<details>
<summary>4. Kenapa frontend nggak butuh CORS?</summary>

Frontend dan API ada di domain yang sama (`app.<domain>`). Caddy nge-serve
file React dan nerusin `/api/*` ke backend. Buat browser, itu satu origin.
</details>

<details>
<summary>5. Apa yang terjadi kalau password database diganti di vault?</summary>

`.env` berubah, Compose restart container app, tapi Postgres masih pakai
password lama, karena script init cuma jalan sekali waktu volume kosong.
App gagal connect dan deploy gagal di smoke test. Harus `ALTER ROLE` dulu.
</details>

<details>
<summary>6. Kenapa smoke test lewat HTTPS dan Caddy, bukan langsung ke container app?</summary>

Biar yang dites jalur yang sama dengan user: DNS, sertifikat, routing Caddy,
backend, database. Kalau salah satunya rusak, deploy dianggap gagal.
</details>

<details>
<summary>7. Kenapa anggota grup <code>docker</code> dianggap setara root?</summary>

Mereka bisa jalanin container yang me-mount `/` host dan ngubah file apa pun
sebagai root. Makanya cuma user otomasi `deploy` yang dikasih.
</details>

<details>
<summary>8. Model 1.5b salah baca "1,5jt". Apa yang ngelindungin data dari kesalahan kayak gitu?</summary>

Validator di app (cek angka masuk akal, total dihitung kode, retry), eval set
buat ngukur seberapa sering salah, dan review manusia sebelum invoice dikirim.
Itu isi Paket A dan B.
</details>
