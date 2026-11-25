# Template perintah

Tinggal ganti yang di dalam `<...>`. Kurung sudutnya ikut dihapus.

| Placeholder | Isinya | Contoh |
|---|---|---|
| `<IP>` | IP server | `10.97.0.7` |
| `<USER>` | User di server | `deploy` |
| `<KEY>` | Path private key | `.ssh/lab_ed25519` |
| `<KNOWN_HOSTS>` | File sidik jari server | `.ssh/known_hosts` |
| `<VM>` | Nama VM Multipass | `sfs-app` |
| `<ALIAS>` | Nama panggilan di config SSH / inventory | `sfs-app` |
| `<GRUP>` | Grup inventory Ansible (atau `all`) | `app` |
| `<INVENTORY>` | File inventory Ansible | `hosts.ini` |
| `<FILE>` | File lokal | `catatan.txt` |
| `<PATH>` | Path di server | `/etc/os-release` |
| `<PERINTAH>` | Perintah shell | `uptime` |
| `<PAKET>` | Nama paket apt | `tree` |
| `<SERVICE>` | Nama service systemd | `ssh` |
| `<KOMENTAR>` | Label key | `lab manual` |
| `<PORT>` | Nomor port | `8080` |
| `<SHA>` | Versi build (git SHA, liat `ls build/`) | `e3c30deaebd8` |
| `<SERVICE>` | Service di Compose | `app` |
| `<DATABASE>` | Database Postgres | `invoicing` |
| `<MODEL>` | Model Ollama | `qwen2.5:1.5b` |
| `<PROMPT>` | Teks buat LLM | `halo` |
| `<ISI_KEY.PUB>` | Isi satu baris file `<KEY>.pub` | `ssh-ed25519 AAAA... lab manual` |
| `<FILE_CONFIG>` | File config SSH | `ssh_config` |
| `<ISI>` | Isi file | `halo` |
| `<KATA>` | Kata yang dicari | `password` |
| `<FILTER>` | Filter facts Ansible | `ansible_distribution*` |

---

## Multipass

```bash
multipass list
multipass info <VM>
multipass launch 24.04 --name <VM> --cpus 1 --memory 1G --disk 5G
multipass shell <VM>
multipass exec <VM> -- <PERINTAH>
multipass transfer <FILE> <VM>:<PATH>
multipass transfer <VM>:<PATH> ./
multipass stop <VM>
multipass start <VM>
multipass delete --purge <VM>
```

## SSH key

```bash
ssh-keygen -t ed25519 -N "" -C "<KOMENTAR>" -f <KEY>
cat <KEY>.pub
chmod 600 <KEY>
ssh-keygen -lf <KEY>.pub
ssh-keygen -R <IP>
ssh-keygen -R <IP> -f <KNOWN_HOSTS>
```

## Masuk ke server

```bash
ssh -i <KEY> <USER>@<IP>
ssh -i <KEY> -o UserKnownHostsFile=<KNOWN_HOSTS> <USER>@<IP>
ssh -i <KEY> <USER>@<IP> '<PERINTAH>'
ssh -v -i <KEY> <USER>@<IP>
ssh -F <FILE_CONFIG> <ALIAS>
```

Config SSH (`~/.ssh/config` atau file sendiri):

```
Host <ALIAS>
    HostName <IP>
    User <USER>
    IdentityFile <KEY>
    UserKnownHostsFile <KNOWN_HOSTS>
```

## Kirim / ambil file

```bash
scp -i <KEY> <FILE> <USER>@<IP>:<PATH>
scp -i <KEY> <USER>@<IP>:<PATH> ./
cat <KEY>.pub | multipass exec <VM> -- sudo tee /home/<USER>/.ssh/authorized_keys
```

## Bikin user di server

Di dalam server:

