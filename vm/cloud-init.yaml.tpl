#cloud-config
# First boot only: create the account Ansible uses. Everything else (hardening,
# packages, services) is done by Ansible so it also works on a real VPS.
users:
  - default
  - name: deploy
    groups: [sudo]
    shell: /bin/bash
    sudo: "ALL=(ALL) NOPASSWD:ALL"
    lock_passwd: true
    ssh_authorized_keys:
      - ${SSH_PUBKEY}

package_update: true
packages:
  - python3
