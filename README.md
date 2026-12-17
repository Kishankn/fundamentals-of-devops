# ZeroDowntime — Automated Blue-Green Deployment Platform

A beginner-friendly Blue-Green deployment demo built with **Python, Flask, HTML/CSS, Pytest, Docker, Docker Compose, Nginx, Bash, Git, and GitHub Actions**, designed to run locally on **Windows 11 + WSL 2 (Ubuntu)**.

## Architecture Overview

1. **Flask App (`app/`)**: Serves a visible environment banner (`BLUE – Version 1` or `GREEN – Version 2`) on `/` and a JSON health endpoint on `/health` (returns HTTP `200` when `APP_HEALTHY=true` and `503` when `APP_HEALTHY=false`).
2. **Docker & Compose (`Dockerfile`, `docker-compose.yml`)**: Runs two isolated app containers (`blue` and `green`) plus a single `nginx` reverse proxy exposed on `http://localhost:8080`.
3. **Nginx Upstream Switching (`nginx/`)**: `nginx.conf` includes `nginx/upstreams/active.conf`. Switching traffic swaps `active.conf` between `blue.conf` and `green.conf` and executes `nginx -t && nginx -s reload`.
4. **Health-Check Gating & Rollback (`scripts/`)**:
   - `scripts/deploy.sh`: Detects the active color, builds and recreates **only** the inactive color (`--no-deps`), polls `/health`, and switches Nginx only if the new container responds `200` with `"status": "healthy"`.
   - `scripts/switch.sh`: Verifies `/health`, updates `active.conf`, tests config (`nginx -t`), and reloads Nginx gracefully.
   - `scripts/rollback.sh`: Switches `active.conf` back to the still-running previous environment and reloads Nginx.
   - `scripts/log_event.sh`: Appends timestamped events to `logs/deployments.log`.
5. **CI/CD (`/.github/workflows/deploy.yml`)**: Runs `pytest` on every push, builds the image, deploys to the inactive color with health-check gating, rolls back on failure, and uploads `logs/deployments.log`.

## Repository Layout

```text
.
├── .github/workflows/deploy.yml
├── app/
│   ├── __init__.py
│   ├── app.py
│   ├── static/style.css
│   └── templates/index.html
├── nginx/
│   ├── nginx.conf
│   └── upstreams/
│       ├── active.conf
│       ├── blue.conf
│       └── green.conf
├── scripts/
│   ├── deploy.sh
│   ├── log_event.sh
│   ├── rollback.sh
│   └── switch.sh
├── tests/
│   └── test_app.py
├── .dockerignore
├── .gitattributes
├── .gitignore
├── Dockerfile
├── docker-compose.yml
├── requirements.txt
└── README.md
```

## Prerequisites (Windows 11 + WSL 2 Ubuntu)

- WSL 2 with Ubuntu installed (`wsl --install` from PowerShell if not yet set up).
- Docker Desktop for Windows with **WSL 2 integration enabled** (or Docker Engine + Compose plugin inside WSL 2 Ubuntu).
- Python 3.12+ and `pip` in WSL 2 Ubuntu (for running `pytest` locally).

## Running Locally in WSL 2

Open your **WSL 2 Ubuntu** terminal in the project directory (for example, `cd /mnt/c/Users/kisha/ZERODOWNTIME`) and make the Bash scripts executable:

```bash
chmod +x scripts/*.sh
```

### 1. Run Unit Tests

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
pytest -v
```

### 2. Start the Initial Blue-Green Stack

```bash
docker compose up -d --build
```

Verify both the root page and health endpoint through Nginx (`http://localhost:8080`):

```bash
curl -s http://localhost:8080/health
curl -s http://localhost:8080/ | grep "BLUE"
```

Open `http://localhost:8080` in your Windows browser — you should see **BLUE – Version 1**.

### 3. Deploy Version 2 to Green (Zero-Downtime Switch)

```bash
./scripts/deploy.sh "Version 2"
```

Check the browser (`http://localhost:8080`) or run:

```bash
curl -s http://localhost:8080/health
```

You should now see **GREEN – Version 2**, while `zerodowntime-blue` remains running in standby with `Version 1`.

### 4. Roll Back to Blue (Version 1)

```bash
./scripts/rollback.sh "Reverting to Version 1"
curl -s http://localhost:8080/health
```

Nginx immediately points back to **BLUE – Version 1** without rebuilding any container.

### 5. Simulate a Broken Deployment (Automatic Rollback / Health Gate)

With `blue` active at `Version 1`, simulate deploying a broken `Version 2-broken` to `green`:

```bash
./scripts/deploy.sh "Version 2-broken" --healthy=false
```

`deploy.sh` builds and starts `green` with `APP_HEALTHY=false`, sees HTTP `503` on `/health`, aborts the Nginx switch, keeps traffic on `blue`, and logs the rollback event.

### 6. Inspect Deployment Logs

```bash
cat logs/deployments.log
```

## Honest Limits of "Zero Downtime" on a Single Host

This project demonstrates **zero-downtime application switching**, not 100% fault-tolerant high availability:

- **How the demo minimizes drops**:
  - The active container (`blue` or `green`) is never stopped or recreated during a deploy (`--no-deps`).
  - Traffic never shifts until the inactive container passes live `/health` checks.
  - `nginx -s reload` sends `SIGHUP` to Nginx: new worker processes accept new connections using the updated `active.conf` while old workers finish serving in-flight HTTP requests before exiting.
- **Where a brief interruption can still occur on a single laptop**:
  - **Nginx container or host restart**: There is only one `nginx` process and one Docker host; restarting `nginx`, Docker Desktop, or WSL 2 interrupts all traffic.
  - **Resource contention during builds**: Running `docker compose build` on the same laptop CPU/disk as the live container can cause temporary latency spikes.
  - **Long-lived connections / WebSockets**: `nginx -s reload` gracefully drains standard HTTP requests, but long-lived connections exceeding worker shutdown limits can still reset.

## Future Scope (Out of Scope for This Version)

- Multi-node orchestration with Kubernetes
- Cloud load balancers and managed container registries
- Observability dashboards with Prometheus and Grafana
- Automated Slack or email alerting on rollback

## Verification Checklist

1. **Unit tests pass**: `pytest -v` passes all 5 tests in `tests/test_app.py`.
2. **Baseline stack runs behind Nginx**: `docker compose up -d --build` starts `blue`, `green`, and `nginx`; `curl -s http://localhost:8080/health` returns `200` with `"color": "blue"` and `"version": "Version 1"`.
3. **Both containers respond through Nginx**:
   - `./scripts/switch.sh green` switches `http://localhost:8080/` to **GREEN**.
   - `./scripts/switch.sh blue` switches `http://localhost:8080/` back to **BLUE**.
4. **Blue-to-Green Version 2 deployment works**: `./scripts/deploy.sh "Version 2"` builds `green`, passes `/health`, reloads Nginx, and `http://localhost:8080/` displays **GREEN – Version 2**.
5. **Manual rollback restores Version 1**: `./scripts/rollback.sh` switches Nginx back to **BLUE – Version 1**.
6. **Broken Green triggers rollback/health gate**: `./scripts/deploy.sh "Version 2-broken" --healthy=false` fails `/health`, keeps Nginx on `blue`, exits non-zero, and `http://localhost:8080/` still shows **BLUE – Version 1**.
7. **Deployment log records every event**: `cat logs/deployments.log` shows timestamped entries with target color, version, health result, and switch/rollback outcome.
