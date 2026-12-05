# Cheat sheet: perintah yang udah dipelajari

Ganti `IP`, `NAMA_VM`, dan `kunci` sesuai kondisi lo. Cek IP pakai
`multipass list`.

**Sebelum ngetik apa pun, liat prompt:** `dimas@dimas-laptop` = laptop,
`deploy@...` / `ubuntu@...` = di dalam VM. Format prompt itu `user@hostname`.

---

## Repo ini (`make`)

Jalanin dari folder repo.

| Perintah | Fungsi |
|---|---|
| `make` | Daftar semua perintah |
| `make up` | Bikin (atau nyalain) VM lab + tulis inventory |
| `make ping` | Cek Ansible bisa masuk ke semua VM |
| `make status` | Daftar VM + IP |
| `make inventory` | Tulis ulang inventory (kalau IP berubah) |
| `make stop` | Matiin VM, disk tetap ada (hemat RAM) |
| `make destroy` | Hapus semua VM lab + disknya (nanya y/N dulu) |
| `make destroy HOST=sfs-app` | Hapus satu VM aja |
| `make harden` / `make check` | Hardening / dry run |
| `make build` / `make deploy` | Build image + frontend / deploy |
| `make backup-setup` | Pasang backup (restic + SFTP) |
| `make backup` / `make backup-status` | Backup sekarang / liat snapshot + timer |
| `make restore` | Restore snapshot terakhir (atau `SNAPSHOT=<id>`), nanya dulu |
| `make drill` | Hancurin sfs-app, bangun ulang, restore, catat waktu |
| `make monitoring-setup` | Pasang Prometheus, Alertmanager, Grafana |
| `make monitoring` | Tunnel ke Grafana :3000, Prometheus :9090, Alertmanager :9093 |
| `make grafana-password` | Password admin Grafana |
| `make alerts` / `make alert-test` | Alert yang nyala / tes AppDown |

Kalau ada yang rusak: [runbooks](../runbooks).

---

## Akses VM lab (`sfs-app`, `sfs-backup`)

Bedanya sama latihan `coba`: key-nya `.ssh/lab_ed25519` dan sidik jari server
disimpan di `.ssh/known_hosts` **di dalam repo**. Jalanin dari folder repo.
IP berubah tiap VM dibangun ulang, jadi ambil dari Multipass, jangan dihafal.

Siapin sekali per terminal:

```bash
cd ~/Documents/Pribadi/server-from-scratch
SSH_LAB="ssh -i .ssh/lab_ed25519 -o UserKnownHostsFile=.ssh/known_hosts"
APP=$(multipass info sfs-app --format json | jq -r '.info["sfs-app"].ipv4[0]')
BACKUP=$(multipass info sfs-backup --format json | jq -r '.info["sfs-backup"].ipv4[0]')
echo "app=$APP backup=$BACKUP"
```

| Perintah | Fungsi |
|---|---|
| `$SSH_LAB deploy@$APP` | Masuk ke `sfs-app` |
| `$SSH_LAB deploy@$BACKUP` | Masuk ke `sfs-backup` |
| `$SSH_LAB deploy@$APP 'uptime; df -h /'` | Jalanin perintah tanpa masuk |
| `scp -i .ssh/lab_ed25519 -o UserKnownHostsFile=.ssh/known_hosts FILE deploy@$APP:~` | Kirim file |
| `multipass shell sfs-app` | Jalur darurat (kalau SSH kekunci) |
| `multipass exec sfs-backup -- uptime` | Perintah lewat Multipass |
| `cd ansible && ansible all -m command -a "uptime"` | Ke semua VM sekaligus |
| `cd ansible && ansible app -m command -a "uptime"` | Ke grup `app` aja |
| `cd ansible && ansible sfs-backup -b -m command -a "tail -5 /var/log/auth.log"` | Ke satu host, pakai sudo |
| `cat ansible/inventory.ini` | Liat IP yang dipakai Ansible |
| `make inventory` | Tulis ulang inventory kalau IP berubah |

Ansible nggak butuh `$SSH_LAB`: key, user, dan `known_hosts` udah ditulis di
`ansible/inventory.ini` sama `make up` / `make inventory`.

