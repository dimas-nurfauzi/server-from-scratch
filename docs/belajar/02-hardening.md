# Belajar PR 2: Hardening

Tujuan PR 2: **server tetap aman walaupun langsung kebuka ke internet.**
Selesai kalau login password dan login root ditolak, cuma port yang perlu yang
kebuka, dan run kedua playbook hasilnya `changed=0`.

Alasan tiap keputusan (dan alternatif yang ditolak) ada di
[decisions/0001](../decisions/0001-hardening-baseline.md). File ini fokus ke
cara kerjanya.

---

## Cara jalaninnya

```bash
make harden      # terapin ke semua VM
make check       # dry run: liat apa yang BAKAL berubah, tanpa ngubah apa pun
make ssh HOST=sfs-app
```

---

## Dari ad-hoc ke playbook

Di PR 1 lo jalanin satu modul per perintah (`ansible all -m apt ...`).
Playbook itu **kumpulan task yang disimpan di file**, dijalanin berurutan.

```
ansible/
├── site.yml                 playbook utama: host mana dapat role apa
├── group_vars/
│   ├── all.yml              variabel buat semua host
│   └── app.yml              variabel khusus grup [app] (nimpa all.yml)
└── roles/
    ├── base/                hal dasar yang dibutuhin semua server
    │   ├── defaults/main.yml   nilai default variabel role
    │   └── tasks/main.yml      daftar task
    └── hardening/
        ├── defaults/main.yml
        ├── tasks/main.yml
        ├── handlers/main.yml   task yang cuma jalan kalau "dipanggil"
        └── templates/*.j2      file config dengan variabel (Jinja2)
```

`site.yml`:

```yaml
- name: Base system and hardening
  hosts: all        # target: semua host di inventory
  become: true      # = -b, semua task pakai sudo
  roles:
    - base
    - hardening
```

**Role** = satu tanggung jawab yang bisa dipakai ulang. Nanti PR 3 nambah role
`docker` dan `app`, PR 4 nambah `backup`.

---

## Role `base`

| Task | Modul | Kenapa |
|---|---|---|
| Refresh apt cache | `apt: update_cache, cache_valid_time: 3600` | Kalau cache masih < 1 jam, dilewatin → idempotent |
| Paket dasar | `apt: state=present` | `curl`, `jq`, `htop`, dll. |
| Timezone UTC | `community.general.timezone` | Semua log, backup, dan cron pakai satu jam. Image Multipass tadinya `Asia/Singapore` |
| NTP | `systemd_service: systemd-timesyncd` | Jam yang ngaco bikin sertifikat TLS dan log kacau |
| Swap 1 GB | `command` + `creates`, `mount`, `sysctl` | Kalau RAM penuh, server melambat dulu, bukan langsung bunuh proses |

**Trik idempotent buat `command`:** modul `command` nggak tahu kondisi server,
jadi tiap jalan dianggap `changed`. Solusinya `creates: /swapfile`: kalau file
itu udah ada, task dilewatin. Langkah `mkswap` + `swapon` cuma jalan
`when: swap_created is changed`, yaitu cuma pas file swap baru dibikin.

---

## Role `hardening`

### SSH

Template `sshd-hardening.conf.j2` ditulis ke
`/etc/ssh/sshd_config.d/10-hardening.conf`:

```
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
AuthenticationMethods publickey
AllowUsers {{ (ssh_allow_users + ssh_extra_allow_users) | join(' ') }}
MaxAuthTries 3
LoginGraceTime 20
X11Forwarding no
AllowAgentForwarding no
ClientAliveInterval 300
ClientAliveCountMax 2
```

Tiga hal penting:

1. **Drop-in, bukan edit `sshd_config`.** File utama punya baris
   `Include /etc/ssh/sshd_config.d/*.conf` di paling atas. Buat sshd, **nilai
   pertama yang menang**, dan file dibaca urut abjad, jadi `10-...` menang
   lawan `60-cloudimg-settings.conf` bawaan image.
2. **`validate: /usr/sbin/sshd -t -f %s`.** Ansible nulis file ke tempat
   sementara, ngetes pakai `sshd -t`, dan cuma mindahin ke tempat aslinya
   kalau lolos. Typo nggak bakal bikin lo kekunci.
3. **Handler `Reload ssh`.** Task template punya `notify: Reload ssh`. Handler
   itu **cuma jalan kalau file-nya berubah**. Run kedua nggak berubah → SSH
   nggak di-reload. `reload` (bukan `restart`) bikin koneksi yang lagi kebuka
   tetap hidup.

`{{ ... }}` itu **Jinja2**: variabel diisi waktu Ansible nulis file.
`ssh_extra_allow_users` diisi `["ubuntu"]` khusus di lab (lewat inventory),
karena `multipass shell` login sebagai `ubuntu`. Di VPS beneran isinya kosong.

### Firewall (ufw)

Urutannya **penting**:

```
1. allow 22/tcp          ← dulu, biar SSH nggak putus
2. allow 80, 443         ← cuma grup app (group_vars/app.yml)
3. default deny incoming / allow outgoing
4. enable                ← terakhir
```

