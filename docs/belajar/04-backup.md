# Belajar PR 4: Backup dan restore drill

Tujuan PR 4: **data server app di-backup tiap hari, terenkripsi, ke server
lain, dan kebukti bisa dipulihin**. Buktinya: `sfs-app` dihancurin, dibangun
ulang dari kode, datanya di-restore, dan waktunya dicatat.

Isi:

1. [Gambaran besar](#1-gambaran-besar)
2. [Jalanin dari nol](#2-jalanin-dari-nol)
3. [Cara bikinnya, file per file](#3-cara-bikinnya-file-per-file)
4. [Operasional sehari-hari](#4-operasional-sehari-hari)
5. [Error yang ketemu waktu bikin](#5-error-yang-ketemu-waktu-bikin)
6. [Cek pemahaman](#6-cek-pemahaman)

Alasan tiap keputusan ada di
[decisions/0003](../decisions/0003-backups.md).

---

## 1. Gambaran besar

```
sfs-app                                          sfs-backup
───────                                          ──────────
02:00  backup.timer → backup-run                 user "restic": cuma SFTP, dikurung
       1. pg_dump invoicing, n8n + roles           di /srv/backup (chroot)
       2. restic backup  ── terenkripsi ──SFTP──►  /srv/backup/restic  (repo restic)
          (dump + folder data n8n)                        │
       3. forget --prune (7 harian,                       │ 04:00 backup-snapshot.timer
          4 mingguan, 6 bulanan)                          ▼  rsync --link-dest
       4. restic check                           /var/lib/backup-snapshots/<waktu>/
       5. tulis hasil ke backup.prom               (cuma root, disimpen 14 hari)

password restic: cuma di sfs-app (dari vault)    sfs-backup nggak bisa baca isi backup
```

Yang perlu dipegang:

- **Yang di-backup cuma data.** Semua yang lain (Docker, Caddy, image app,
  model Ollama) dibikin ulang sama `make deploy`. Yang nggak bisa dibikin
  ulang: dua database dan folder data n8n (isinya kunci buat ngebuka
  credential yang disimpen n8n).
- **Enkripsinya di sfs-app.** Yang sampai di sfs-backup udah berupa file
  acak. Kalau sfs-backup dicuri, isinya nggak kebaca.
- **Dua lapis.** Repo restic bisa dihapus dari sfs-app (harus bisa, buat
  buang backup lama). Makanya sfs-backup bikin salinan harian ke folder yang
  cuma root di sfs-backup yang bisa akses. Kalau sfs-app dibobol dan
  penyerangnya ngehapus backup, salinan 14 hari terakhir masih ada.
- **Backup yang belum pernah di-restore belum kebukti.** Makanya ada
  `make drill`.

---

## 2. Jalanin dari nol

Syarat: PR 1–3 udah jalan (`make up`, `make harden`, `make build`,
`make deploy`).

```bash
make backup-setup   # restic di sfs-app, user SFTP + salinan root di sfs-backup
make backup         # backup sekarang, terus liat daftar snapshot
make backup-status  # snapshot, jadwal timer, dan salinan di sfs-backup
```

`make backup-setup` juga nambahin `vault_restic_password` ke vault kalau
belum ada (lewat `make vault`).

Restore manual (nanya dulu, karena **nimpa** database yang sekarang):

```bash
make restore                    # snapshot terakhir
make restore SNAPSHOT=09f555af  # snapshot tertentu
```

Drill lengkap (nanya dulu sebelum ngehapus `sfs-app`):

```bash
make drill
```

Hasilnya ditulis ke `docs/drills/<tanggal>.md`.

---

## 3. Cara bikinnya, file per file

### `ansible/backup.yml`

Tiga play, urutannya penting:

1. **sfs-app:** bikin SSH key khusus backup (`/root/.ssh/backup_ed25519`).
   Public key-nya disimpen di variabel `backup_key`.
2. **sfs-backup:** role `hardening` (biar `AllowUsers` di sshd ikut nambah
   user `restic`), terus role `backup_target`, yang masang public key dari
   play 1. Play ini juga baca host key sfs-backup.
3. **sfs-app:** role `backup_client`. Host key dari play 2 dipasang di
   `known_hosts`, jadi nggak ada "trust on first use".

### Role `backup_target` (sfs-backup)

- **User `restic`:** shell `nologin`, password dikunci. Key-nya pakai opsi
  `restrict` (nggak boleh forwarding, nggak dapat terminal).
  `exclusive: true` artinya key lama dibuang. Jadi kalau sfs-app dibangun
  ulang (key baru), key lamanya otomatis nggak berlaku lagi.
- **`90-backup-sftp.conf`:** blok `Match User restic` di sshd:
  `ChrootDirectory /srv/backup` + `ForceCommand internal-sftp`. User itu
  cuma liat `/restic`, dan cuma bisa SFTP. sshd mewajibkan folder chroot
  dimiliki root dan nggak bisa ditulis orang lain. Makanya `/srv/backup`
  punya root, dan yang bisa ditulis cuma `/srv/backup/restic`.
- **`backup-snapshot`:** `rsync -a --link-dest=<salinan sebelumnya>`. File
  yang nggak berubah di-hardlink ke **salinan sebelumnya**, bukan ke repo
  live. Jadi kalau penyerang nimpa file di repo live, salinannya nggak ikut
  berubah. Salinan dikasih nama waktu (`2026-12-05T142700Z`), dan yang lebih
  tua dari 14 hari dihapus berdasarkan namanya.

Cek sendiri bahwa user `restic` beneran dikunci:

```bash
make ssh HOST=sfs-backup
sudo sshd -T -C user=restic,host=x,addr=1.2.3.4 | grep -iE "chroot|forcecommand"
```

### Role `backup_client` (sfs-app)

| File di server | Isinya |
|---|---|
| `/etc/restic/password` | password repo (dari vault), `600` |
| `/etc/restic/env` | alamat repo `sftp:backup-repo:/restic` |
| `/etc/restic/ssh_config` | cara SSH ke sfs-backup (key, port, known_hosts) |
| `/etc/restic/known_hosts` | host key sfs-backup, dipasang Ansible |
| `/usr/local/sbin/restic-stack` | `restic` + semua setting di atas |
| `/usr/local/sbin/backup-run` | dump → backup → forget/prune → check |
| `/usr/local/sbin/backup-restore` | ambil snapshot → stop app & n8n → bikin ulang DB → `pg_restore` → balikin folder n8n → start |
| `/usr/local/sbin/stack-fingerprint` | jumlah baris + hash isi tiap tabel, hash tiap file n8n |
| `backup.service` / `backup.timer` | jalan jam 02:00 UTC (+ acak sampai 30 menit) |

Kenapa `pg_dump`, bukan copy folder `pgdata`? Copy file database yang lagi
jalan hasilnya bisa setengah-setengah. `pg_dump` ngasih snapshot yang
konsisten, dan bisa di-restore ke Postgres versi sama atau lebih baru.

Kenapa snapshot pakai `--host stack`, bukan nama VM? Biar server yang
dibangun ulang (atau VPS baru dengan nama lain) tetap nemu backup-nya.

### `scripts/vault-init.sh`

Sekarang bisa nambahin secret baru ke vault yang udah ada, tanpa ngubah
yang lama. Jadi waktu repo ini nambah `vault_restic_password`, `make vault`
cukup nambahin satu baris itu.

### `scripts/drill.sh`

1. Bikin tenant `drill-<angka>` lewat API + customer + invoice, dan import
   workflow n8n "Restore drill marker".
2. Stop app & n8n, ambil fingerprint, backup, start lagi.
3. **Jam mulai.** Hapus `sfs-app`, `vm/up.sh`, `site.yml`, `deploy.yml`,
   `backup.yml`. Ini perintah yang sama kayak bikin server baru.
4. `backup-restore --no-start`, ambil fingerprint lagi, bandingin, start.
5. Login sebagai tenant drill, baca invoice-nya, cek total-nya sama.
   **Jam berhenti.**

---

## 4. Operasional sehari-hari

```bash
make ssh HOST=sfs-app
sudo restic-stack snapshots                 # daftar backup
sudo restic-stack ls latest                 # isi backup terakhir
sudo restic-stack stats --mode raw-data     # ukuran asli di repo
sudo journalctl -u backup.service -n 30     # log backup terakhir
cat /var/lib/prometheus/node-exporter/backup.prom
```

Ambil satu file aja dari backup (misalnya buat liat isi tabel kemarin):

```bash
sudo restic-stack restore latest --target /tmp/r --include /var/backups/stack/invoicing.dump
sudo pg_restore --list /tmp/r/var/backups/stack/invoicing.dump | head
```

Kalau repo di sfs-backup rusak atau dihapus, balikin dari salinan root
(di sfs-backup):

```bash
sudo ls /var/lib/backup-snapshots
sudo rsync -a --delete /var/lib/backup-snapshots/<waktu>/ /srv/backup/restic/
```

---

## 5. Error yang ketemu waktu bikin

- **`Permission denied (publickey)` waktu `restic init`.** User `restic`
  belum masuk `AllowUsers` di sshd, karena hardening belum dijalanin ulang
  setelah `group_vars/backup/vars.yml` ditambah. Solusinya `backup.yml`
  ikut jalanin role `hardening` di sfs-backup sebelum `backup_target`.
- **`make help` nampilin "make Makefile" di semua baris.** Udah rusak dari
  PR 3: `-include build/latest.env` bikin `$(MAKEFILE_LIST)` isinya dua
  file, jadi `grep` nambahin nama file di depan. Diperbaiki pakai `grep -h`.
- **Rencana awal pakai `cp -al` buat salinan.** Waktu ditulis, ketahuan
  salinan `cp -al` share inode sama repo live. Penyerang yang nimpa file di
  tempat (bukan hapus) bakal ngubah salinannya juga. Ganti ke
  `rsync --link-dest`.

### Hasil drill pertama

[2026-12-05](../drills/2026-12-05.md): **PASS, RTO 11 menit 16 detik.**
Deploy makan 8 menit dari 11, hampir semuanya buat download image (n8n
2,2 GB, Ollama) dan model Ollama. Restore-nya sendiri cuma 8 detik.

---

## 6. Cek pemahaman

<details>
<summary>1. Kenapa password restic nggak boleh ada di sfs-backup?</summary>

Biar sfs-backup cuma nyimpen file terenkripsi. Kalau sfs-backup dibobol atau
dicuri, isinya nggak kebaca. Password-nya cuma di sfs-app (dari vault) dan
di password manager (recovery kit).
</details>

<details>
<summary>2. Kalau sfs-app dibobol, apa yang bisa dilakuin penyerang ke backup?</summary>

Dia bisa ngehapus repo restic lewat SFTP (key backup ada di sfs-app). Tapi
salinan root di `/var/lib/backup-snapshots` nggak kelihatan dari SFTP,
jadi backup 14 hari terakhir masih aman. Kalau dia diem lebih dari 14 hari
sebelum ngehapus, salinan tertua udah kehapus duluan. Itu batasnya.
</details>

<details>
<summary>3. Kenapa <code>cp -al</code> nggak aman, tapi <code>rsync --link-dest</code> aman?</summary>

`cp -al` bikin hardlink ke file repo live, jadi salinan dan repo nunjuk ke
data yang sama. Kalau file live ditimpa di tempat, salinan ikut berubah.
`--link-dest` nge-hardlink ke salinan sebelumnya (yang cuma root bisa
akses), sedangkan file dari repo live selalu di-copy.
</details>

<details>
<summary>4. Apa beda RPO dan RTO, dan berapa nilainya di sini?</summary>

RPO = data maksimal yang bisa hilang (diukur dalam waktu): 24 jam, karena
backup sehari sekali. RTO = berapa lama sampai layanan jalan lagi: lihat
log drill. Sebagian besar waktunya dipakai buat download image dan model.
</details>

<details>
<summary>5. Apa yang harus disimpen di password manager, dan kenapa?</summary>

`.vault_pass` dan password restic. Tanpa itu, backup nggak bisa dibuka
walaupun file-nya lengkap. Laptop dan server bisa hilang barengan.
</details>
