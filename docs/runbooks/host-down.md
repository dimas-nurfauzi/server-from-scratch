# Server down or out of memory

Alerts: `HostDown` (node_exporter hasn't answered for 2 minutes),
`MemoryLow` (less than 10% available for 10 minutes).

## HostDown

1. **Is it the server or the network?**

   ```bash
   make status                   # lab: is the VM Running?
   ping -c 3 <ip>
   make ssh HOST=sfs-app
   ```

   On a VPS, check the provider's console and status page.

2. **Running but no SSH**: open the provider's web console (lab:
   `multipass shell sfs-app`, the emergency door kept in hardening) and look
   at `journalctl -b -p err`, `df -h`, `free -m`.
3. **Stopped**: start it (`make up` in the lab). Docker containers have
   `restart: unless-stopped`, so the stack comes back by itself; check with
   `make urls` and [app-down.md](app-down.md).
4. **Gone or won't boot**: [rebuild-server.md](rebuild-server.md).

## MemoryLow

```bash
make ssh HOST=sfs-app
free -m
sudo docker stats --no-stream
```

Each container has a `mem_limit`, so one container can't take the whole
server; Ollama (up to 2.5 GB while a model is loaded) is the largest. If a
container keeps growing, restart it to buy time
(`sudo docker compose restart <service>`) and look for the cause. If the
server is simply too small, give it more memory: lab `vm/hosts.conf` (needs
a rebuild, or `multipass set local.sfs-app.memory=6G` while stopped), VPS a
bigger plan.