---

## Multipass (ngatur VM)

| Perintah | Fungsi |
|---|---|
| `multipass list` | Daftar VM, status, IP |
| `multipass info NAMA_VM` | Detail: CPU, RAM, disk, load |
| `multipass launch 24.04 --name NAMA_VM --cpus 1 --memory 1G --disk 5G` | Bikin VM |
| `multipass shell NAMA_VM` | Masuk sebagai `ubuntu` (jalur darurat, khusus lab) |
| `multipass exec NAMA_VM -- PERINTAH` | Jalanin satu perintah di VM tanpa masuk |
| `multipass transfer FILE NAMA_VM:/path` | Kirim file ke VM |
| `multipass stop NAMA_VM` / `start NAMA_VM` | Matiin / nyalain |
| `multipass delete --purge NAMA_VM` | Hapus permanen (tanpa `--purge` cuma masuk tong sampah) |

---

## SSH key

| Perintah | Fungsi |
|---|---|
| `ssh-keygen -t ed25519 -N "" -C "komentar" -f ./kunci` | Bikin key pair (`kunci` rahasia, `kunci.pub` buat server) |
| `cat kunci.pub` | Liat public key |
| `chmod 600 kunci` | Private key wajib cuma bisa dibaca lo |
| `ssh-keygen -R IP` | Hapus sidik jari server dari `~/.ssh/known_hosts` |
| `ssh-keygen -lf kunci.pub` | Liat sidik jari key |

Dua arah pengecekan:

| Arah | File | Lokasi |
|---|---|---|
| Server ngecek lo ("lo siapa?") | `authorized_keys` | Server: `/home/USER/.ssh/` (folder `700`, file `600`) |
| Lo ngecek server ("lo beneran server gue?") | `known_hosts` | Laptop: `~/.ssh/` |

---

## SSH (masuk dan kirim file)

| Perintah | Fungsi |
|---|---|
| `ssh -i kunci deploy@IP` | Masuk |
| `ssh -i kunci deploy@IP 'uptime; df -h /'` | Jalanin perintah tanpa masuk |
| `ssh -v -i kunci deploy@IP` | Mode debug (liat key mana yang dicoba) |
| `ssh -F ssh_config NAMA` | Masuk pakai alias dari file config |
| `scp -i kunci FILE deploy@IP:~` | Kirim file ke server |
| `scp -i kunci deploy@IP:/path/file ./` | Ambil file dari server |
| `cat kunci.pub \| multipass exec NAMA_VM -- sudo tee /home/deploy/.ssh/authorized_keys` | Kirim public key dari laptop ke VM |
| `exit` / Ctrl+D | Keluar |
| Enter lalu `~.` | Paksa tutup SSH yang macet |

Alias SSH (`ssh_config`, atau `~/.ssh/config`):

```
Host NAMA
    HostName IP
    User deploy
    IdentityFile ~/path/ke/kunci
```

---

## Bikin user di server (manual)

Di dalam VM:

| Perintah | Fungsi |
|---|---|
| `sudo adduser --disabled-password --gecos "" deploy` | Bikin user tanpa password |
| `sudo usermod -aG sudo deploy` | Tambah ke grup sudo (`-a` wajib, biar grup lain nggak hilang) |
| `echo 'deploy ALL=(ALL) NOPASSWD:ALL' \| sudo tee /etc/sudoers.d/deploy` | Sudo tanpa password |
| `sudo mkdir -p /home/deploy/.ssh` | Folder key |
| `sudo chown -R deploy:deploy /home/deploy/.ssh` | Ganti pemilik |
| `sudo chmod 700 /home/deploy/.ssh && sudo chmod 600 /home/deploy/.ssh/authorized_keys` | Permission yang diwajibkan sshd |
| `id deploy` | Cek user + grupnya |
| `getent passwd deploy` | Detail akun |
| `ls /home` | Daftar folder home tiap user |

---

## Ngecek isi server