```bash
sudo adduser --disabled-password --gecos "" <USER>
sudo usermod -aG sudo <USER>
echo '<USER> ALL=(ALL) NOPASSWD:ALL' | sudo tee /etc/sudoers.d/<USER>
sudo mkdir -p /home/<USER>/.ssh
echo '<ISI_KEY.PUB>' | sudo tee /home/<USER>/.ssh/authorized_keys
sudo chown -R <USER>:<USER> /home/<USER>/.ssh
sudo chmod 700 /home/<USER>/.ssh
sudo chmod 600 /home/<USER>/.ssh/authorized_keys
id <USER>
```

## Ngecek server

```bash
whoami
hostname -I
uptime
df -h
free -h
ss -tlnp
systemctl status <SERVICE>
sudo journalctl -u <SERVICE> -n 20
sudo tail -f /var/log/auth.log
last -n 5
sudo sshd -T | grep -i <KATA>
sudo ufw status verbose
sudo ufw allow <PORT>/tcp
sudo ufw delete allow <PORT>/tcp
sudo fail2ban-client status sshd
sudo fail2ban-client set sshd unbanip <IP>
```

Buka blokir fail2ban dari laptop (kalau SSH lo sendiri keblokir):

```bash
multipass exec <VM> -- sudo fail2ban-client set sshd unbanip <IP>
```

## Docker Compose (di dalam server, folder `/opt/stack`)

```bash
cd /opt/stack
docker compose ps
docker compose logs -f <SERVICE>
docker compose logs --tail 50 <SERVICE>
docker compose restart <SERVICE>
docker compose exec <SERVICE> <PERINTAH>
docker compose exec postgres psql -U postgres -d <DATABASE>
docker compose exec ollama ollama list
docker compose exec ollama ollama run <MODEL> "<PROMPT>"
docker compose exec caddy caddy reload --config /etc/caddy/Caddyfile
docker stats --no-stream
docker images
```

`<SERVICE>` = `app`, `postgres`, `n8n`, `ollama`, `caddy`.

## Ansible Vault

```bash
ansible-vault view group_vars/app/vault.yml
ansible-vault edit group_vars/app/vault.yml
ansible-vault encrypt <FILE>
ansible-vault decrypt <FILE> --output -
```

## Ansible playbook

```bash
ansible-playbook site.yml
ansible-playbook site.yml --check --diff
ansible-playbook site.yml --limit <GRUP>
ansible-playbook site.yml --syntax-check
ansible-playbook site.yml --list-tasks
```

## Ansible

Inventory (`<INVENTORY>`):

```ini
[<GRUP>]
<ALIAS> ansible_host=<IP>

[all:vars]
ansible_user=<USER>
ansible_ssh_private_key_file=<KEY>
ansible_ssh_common_args='-o UserKnownHostsFile=<KNOWN_HOSTS> -o StrictHostKeyChecking=accept-new'
```

```bash
ansible <GRUP> -i <INVENTORY> -m ping
ansible <GRUP> -i <INVENTORY> -m command -a "<PERINTAH>"
ansible <GRUP> -i <INVENTORY> -b -m command -a "<PERINTAH>"
ansible <GRUP> -i <INVENTORY> -b -m apt -a "name=<PAKET> state=present"
ansible <GRUP> -i <INVENTORY> -b -m apt -a "name=<PAKET> state=absent"
ansible <GRUP> -i <INVENTORY> -m copy -a "content='<ISI>\n' dest=<PATH>"
ansible <GRUP> -i <INVENTORY> -m setup -a "filter=<FILTER>"
ansible-inventory -i <INVENTORY> --graph
```

Di repo ini `-i <INVENTORY>` nggak perlu kalau dijalanin dari folder `ansible/`.

## Repo ini

```bash
make up
make ping
make harden
make check
make vault
make vault-edit
make build
make deploy
make deploy APP_VERSION=<SHA> WEB_VERSION=<SHA>
make urls
make ssh HOST=<VM>
make status
make inventory
make stop
make destroy
```
