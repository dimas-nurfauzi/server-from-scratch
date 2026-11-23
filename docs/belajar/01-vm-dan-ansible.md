# Belajar PR 1: VM, SSH, dan Ansible dari nol

Tujuan PR 1 cuma satu: **dari laptop, Ansible bisa masuk ke dua server sebagai
user `deploy`.** Semua PR berikutnya (hardening, deploy, backup, monitoring)
berdiri di atas ini.

Tutorial ini dibagi tiga:

1. **Manual dulu.** Lo kerjain sendiri pakai tangan, satu VM percobaan, tanpa
   script. Biar lo ngerti apa yang sebenarnya terjadi.
2. **Bedah file.** Liat gimana tiap langkah manual itu dijadiin kode di repo.
3. **Cek pemahaman.** Pertanyaan yang mungkin muncul di interview.

Semua command dijalanin di **laptop** (prompt `dimas@...`), kecuali ditulis
"di dalam VM".

---

## Peta: siapa ngapain

```
LAPTOP (control node)                         VM (managed node)
─────────────────────                         ─────────────────
multipass  ── bikin VM ───────────────────►   Ubuntu 24.04 kosong
cloud-init ── instruksi boot pertama ─────►   user deploy + public key
ssh        ── login pakai private key ────►   sshd ngecek authorized_keys
ansible    ── ssh + jalanin python ───────►   python3 → balas "pong"
```

| Alat | Analogi | Kerjanya |
|---|---|---|
| **Multipass** | Provider VPS mini (kayak Hetzner, tapi di laptop) | Bikin, nyalain, matiin, hapus VM |
| **cloud-init** | Form "SSH key" waktu lo order VPS | Jalan **sekali** pas boot pertama: bikin user, pasang key |
| **SSH** | Pintu + kunci | Jalur masuk ke server |
| **Ansible** | Tukang yang bawa daftar kerjaan | Masuk lewat SSH, ngatur isi server sesuai kode |

Kenapa dipisah gitu? Karena di VPS beneran, Multipass + cloud-init digantiin
dashboard provider, sedangkan **SSH dan Ansible tetap sama persis**. Jadi
semua yang lo pelajari dari PR 2 ke atas langsung kepakai di server asli.

---

## Bagian 1: Manual dulu

Kita bikin satu VM percobaan namanya `coba`. VM `sfs-app` dan `sfs-backup`
nggak disentuh.

Kerjain di folder sementara:

```bash
mkdir -p ~/lab-manual && cd ~/lab-manual
```

### Langkah 1: bikin VM polos

```bash
multipass launch 24.04 --name coba --cpus 1 --memory 1G --disk 5G
```

```bash
multipass list
```

Lo dapat VM dengan status `Running` dan sebuah IP (misalnya `10.97.0.50`).
Coba masuk:

```bash
multipass shell coba
```

Lo masuk sebagai `ubuntu`. Itu user bawaan image. Keluar pakai `exit`.

Sekarang coba SSH biasa (ganti IP-nya):

```bash
ssh ubuntu@10.97.0.50
```

**Ditolak** (`Permission denied (publickey)`). Kenapa? Image cloud Ubuntu
**nggak bisa login pakai password**, dan server belum kenal kunci lo.
`multipass shell` bisa masuk karena Multipass punya jalur kunci sendiri.
Di VPS beneran jalur itu nggak ada.

> **Pelajaran 1:** server baru nggak bisa dimasukin sampai ada public key lo
> di dalamnya.

### Langkah 2: bikin key pair

```bash
ssh-keygen -t ed25519 -N "" -C "lab manual" -f ./kunci
```

```bash
ls -l kunci kunci.pub
```

- `-t ed25519`: algoritma modern, kunci pendek, cepat. Pengganti RSA.
- `-N ""`: tanpa passphrase. Cuma buat lab. Di production pakai passphrase.
- `-f ./kunci`: simpan di sini, jangan nimpa key pribadi lo di `~/.ssh/`.

Hasilnya dua file:

| File | Isinya | Boleh disebar? |
|---|---|---|
| `kunci` | Private key, permission `-rw-------` (600) | **Nggak pernah** |
| `kunci.pub` | Public key, satu baris `ssh-ed25519 AAAA... lab manual` | Boleh, memang buat ditaruh di server |