Kalau `enable` jalan duluan sebelum port 22 dibuka, Ansible kehilangan
koneksi di tengah jalan dan lo kekunci.

`group_vars/app.yml` nimpa nilai `ufw_allowed_tcp_ports` dari `all.yml`. Itu
sebabnya `sfs-app` buka 80/443 tapi `sfs-backup` nggak.

### fail2ban

Baca log SSH (lewat `systemd`), dan kalau satu IP gagal login **5 kali dalam
10 menit**, IP itu diblokir **1 jam**.

⚠️ **Di lab, IP laptop lo (`10.97.0.1`) bisa ikut keblokir** kalau lo latihan
login gagal berkali-kali. Cara buka blokirnya:

```bash
multipass exec sfs-app -- sudo fail2ban-client set sshd unbanip 10.97.0.1
```

Di production, IP kantor atau VPN dimasukin ke `fail2ban_ignoreip`.

### Auto security update

`unattended-upgrades` jalan tiap hari, cuma pasang **security update**, dan
**nggak pernah reboot sendiri**. Reboot itu keputusan manusia.

---

## Variabel: siapa menang?

Urutan dari yang paling lemah ke paling kuat (versi singkat):

```
roles/*/defaults/main.yml       paling lemah, cuma nilai cadangan
inventory [all:vars]
group_vars/all.yml
group_vars/<grup>.yml           (app.yml)
host var di inventory           (sfs-app ansible_host=... ssh_extra_allow_users=...)
-e di command line              paling kuat
```

Jebakan yang ketemu waktu bikin PR ini: kalau `ssh_extra_allow_users` ditaruh
di `[all:vars]`, dia **kalah** sama `group_vars/all.yml`, dan nilainya juga
dibaca sebagai string, bukan list. Makanya dipasang per host di inventory.

---

## Bukti yang udah dicek

| Cek | Hasil |
|---|---|
| `make harden` pertama | `changed=16` (app), `changed=15` (backup) |
| `make harden` kedua | `changed=0` dua-duanya ✅ |
| Login `deploy` pakai key | Masuk ✅ |
| Login `root` pakai key | Ditolak ✅ |
| Login pakai password | `Permission denied (publickey)` ✅ |
| `multipass shell` (jalur darurat) | Masih bisa ✅ |
| `ufw` app | 22, 80, 443 |
| `ufw` backup | Cuma 22 |
| fail2ban | Jail `sshd` aktif |
| Timezone, swap, auto-update | UTC, 1 GB, reboot `false` |
| Bangun ulang dari nol: destroy → up → harden → harden | **122 detik** total, run terakhir `changed=0` ✅ (image Ubuntu udah ke-cache) |

---

## Coba sendiri

1. `make check` → semua harus `ok`, karena udah diterapin.
2. Rusak dengan sengaja: `make ssh HOST=sfs-app`, lalu
   `sudo ufw allow 8080`, keluar. Jalanin `make harden` → apakah port 8080
   ketutup lagi? (Jawabannya **nggak**: role ini cuma *nambah* rule yang
   dikenal, nggak ngapus rule asing. Ini contoh **drift**, perubahan manual
   yang nggak tercatat di kode. Bersihin pakai `sudo ufw delete allow 8080`.)
3. Coba login sebagai user yang nggak ada beberapa kali:
   `ssh -i .ssh/lab_ed25519 hacker@<IP>`, lalu cek
   `sudo fail2ban-client status sshd` di server. Inget cara unban di atas.
4. `sudo sshd -T | grep -i allowusers` → bandingin sama template.

## Cek pemahaman

<details>
<summary>1. Kenapa config SSH divalidasi sebelum dipasang?</summary>

Kalau config salah dan SSH di-reload, sshd bisa gagal jalan dan lo kekunci
dari server. `validate` ngetes file dulu; kalau gagal, file lama tetap dipakai.
</details>

<details>
<summary>2. Kenapa port 22 dibuka sebelum ufw dinyalain?</summary>

Ansible sendiri connect lewat SSH. Kalau firewall nyala duluan dengan default
deny, koneksi Ansible putus di tengah playbook dan server nggak bisa diakses.
</details>

<details>
<summary>3. Apa itu handler dan kenapa dipakai?</summary>

Task yang cuma jalan kalau ada task lain yang berubah dan "memanggil" dia
(`notify`). Jadi SSH cuma di-reload kalau config-nya beneran berubah, dan run
kedua tetap `changed=0`.
</details>

<details>
<summary>4. Kenapa nggak ganti port SSH ke 2222?</summary>

Login udah key-only, jadi ganti port cuma ngurangin noise di log, nggak nambah
keamanan. Yang beneran nambah keamanan: SSH cuma lewat VPN.
</details>

<details>
<summary>5. Kenapa auto-update nggak sekalian reboot?</summary>

Reboot bikin app mati sebentar. Waktunya dipilih manusia. Monitoring (PR 5)
yang ngasih tahu kalau ada update yang butuh reboot.
</details>