| Perintah | Fungsi |
|---|---|
| `whoami` / `id` | Login sebagai siapa |
| `hostname` / `hostname -I` / `ip -br addr` | Nama dan IP server |
| `uptime` | Lama nyala + load |
| `df -h` | Sisa disk |
| `free -h` | Sisa RAM |
| `top` (keluar: `q`) | Proses yang makan CPU/RAM |
| `ss -tlnp` | Port yang kebuka |
| `systemctl status ssh` | Status service |
| `sudo journalctl -u ssh -n 20` | Log service |
| `sudo tail -f /var/log/auth.log` | Log login live (Ctrl+C berhenti) |
| `last -n 5` | Riwayat login |
| `sudo sshd -T \| grep -i password` | Setting SSH yang beneran aktif |

---

## Ansible (ad-hoc)

Format: `ansible TARGET -i INVENTORY [-b] -m MODUL -a "ARGUMEN"`.
`TARGET` = `all`, nama grup, atau nama host. `-b` = pakai sudo.
Di repo, `-i` nggak perlu karena udah diatur `ansible.cfg` (jalanin dari
folder `ansible/`).

| Perintah | Fungsi |
|---|---|
| `ansible all -m ping` | Cek bisa masuk (`pong`) |
| `ansible all -m command -a "uptime"` | Jalanin perintah |
| `ansible app -m command -a "df -h /"` | Cuma ke grup `app` |
| `ansible all -b -m command -a "cat /etc/sudoers.d/deploy"` | Pakai sudo |
| `ansible all -b -m apt -a "name=tree state=present"` | Pastiin paket ada (idempotent) |
| `ansible all -b -m apt -a "name=tree state=absent"` | Pastiin paket nggak ada |
| `ansible all -m copy -a "content='isi\n' dest=/home/deploy/file.txt"` | Pastiin file ada dengan isi tertentu |
| `ansible all -m setup -a "filter=ansible_distribution*"` | Info server (facts) |
| `ansible-inventory --graph` | Liat struktur inventory |

`changed: true` (kuning) = ada yang diubah. `changed: false` (hijau) = udah
sesuai, nggak ngapa-ngapain. Run kedua harus hijau semua.

Inventory minimal (`hosts.ini`):

```ini
[grup]
nama ansible_host=IP

[all:vars]
ansible_user=deploy
ansible_ssh_private_key_file=./kunci
```

---

## Shell yang kepakai

| Sintaks | Artinya |
|---|---|
| `A \| B` | Output A jadi input B (pipe) |
| `A && B` | Jalanin B cuma kalau A berhasil |
| `A; B` | Jalanin A lalu B, apa pun hasilnya |
| `echo 'teks' \| sudo tee FILE` | Tulis ke file milik root (`sudo echo > file` nggak jalan) |
| `cat > FILE <<'EOF' ... EOF` | Tulis banyak baris ke file (heredoc) |
| Ctrl+Shift+C / Ctrl+Shift+V | Copy / paste di terminal (Ctrl+C = batalin perintah) |

---

## Error yang udah ketemu

| Error | Artinya | Solusi |
|---|---|---|
| `No route to host` | IP salah / nggak ada | Cek `multipass list` |
| `Could not resolve hostname 10.x.x.x/24` | Ikut nulis `/24` | Buang `/24` |
| `Connection refused` | Server ada, SSH-nya nggak jalan | Cek `systemctl status ssh` |
| `Permission denied (publickey)` | Key nggak cocok / lupa `-i` | Cek `authorized_keys`, pakai `-i kunci` |
| `UNPROTECTED PRIVATE KEY FILE!` | Private key bisa dibaca orang lain | `chmod 600 kunci` |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | Sidik jari lama nyangkut | `ssh-keygen -R IP` |
| `user 'deploy' does not exist` | Langkah bikin user kelewat | `adduser` dulu, cek `id deploy` |
| `No such file or directory` (pas `tee`) | Foldernya belum ada | `mkdir -p` dulu |
| `tee/etc/...: command not found` | Lupa spasi | `tee /etc/...` |
| `cat: ~/lab-manual/...: No such file` di VM | File-nya ada di laptop, bukan di VM | Cek prompt, `exit` dulu |