Cara kerjanya: server ngasih tantangan acak, laptop menandatanganinya pakai
private key, server ngecek tanda tangan pakai public key. Private key-nya
sendiri **nggak pernah dikirim** lewat jaringan.

### Langkah 3: taruh public key di server (cara manual)

Masuk lewat jalur Multipass, lalu bikin user `deploy` dengan tangan:

```bash
multipass shell coba
```

Di dalam VM:

```bash
sudo adduser --disabled-password --gecos "" deploy
```

```bash
sudo usermod -aG sudo deploy
```

```bash
echo 'deploy ALL=(ALL) NOPASSWD:ALL' | sudo tee /etc/sudoers.d/deploy
```

```bash
sudo mkdir -p /home/deploy/.ssh
```

Sekarang tempel isi `kunci.pub` dari laptop lo (buka terminal lain,
`cat ~/lab-manual/kunci.pub`, copy satu barisnya):

```bash
echo 'ssh-ed25519 AAAA...PASTE_DI_SINI... lab manual' | sudo tee /home/deploy/.ssh/authorized_keys
```

```bash
sudo chown -R deploy:deploy /home/deploy/.ssh && sudo chmod 700 /home/deploy/.ssh && sudo chmod 600 /home/deploy/.ssh/authorized_keys
```

```bash
exit
```

Kenapa `chmod` itu penting: `sshd` **nolak** pakai `authorized_keys` kalau
permission-nya terlalu longgar (misalnya bisa ditulis user lain). Ini salah
satu error paling umum di dunia nyata.

### Langkah 4: SSH beneran

```bash
ssh -i ./kunci deploy@10.97.0.50
```

Pertama kali, SSH nanya:

```
The authenticity of host '10.97.0.50' can't be established.
ED25519 key fingerprint is SHA256:xxxx.
Are you sure you want to continue connecting (yes/no)?
```

Ini **arah sebaliknya**: laptop lo nanya "ini beneran server yang gue
maksud?". Ketik `yes`, sidik jari server disimpan di `~/.ssh/known_hosts`.
Lain kali kalau sidik jarinya beda, SSH nolak connect karena bisa jadi ada yang
nyamar jadi server lo (man-in-the-middle).

Jadi ada **dua** pengecekan tiap kali connect:

| Arah | Pertanyaan | Kuncinya disimpan di |
|---|---|---|
| Server → lo | "Lo siapa?" | Server: `~deploy/.ssh/authorized_keys` |
| Lo → server | "Lo beneran server gue?" | Laptop: `known_hosts` |

Di dalam VM, cek:

```bash
whoami && sudo -n true && echo "sudo jalan tanpa password"
```

```bash
exit
```

### Langkah 5: Ansible, manual

Ansible butuh tahu **server mana**, **IP-nya**, dan **masuk pakai apa**. Itu
namanya inventory. Bikin file `hosts.ini`:

```bash
cat > hosts.ini <<'EOF'
[percobaan]
coba ansible_host=10.97.0.50

[all:vars]
ansible_user=deploy
ansible_ssh_private_key_file=./kunci
EOF
```

(Ganti IP-nya.) Lalu:

```bash
ansible all -i hosts.ini -m ping
```

Kalau keluar `"ping": "pong"`, berarti Ansible:

1. SSH ke `10.97.0.50` sebagai `deploy` pakai `./kunci`,
2. ngirim modul kecil berbahasa Python,
3. ngejalaninnya di server pakai `python3`,
4. dapat balasan `pong`.

Itu sebabnya server **wajib punya Python**. Ubuntu cloud image udah ada, tapi
nggak semua image punya.

Coba perintah lain:

```bash
ansible all -i hosts.ini -m command -a "df -h /"
```

```bash
ansible all -i hosts.ini -b -m command -a "cat /etc/sudoers.d/deploy"
```

`-b` (*become*) = jalanin pakai sudo.

### Langkah 6: rasain kenapa manual itu nggak cukup

Bayangin harus ngulang Langkah 1–5 buat 2 server, tiap kali server dibangun
ulang, tanpa typo, tanpa lupa `chmod`. Itu yang diotomasi sama PR 1.

Bersihin VM percobaan:

```bash
multipass delete --purge coba && ssh-keygen -R 10.97.0.50 && rm -rf ~/lab-manual
```

