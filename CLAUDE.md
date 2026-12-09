# CLAUDE.md — Smart Parking System backend

## Project context
- University team project (Istanbul Okan University, "P09 Smart Parking System" / Okan Park).
- I (Amro) own the **backend**. Other teammates build the frontend (web demo at https://ranakaraca.github.io/smart-parking-system/), the mobile app, and the plate-recognition/camera part.
- The API contract the team agreed on is documented in README.md → "API reference". Do not change endpoint paths or response field names without flagging it — the frontend depends on them.
- I'm developing on a **Windows laptop** (PowerShell, VS Code). Give Windows/PowerShell commands, not bash, unless we're on the EC2 server.

## Architecture (decided — keep it)
- **Java 21 + Spring Boot 3** (team asked for Java), JdbcTemplate (no JPA), Maven.
- **AWS EC2** runs the API: Docker + nginx reverse proxy (port 80 → 8080). Deploy scripts in `deploy/`.
- **Supabase** = PostgreSQL database (via **Session pooler**, IPv4) + Realtime on the `spots` table for the live map.
- Business logic lives in the Java services; the DB enforces integrity with partial unique indexes (one active session/reservation per plate and per spot).
- `spots` table must stay free of personal data (no plates) because the anon key can read it. All other tables: RLS on, no policies.
- Auth: bcrypt + JWT issued by our API (not Supabase Auth). Roles: customer (JWT), host (JWT from PIN login), device (X-Device-Key header for the exit-gate phone).
- Customers may only access their own plate; the server sets prices from the tariff (60/120/240/720 min → ₺50/90/160/250). Penalty = ceil(overMinutes/60) × ₺60.

## Hard rules from the team
- **Never hard-code the EC2 IP** (teammate Emre: it changes when the server is reset). Everything environment-specific comes from `.env` (see `.env.example`).
- **Never commit `.env`**, the DB password, JWT secret, or the Supabase `service_role` key.
- For now, **keep the backend separate** (run locally against Supabase); deploy to EC2 only when the team is ready to integrate.

## Status
- ✅ **Step 1 done (2026-12-09):** Oracle JDK 21 (`C:\Program Files\Java\jdk-21`, set as user `JAVA_HOME`), Maven 3.10.2 (`C:\Users\OMER\tools\apache-maven-3.10.2`, on user PATH), Git 2.56, VS Code Java + Spring Boot extensions. Java 26 is still installed and first on PATH for `java`; Maven/VS Code use `JAVA_HOME` (21).
- `mvn test` builds against real Spring Boot 3.4.1 and the 3 `ParkingRules` unit tests pass. Schema was tested on local Postgres.
- Added `.gitattributes` (LF for deploy files) and `scripts/smoke-test.ps1` (end-to-end test for step 8). Not yet run.
- ⏭️ **Step 2 skipped for now (2026-12-09):** empty private repo created at https://github.com/omarrisam19/smart-parking-backend, but the local folder is not a git repo yet (no `git init`/commit/push, git user.name/email not set). Must be done before EC2 (step 11 clones it).
- ✅ **Step 3 done (2026-12-09):** Supabase project created (Frankfurt, free plan). DB password saved by Amro outside the repo.
- ✅ **Step 4 done (2026-12-09):** `001_schema.sql` + `002_seed_and_realtime.sql` run in Supabase SQL Editor; `spots` check = 59 available / 2 disabled.
- ✅ **Step 5 done (2026-12-09):** Session pooler host `aws-0-eu-central-1.pooler.supabase.com:5432`, user `postgres.kwcmlyquevojifneieei`. DB password was pasted in chat once → Amro to reset it; the new one lives only in `.env`.
- ✅ **Step 6 done (2026-12-09):** `.env` created (no inline comments; random `JWT_SECRET` 64 chars + `DEVICE_API_KEY` 32 chars generated locally; `HOST_PIN=1234`, `DEMO_MODE=true` for local only). New DB password filled in by Amro.
- ✅ **Step 7 done (2026-12-10):** API runs locally from VS Code (F5, "Smart Parking API (uses .env)") against Supabase. `/actuator/health` = UP, `/api/spots` = 61 spots (59 available, 2 disabled). No code changes were needed.
- ✅ **Step 8 done (2026-12-10):** `scripts/smoke-test.ps1` = ALL 66 CHECKS PASSED against local API + Supabase (auth, plate ownership, QR, reservations, pay/extend, exit check incl. device key + simulated penalty, end session, history, fines, support, host actions). Only fix needed was in the test script itself (PS 5.1 returns actuator JSON as bytes). Not yet covered: a real overdue session creating a fine + paying it (`POST /fines/{id}/pay`), Supabase Realtime updates, anon-key access to non-`spots` tables. Test users `smoke.*@example.com` / plates `TA…`/`TB…` remain in the DB.
- ⏭️ **Step 9 skipped for now (2026-12-10):** WhatsApp team message drafted (endpoints, Supabase URL + anon key placeholder, Realtime snippet, open questions) but not sent. Device key + host PIN to be shared privately, never in the group.
- **Next:** step 2 (push to GitHub, required before EC2), then step 10 (ask Emre for EC2 SSH access).
- Open items: real zone names (only P06 = "North Row (Building Side)" is known; others in `002_seed_and_realtime.sql` are placeholders), HTTPS for the GitHub Pages frontend (mixed content), payments are recorded but not actually charged.

## Plan (step by step — I say "done" after each)
1. Install JDK 21, Maven, Git, VS Code Java + Spring Boot extensions
2. Put the code on GitHub (private repo)
3. Create the Supabase project (Frankfurt region)
4. Run `001_schema.sql` then `002_seed_and_realtime.sql` in Supabase SQL Editor
5. Copy the Session pooler connection details
6. Create `.env` from `.env.example`
7. Run locally (VS Code launch config with `envFile`)
8. Test the main flow (register → QR resolve → pay → exit check)
9. Share API docs + Supabase URL/anon key with the team
10–18. EC2: get SSH access from Emre, clone, `deploy/ec2-setup.sh`, fill `.env`, `deploy/deploy.sh`, test, HTTPS via DuckDNS + certbot, update with `git pull && ./deploy/deploy.sh`

## Useful commands
- Run tests: `mvn test`
- Run app: VS Code Run/Debug (launch.json uses `.env`), or `mvn spring-boot:run` with env vars set
- Health check: `GET http://localhost:8080/actuator/health`
- End-to-end smoke test (step 8, API must be running): `powershell -ExecutionPolicy Bypass -File scripts\smoke-test.ps1` (add `-BaseUrl http://<EC2_PUBLIC_IP> -DeviceKey <key>` to test the server)
- `.gitattributes` keeps `*.sh`, `Dockerfile`, `*.yml`, `*.conf`, `*.sql` as LF so the deploy scripts work on EC2 when committed from Windows
