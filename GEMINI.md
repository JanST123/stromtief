# Stromtief — Architecture, Operations & Agent Guide

> **Project**: Stromtief ([stromtief.de](https://stromtief.de) / [app.stromtief.de](https://app.stromtief.de))  
> **Repository**: [https://github.com/JanST123/stromtief](https://github.com/JanST123/stromtief)  
> **Local Workspace**: `/Users/jan/dev/eos-smart-charge-ui`  
> **License**: MIT  

---

## 1. Project Overview & Core Concept

**Stromtief** is an open-source, mobile-first Smart Charging Planner for electric vehicles (EVs) utilizing dynamic electricity tariffs (e.g. Ostrom SimplyDynamic, Tibber, EPEX Spot day-ahead auction prices).

It is powered by the [Akkudoktor EOS](https://github.com/Akkudoktor-EOS/EOS) forecast engine to obtain official spot price predictions for Germany & Luxembourg (`DE-LU`) and Europe, computes battery charging windows, models hourly grid fees and VAT, and enables EV drivers to charge at the lowest possible electricity rates.

---

## 2. System Architecture

```mermaid
flowchart TD
    subgraph Internet
        UserBrowser["User Browser / PWA (app.stromtief.de)"]
        LandingVisitor["Landing Page Visitor (stromtief.de)"]
    end

    subgraph "Production VPS (185.241.34.36 / Debian 13)"
        Caddy["Caddy Reverse Proxy (Auto Let's Encrypt SSL, Ports 80 & 443)"]
        StaticLanding["/var/www/stromtief (HTML/CSS/JS Landing & Legal Pages)"]

        subgraph DockerNet ["Internal Docker Bridge: eos-internal"]
            UI["smart-charge-ui (Port 127.0.0.1:8505)<br/>FastAPI + Periodic Price Updater"]
            EOS["eos-backend (Port 8503 internal only)<br/>Akkudoktor EOS:latest"]
        end
    end

    subgraph Upstream
        EnergyCharts["Energy-Charts API (EPEX Spot DE-LU)"]
        Matomo["Matomo Analytics (piwik.jan8.de, Site 20, Cookieless)"]
    end

    UserBrowser -->|HTTPS /app.stromtief.de| Caddy
    LandingVisitor -->|HTTPS /stromtief.de| Caddy

    Caddy -->|Serve Static Files| StaticLanding
    Caddy -->|Reverse Proxy 127.0.0.1:8505| UI

    UI -->|HTTP /v1/prediction/series & update| EOS
    EOS -->|Fetch Day-Ahead Spot Prices| EnergyCharts
    UserBrowser -.->|Cookieless Event Tracking| Matomo
```

---

## 3. Production Infrastructure

- **Server IP**: `185.241.34.36` (Debian 13 Trixie)
- **SSH Alias**: `stromtief.de` (`ssh root@stromtief.de`)
- **System Resources**: 1 vCPU, 1 GB RAM, 2 GB Swap (`/swapfile`)
- **Webserver / Reverse Proxy**: Caddy (systemd service `caddy`)
- **Container Engine**: Docker CE + Docker Compose v2

### Key File Paths
- `/opt/stromtief/`: Git clone of application code (`docker-compose.yml`, `app.py`, `Dockerfile`, etc.)
- `/var/www/stromtief/`: Static landing page & legal pages (`index.html`, `impressum.html`, `datenschutz.html`, `haftungsausschluss.html`)
- `/etc/caddy/Caddyfile`: Reverse proxy and TLS routing configuration

---

## 4. Multi-Tenant Isolation & Security Model

EOS is intrinsically designed as a single-user home energy management system without authentication or tenant isolation. To safely provide it as a public web application:

1. **Network Isolation**: The EOS container (`akkudoktor/eos:latest`) runs inside the isolated bridge network `eos-internal`. **Zero EOS ports are published to the host or internet.**
2. **Read-Only Mode (`READ_ONLY_MODE=true`)**: The UI backend exposes only safe read-only operations. All user vehicle profiles, battery capacities, and deadlines remain strictly in the browser's `localStorage`.
3. **No Database & No Cookies**: 100% GDPR-compliant. No user credentials, no database, no session cookies.
4. **Localhost Binding**: The UI container port `8505` is exclusively bound to `127.0.0.1:8505`, preventing direct internet bypass of Caddy.

---

## 5. Critical Technical Learnings & Fixes

### 5.1 The Prediction Freeze (EOS Idle Behavior)
* **Problem**: Akkudoktor EOS only runs prediction queries if the Energy Management System (`ems.mode`) is actively running. On a default install, EMS is `DISABLED`. As a result, EOS fetched prices once on startup and never again, causing price predictions to end after 48 hours.
* **Solution**: `app.py` implements an automated background updater (`periodic_price_updater_loop` via FastAPI lifespan) running in a daemon thread:
  1. Runs every 20 minutes.
  2. Executes `POST /v1/prediction/update` on EOS.
  3. Updates the in-memory cache `_PRICE_CACHE` from `GET /v1/prediction/series`.
  4. Includes a proactive safeguard: if client requests detect that the latest available price slot is fewer than 8 hours in the future, an asynchronous background update is triggered immediately.

### 5.2 Day-Ahead Auction Timing
* EPEX Spot and Energy-Charts publish tomorrow's electricity prices daily between **12:45 and 13:30 CET**.
* The 20-minute update loop ensures that new day-ahead prices are ingested within minutes of publication.

### 5.3 Caddy Clean URLs
* The landing page uses extensionless URLs (e.g. `/impressum`, `/datenschutz`).
* In Caddy, this requires:
  ```caddyfile
  try_files {path} {path}.html {path}/index.html
  ```
  *(Avoid `=404` fallback at the end, which breaks root `/` loading).*

---

## 6. Docker & Caddy Configurations

### `/opt/stromtief/docker-compose.yml`
```yaml
services:
  eos:
    image: akkudoktor/eos:latest
    container_name: eos-backend
    restart: unless-stopped
    expose:
      - "8503"
    volumes:
      - eos-data:/eos/data
    environment:
      - EOS_DATA_DIR=/eos/data
    networks:
      - eos-internal

  smart-charge-ui:
    build: .
    container_name: eos-smart-charge-ui
    restart: unless-stopped
    ports:
      - "127.0.0.1:8505:8505"
    environment:
      - SMART_CHARGE_PORT=8505
      - EOS_API_URL=http://eos:8503
      - READ_ONLY_MODE=true
    networks:
      - eos-internal
    depends_on:
      - eos

volumes:
  eos-data:

networks:
  eos-internal:
    driver: bridge
```

### `/etc/caddy/Caddyfile`
```caddyfile
stromtief.de, www.stromtief.de {
    root * /var/www/stromtief
    encode gzip zstd
    file_server
    try_files {path} {path}.html {path}/index.html
}

app.stromtief.de {
    encode gzip zstd
    reverse_proxy 127.0.0.1:8505
}
```

---

## 7. Tariffs, Referral & Integrations

### Ostrom Referral Program
- **Referral Link**: `https://join.ostrom.de?referralCode=JANS2MXWNE`
- **Referral Code**: `JANS2MXWNE`
- **Default Grid Fee**: `17.0` ct/kWh netto (calculated with 19% VAT)

### Analytics
- **Provider**: Self-hosted Matomo on `https://piwik.jan8.de/`
- **Site ID**: `20`
- **Privacy Setting**: Cookieless (`_paq.push(['disableCookies']);`)

### Progressive Web App (PWA)
- Manifest: `/manifest.webmanifest`
- Service Worker: `/sw.js` (caches static shell, network-first for API)
- Icons: 192x192, 512x512, and maskable SVG/PNG

### WordPress Blog Integration (`janpedia.de`)
Published via WordPress REST API:
- **German Article**: Post ID `759` (`https://janpedia.de/?p=759`)
- **English Article**: Post ID `763` (`https://janpedia.de/en/?p=763`)
- Connected via Polylang translation group.

---

## 8. Deployment & Operational Commands

### Deploy Local Code to Production
```bash
# On local machine:
git add .
git commit -m "Your commit message"
git push origin main

# Deploy to VPS:
ssh stromtief.de "cd /opt/stromtief && git pull && docker compose up -d --build smart-charge-ui && cp -r landing/* /var/www/stromtief/ && systemctl reload caddy"
```

### Server Health Checks & Troubleshooting
```bash
# Check Docker containers:
ssh stromtief.de "docker compose -f /opt/stromtief/docker-compose.yml ps"

# Check live logs of price updater:
ssh stromtief.de "docker compose -f /opt/stromtief/docker-compose.yml logs -f smart-charge-ui"

# Manually trigger EOS price prediction update:
ssh stromtief.de 'docker exec eos-backend python3 -c "import urllib.request; req = urllib.request.Request(\"http://127.0.0.1:8503/v1/prediction/update\", data=b\"{}\", headers={\"Content-Type\": \"application/json\"}); print(urllib.request.urlopen(req).status)"'

# Check Caddy logs:
ssh stromtief.de "journalctl -u caddy -n 50 --no-pager"

# Check memory and swap usage:
ssh stromtief.de "free -m"
```