`ssh-keygen -R` ngapus sidik jari VM `coba` dari `~/.ssh/known_hosts` lo.
Kalau nggak dihapus dan nanti ada VM baru dapat IP yang sama, lo bakal kena
peringatan `REMOTE HOST IDENTIFICATION HAS CHANGED`.

---

## Bagian 2: Bedah file

Tiap langkah manual di atas punya padanan di repo:

| Langkah manual | Di repo |
|---|---|
| 1. `multipass launch` | `vm/hosts.conf` + `vm/up.sh` |
| 2. `ssh-keygen` | `vm/up.sh` (bikin `.ssh/lab_ed25519` kalau belum ada) |
| 3. Bikin user `deploy`, pasang key, sudoers | `vm/cloud-init.yaml.tpl` |
| 4. `known_hosts` | `.ssh/known_hosts` di repo, diatur `vm/inventory.sh` |
| 5. Tulis `hosts.ini` | `vm/inventory.sh` → `ansible/inventory.ini` |
| — Setting Ansible | `ansible/ansible.cfg` |
| 6. Hapus VM + sidik jari | `vm/destroy.sh` |
| Semua di atas, satu perintah | `Makefile` |

### `vm/hosts.conf`: daftar server

```
# name        cpus  memory  disk  inventory-group
sfs-app       2     4G      20G   app
sfs-backup    1     1G      10G   backup
```

**Data, bukan kode.** Mau nambah server ketiga? Tambah satu baris, script-nya
nggak perlu diubah. Kolom terakhir jadi nama grup di inventory Ansible. Nanti
grup `app` dapat Docker, grup `backup` dapat tempat nyimpen backup.

Kenapa dua server? Backup harus di **mesin lain**. Kalau server app mati, kena
ransomware, atau disk-nya rusak, backup di mesin yang sama ikut hilang.

### `vm/cloud-init.yaml.tpl`: pengganti Langkah 3

```yaml
#cloud-config
users:
  - default                      # tetap bikin user 'ubuntu' bawaan
  - name: deploy
    groups: [sudo]
    shell: /bin/bash
    sudo: "ALL=(ALL) NOPASSWD:ALL"   # = file sudoers.d/deploy tadi
    lock_passwd: true                # nggak punya password sama sekali
    ssh_authorized_keys:
      - ${SSH_PUBKEY}                # = isi authorized_keys, chmod diurus otomatis
package_update: true
packages:
  - python3                      # syarat Ansible
```

- Baris pertama **wajib** `#cloud-config`. Tanpa itu cloud-init nggak mau baca.
- `.tpl` artinya template. `${SSH_PUBKEY}` diisi waktu `up.sh` jalan, jadi
  public key nggak ditulis permanen di git.
- Isinya **sengaja sedikit**: cuma bikin pintu masuk buat Ansible. Hardening,
  paket, dan service diurus Ansible, karena cloud-init cuma jalan sekali dan di
  VPS beneran bentuknya beda-beda per provider. Ansible bisa dijalanin ulang
  kapan aja ke server mana aja.
- `NOPASSWD` itu *trade-off*: Ansible jalan otomatis jadi nggak bisa ngetik
  password sudo. Aman karena akun ini cuma bisa dimasukin pakai key.

### `vm/up.sh`: pengganti Langkah 1 + 2

Bagian per bagian:

```bash
set -euo pipefail
```

Pengaman standar script bash: berhenti kalau ada perintah gagal (`-e`), kalau
ada variabel belum diisi (`-u`), atau kalau bagian pipa gagal (`pipefail`).
Tanpa ini, script bisa lanjut jalan setelah error dan bikin kekacauan.

```bash
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
```

Cari folder repo dari lokasi script, jadi script bisa dipanggil dari folder
mana aja.

```bash
if [[ ! -f "$KEY" ]]; then
  ssh-keygen -q -t ed25519 -N "" -C "server-from-scratch lab" -f "$KEY"
fi
```

Langkah 2, tapi cuma kalau key-nya **belum ada**. Kalau dibikin ulang tiap
kali, VM lama nggak bisa dimasukin lagi.

```bash
SSH_PUBKEY="$(cat "$KEY.pub")" envsubst '${SSH_PUBKEY}' \
  < vm/cloud-init.yaml.tpl > vm/.rendered/cloud-init.yaml
```

