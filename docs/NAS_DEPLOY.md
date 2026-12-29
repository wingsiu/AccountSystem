# NAS Docker deploy (reusable)

## Already done on this NAS (reuse for any app)

| Piece | Value |
|--------|--------|
| SSH alias | `diskstation` |
| Host / port | `192.168.0.109:9222` |
| User | `alpha` |
| Auth | SSH key (no password for SSH) |
| Passwordless Docker | `sudo -n /usr/local/bin/docker …` (sudoers file `/etc/sudoers.d/print-portal-docker`) |
| Deploy home | `/volume1/homes/alpha/` |
| Docker binary | `/usr/local/bin/docker` |
| `alpha` uid/gid | `1035:100` (use if container must write NAS shares) |

You do **not** need to re-run `nas-enable-passwordless-docker.sh` for a second app.

---

## Pattern to copy (per new app)

1. **Project on Mac** with a `Dockerfile` (and optional `.env` for secrets).
2. **Deploy path on NAS**, e.g. `/volume1/homes/alpha/my-other-app`
3. **Container name** unique (not `print-portal`)
4. **Host port** unique (print-portal uses **8088** + `--network host`)
5. Script flow:
   - `tar` project → `ssh diskstation` extract into deploy path
   - `sudo -n /usr/local/bin/docker build -t my-app:latest .`
   - `sudo -n /usr/local/bin/docker rm -f my-app`
   - `sudo -n /usr/local/bin/docker run -d --name my-app --restart always …`

Reference scripts (when present in a repo):

- `scripts/nas-enable-passwordless-docker.sh` — one-time sudoers
- `scripts/nas-docker-run.sh` — sync + build + run

---

## Checklist for another chat / agent

```
NAS deploy (already configured):
- ssh diskstation  (alpha@192.168.0.109:9222, key auth)
- passwordless: sudo -n /usr/local/bin/docker
- deploy under /volume1/homes/alpha/<app-name>
- user alpha uid 1035 gid 100 if volume mounts need write access
- print-portal already uses port 8088 and container name print-portal — pick different name + port
- do not overwrite /etc/sudoers.d/print-portal-docker
- create .env on NAS once for secrets; exclude .env from tar sync
- prefer: sync via tar|ssh, then remote docker build/run (same as nas-docker-run.sh)
```

---

## Per-app decisions — AccountSystem

| Item | Value |
|------|--------|
| Deploy path | `/volume1/homes/alpha/accountsystem` |
| Container name | `accountsystem` |
| Image | `accountsystem:latest` |
| Host port | **8090** → container 8080 (`-p 8090:8080`) |
| Network | bridge (not host; 8088/8080 already used) |
| `.env` | `${DEPLOY}/.env` on NAS only (DB_*, JWT_SECRET, `PRINT_PORTAL_PASSWORD`, …) |
| Print portal | `PRINT_PORTAL_URL=http://ans4u.myds.me:8088` (proxy to Epson via IPP) |
| Persistent data | `${DEPLOY}/data` → `/app/data` (receipt photos + `payer-fingerprints.json`) |
| Run user | default image user (no `--user 1035:100` unless mounting shares) |
| Deploy script (preferred) | `./scripts/nas-docker-run-macbuild.sh` — **build on Mac**, load+run on NAS |
| Deploy script (fallback) | `./scripts/nas-docker-run.sh` — build on NAS (slow) |

```bash
# From Mac after finishing a feature (recommended)
./scripts/nas-docker-run-macbuild.sh

# Fallback: compile on NAS (slow)
./scripts/nas-docker-run.sh
```

Open: `http://192.168.0.109:8090` (LAN) or forward 8090 for `http://ans4u.myds.me:8090`.

---

## Don’t

- Reuse container name `print-portal` or port `8088` unless replacing it
- Broaden sudoers beyond `docker`
- Commit `.env` / passwords into git