Isi template. `envsubst '${SSH_PUBKEY}'` cuma ganti variabel itu aja, jadi
tanda `$` lain di file nggak ikut keganti.

```bash
if multipass info "$name" >/dev/null 2>&1; then
  echo "$name already exists, skipping"
  ...
  continue
fi
multipass launch "$IMAGE" --name "$name" --cpus "$cpus" --memory "$memory" \
  --disk "$disk" --cloud-init vm/.rendered/cloud-init.yaml --timeout 900
```

Langkah 1 buat tiap baris `hosts.conf`, **dilewatin kalau VM-nya udah ada**.
Ini yang namanya **idempotent**: dijalanin berapa kali pun hasilnya sama, dan
aman diulang setelah error di tengah jalan. Prinsip ini dipakai di semua PR.

Terakhir, `up.sh` manggil `inventory.sh`.

### `vm/inventory.sh`: pengganti Langkah 5

```bash
ip="$(multipass info "$name" --format json | jq -r --arg n "$name" '.info[$n].ipv4[0] // empty')"
```

Ambil IP dari Multipass dalam format JSON, lalu `jq` nyomot IP pertama. IP VM
**bisa berubah** tiap dibangun ulang (lo udah liat sendiri: `10.97.0.212` jadi
`10.97.0.7`), jadi inventory nggak boleh ditulis tangan.

Hasilnya `ansible/inventory.ini`:

```ini
[app]
sfs-app ansible_host=10.97.0.7

[backup]
sfs-backup ansible_host=10.97.0.26

[all:vars]
ansible_user=deploy
ansible_ssh_private_key_file=<repo>/.ssh/lab_ed25519
ansible_ssh_common_args='-o UserKnownHostsFile=<repo>/.ssh/known_hosts -o StrictHostKeyChecking=accept-new'
```

Bedanya sama `hosts.ini` manual:

- **`UserKnownHostsFile` di repo**: sidik jari VM lab disimpan di folder repo,
  bukan di `~/.ssh/known_hosts` pribadi lo, jadi nggak nyampur.
- **`StrictHostKeyChecking=accept-new`**: server baru langsung dipercaya, jadi
  nggak muncul pertanyaan `yes/no` yang bikin Ansible macet. Tapi server lama
  yang sidik jarinya tiba-tiba berubah **tetap ditolak**. Ini kompromi aman
  buat server yang sering dibangun ulang.
- File ini di-ignore git karena isinya IP dan path lokal yang beda di tiap
  laptop.

### `ansible/ansible.cfg`: setting Ansible

```ini
[defaults]
inventory = inventory.ini        # nggak perlu ngetik -i tiap kali
interpreter_python = auto_silent # cari python3 sendiri, tanpa warning
retry_files_enabled = False      # jangan nyampah file .retry
stdout_callback = default
result_format = yaml             # output lebih gampang dibaca

[ssh_connection]
pipelining = True                # lebih sedikit bolak-balik SSH, lebih cepat
```

Ansible baca `ansible.cfg` dari **folder tempat lo jalanin perintah**. Makanya
Makefile selalu `cd ansible` dulu.

### `vm/destroy.sh`: pengganti Langkah 6

Ambil IP dulu, hapus VM pakai `multipass delete --purge` (tanpa `--purge`, VM
cuma masuk "tong sampah" dan masih makan storage), lalu hapus sidik jarinya
dari `.ssh/known_hosts` repo.

### `Makefile`: satu pintu

```
make up        vm/up.sh
make inventory vm/inventory.sh
make ping      cd ansible && ansible all -m ping
make status    multipass list
make stop      matiin VM, disk tetap ada
make destroy   nanya y/N dulu, lalu vm/destroy.sh
```

Gunanya: orang lain (atau lo 6 bulan lagi) nggak perlu hafal script mana
ngapain. Cukup `make` buat liat daftarnya. `destroy` nanya konfirmasi karena
hapus data nggak bisa di-undo.

### `.gitignore`: yang nggak boleh masuk git

```
vm/.rendered/          # hasil render, bisa dibikin ulang
ansible/inventory.ini  # IP dan path lokal
.ssh/                  # private key lab
*.vault-pass, .env     # secret (kepakai mulai PR 3)
```

Aturannya: **yang bisa dibikin ulang dari kode, atau yang rahasia, nggak masuk
git.**

---

## Alur lengkap `make up` → `make ping`

```
make up
 └─ vm/up.sh
     ├─ multipass ada?            nggak → berhenti, kasih tahu cara install
     ├─ .ssh/lab_ed25519 ada?     nggak → ssh-keygen
     ├─ envsubst                  template + public key → vm/.rendered/cloud-init.yaml
     ├─ untuk tiap baris hosts.conf:
     │    VM ada?   ya → start, lewati
     │              nggak → multipass launch --cloud-init ...
     │                        └─ di VM: cloud-init bikin user deploy + key + python3
     └─ vm/inventory.sh           IP tiap VM → ansible/inventory.ini

make ping
 └─ cd ansible && ansible all -m ping
     ├─ baca ansible.cfg → inventory.ini
     ├─ SSH ke tiap host sebagai deploy pakai lab_ed25519
     │    (sidik jari dicek/disimpan di .ssh/known_hosts repo)
     ├─ jalanin modul ping pakai python3 di VM
     └─ "pong" + "changed": false
```

---

## Cek pemahaman

Coba jawab sendiri dulu, baru buka jawabannya.

<details>
<summary>1. Kenapa <code>ssh ubuntu@IP</code> ditolak padahal <code>multipass shell</code> bisa?</summary>

Image cloud nggak nerima login password, dan public key lo belum ada di
server. `multipass shell` pakai kunci internal Multipass, jalur yang nggak
ada di VPS beneran.
</details>

<details>
<summary>2. Apa bedanya <code>authorized_keys</code> sama <code>known_hosts</code>?</summary>

`authorized_keys` ada di **server**, isinya public key orang yang boleh masuk
("lo siapa?"). `known_hosts` ada di **laptop**, isinya sidik jari server yang
udah dikenal ("lo beneran server gue?").
</details>

<details>
<summary>3. Kenapa cloud-init cuma bikin user, nggak sekalian hardening?</summary>

Cloud-init cuma jalan sekali pas boot pertama dan formatnya beda-beda per
provider. Ansible bisa dijalanin ulang kapan aja, ke server mana aja, dan
hasilnya bisa dicek idempotent. Jadi kode yang sama kepakai di VM lab dan VPS
beneran.
</details>

<details>
<summary>4. Apa itu idempotent, dan di mana keliatan di PR 1?</summary>

Dijalanin berkali-kali hasilnya sama. Di `up.sh`: key nggak dibikin ulang, VM
yang udah ada dilewatin. Di Ansible: `"changed": false`.
</details>

<details>
<summary>5. Kenapa inventory di-generate, nggak ditulis tangan?</summary>

IP VM berubah tiap dibangun ulang. Inventory yang ditulis tangan bakal basi,
dan Ansible bakal connect ke IP yang salah.
</details>

<details>
<summary>6. Kenapa <code>NOPASSWD</code> sudo nggak dianggap celah di sini?</summary>

Akun `deploy` nggak punya password (`lock_passwd: true`) dan cuma bisa
dimasukin pakai private key. Yang punya key itu memang orang yang dikasih
akses penuh. Kalau mau lebih ketat: kasih password sudo dan jalanin Ansible
pakai `--ask-become-pass`.
</details>

<details>
<summary>7. Kalau besok pindah ke VPS Hetzner, file mana yang berubah?</summary>

`vm/` nggak dipakai. Gantinya: bikin VPS di dashboard, tempel
`lab_ed25519.pub` (atau key production) di form SSH key, lalu tulis inventory
dengan IP VPS. `ansible/` dan semua PR berikutnya **tetap sama**.
</details>

---

## Latihan

1. Kerjain Bagian 1 sampai `pong`, tanpa liat script.
2. Tambah server ketiga `sfs-test` (1 CPU, 1G, 5G, grup `test`) di
   `hosts.conf`, jalanin `make up`, liat inventory-nya, lalu
   `vm/destroy.sh sfs-test` dan hapus barisnya lagi.
3. Rusak dengan sengaja: masuk `multipass shell sfs-app`, jalanin
   `sudo chmod 777 /home/deploy/.ssh/authorized_keys`, keluar, lalu
   `make ping`. Liat error-nya, terus benerin pakai `chmod 600`. Ini error
   yang bakal lo temuin di dunia nyata.
4. `make destroy` → `make up` → `make ping` sambil pakai stopwatch. Catat
   waktunya.
