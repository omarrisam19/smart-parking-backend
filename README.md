# Smart Parking System — Backend

Java 21 + Spring Boot 3 REST API that runs on **AWS EC2**. **Supabase** provides the PostgreSQL database and the live (Realtime) parking map.

## Architecture

```
 Mobile app / web demo ──HTTPS/HTTP──►  AWS EC2  (nginx :80 → Spring Boot :8080)
 Exit-gate phone/camera ──plate──────►   • auth (bcrypt + JWT), host PIN, device key
                                          • all business rules (pay, fines, QR, reservations)
                                                    │ JDBC (Session pooler, SSL)
                                                    ▼
                                         Supabase PostgreSQL
                                          • tables, constraints, RLS
                                          • Realtime on `spots` ──► app / LED signs get live map updates
```

| Layer | Runs on | Responsibilities |
|---|---|---|
| API | **EC2** | Every endpoint in the spec, validation, transactions, auth, fine calculation |
| Database | **Supabase** | Source of truth; unique indexes make double-booking impossible even under race conditions |
| Live map | **Supabase Realtime** | Clients subscribe to `spots` changes directly, with no polling of EC2 |

Why this split works:
- **Writes only go through EC2.** The anon key can only *read* `spots`. Every other table has RLS turned on and no policies, so it can't be reached from the client.
- **`spots` holds no personal data.** Plates are stored in `parking_sessions` and `reservations`, so the public map is safe to expose.
- **No IP is hard-coded.** The EC2 address, DB credentials and secrets all come from `.env`. nginx uses `server_name _`, so a new public IP after a server reset needs no config change.

## 1. Set up Supabase

1. Create a project at supabase.com.
2. In **SQL Editor**, run `supabase/migrations/001_schema.sql` and then `002_seed_and_realtime.sql`.
3. Go to **Project Settings → Database → Connect** and copy the **Session pooler** connection details. EC2 is IPv4-only by default, and Supabase's direct host is IPv6, so you need the pooler.
   - JDBC URL: `jdbc:postgresql://aws-0-<region>.pooler.supabase.com:5432/postgres?sslmode=require`
   - User: `postgres.<project-ref>`

## 2. Run locally

```bash
cp .env.example .env      # fill in the values
set -a; source .env; set +a
mvn spring-boot:run       # → http://localhost:8080/api/spots
mvn test                  # unit tests for the parking rules
```

## 3. Deploy to EC2

1. Security group: open inbound **22** (your IP only) and **80** (and 443 if you add HTTPS). Do **not** open 8080.
2. Copy the project to the server: `scp -r smart-parking-backend ec2-user@<EC2_PUBLIC_IP>:~` (or use `git clone`).
3. On the server:
   ```bash
   cd smart-parking-backend
   ./deploy/ec2-setup.sh     # installs Docker + nginx, adds swap, creates .env
   nano .env                 # fill in Supabase + secrets
   ./deploy/deploy.sh        # builds and starts; prints the public URL
   ```
4. To ship an update: pull/copy the new code, then run `./deploy/deploy.sh` again. For logs: `sudo docker compose logs -f api`.

### ⚠️ HTTPS / mixed content
The web demo runs on `https://ranakaraca.github.io`. Browsers **block** an HTTPS page from calling a plain `http://<EC2_IP>` API. The native mobile app is not affected. To make the web demo work, use one of these:
- a free domain (e.g. DuckDNS) pointed at the EC2 IP, plus `sudo certbot --nginx`;
- an **AWS API Gateway HTTP API** in front of EC2, which gives an HTTPS URL; or
- testing the frontend from `http://localhost`.

## 4. Frontend / mobile integration

Keep the API address as a config value, never hard-coded:

```js
// config.js
export const API_BASE_URL = "<API_BASE_URL>";   // e.g. http://<EC2_PUBLIC_IP> or https://your-domain

async function api(path, { method = "GET", body, token } = {}) {
  const res = await fetch(`${API_BASE_URL}${path}`, {
    method,
    headers: { "Content-Type": "application/json", ...(token && { Authorization: `Bearer ${token}` }) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.error);
  return data;
}
```

Live map with Supabase Realtime (read-only, anon key):

```js
import { createClient } from "@supabase/supabase-js";
const supabase = createClient("<SUPABASE_URL>", "<SUPABASE_ANON_KEY>");

supabase.channel("spots")
  .on("postgres_changes", { event: "UPDATE", schema: "public", table: "spots" },
      ({ new: spot }) => updateSpotOnMap(spot.id, spot.status))
  .subscribe();
```

## 5. API reference

Base path: `/api`. Errors always look like `{ "error": "message", "status": 4xx }`.

**Who can call what**

| Caller | How | Plate rule |
|---|---|---|
| Customer | `Authorization: Bearer <token from login/register>` | `?plate=` is optional and must equal the account's own plate (otherwise 403) |
| Host | `Authorization: Bearer <token from /host/login>` | must pass `plate` explicitly |
| Exit-gate device | `X-Device-Key: <DEVICE_API_KEY>` | must pass `plate` explicitly |

These differ from the original spec, which accepted any `?plate=`. Without the plate check, anyone could read or end another driver's session.

| Endpoint | Auth | Notes |
|---|---|---|
| `POST /auth/register` | public | 409 if email **or plate** is already used. Plate is upper-cased, email lower-cased, bcrypt hash |
| `POST /auth/login` | public | 401 on bad credentials |
| `GET/PATCH /customer/profile` | customer | PATCH fields are all optional. A plate change moves sessions, reservations, payments, fines and support requests to the new plate |
| `GET /spots` | public | A host token adds `plate` / `reservedBy` per spot |
| `GET /qr/resolve?code=` | customer / staff | Accepts `P06`, `Q06`, `p6`, `…?qr=P06`, `…/spot/P06`. Returns `canProceed` plus a `reason` when it's false |
| `POST /reservations` | customer / staff | One active reservation per plate. Fails if the vehicle is already parked |
| `DELETE /reservations/current` | customer / staff | |
| `POST /parking/sessions/pay` | customer | `paidMinutes` ∈ 60/120/240/720 → ₺50/90/160/250. The **server sets the price**; a mismatched `paidAmount` gets a 400. Paying again at the same spot **extends** the session |
| `GET /parking/sessions/active` | customer / staff | `remainingMs`, `overdueMinutes`, `estimatedPenalty` |
| `POST /parking/sessions/end` | customer / staff | Creates an unpaid fine of `ceil(over/60)·60` when overdue |
| `GET /parking/history` | customer / staff | Latest 200 sessions |
| `GET /fines` | customer / staff | Includes `unpaidTotal` and `estimatedActiveFine` |
| `POST /fines/{id}/pay` | customer (own) / host | |
| `POST /exit/check` | host / device | Read-only. `simulatedMinutes` works only when `DEMO_MODE=true` |
| `POST /exit/leave` | host / device | **Exit camera saw the car leave.** Body `{ "plate": "34ABC123" }`. Ends the session, creates the fine if overdue, and frees the spot (the live map updates through Realtime). Returns the `/exit/check` fields plus `sessionEnded`, `completedSession`, `fineCreated` (null if none) and `spotStatus`. 404 if the plate has no active session. Also accepts `simulatedMinutes` (demo mode) |
| `POST/GET /support/requests` | customer (own) / host (all) | |
| `POST /host/login` | public | PIN from `HOST_PIN` |
| `PATCH /host/spots/{id}/status` | host | 403 for P37/P38. `occupied` requires `plate`. Optional `paidMinutes` (0 = unmetered, never fined) |
| `POST /host/reset` | host | Ends all sessions and reservations and restores the default map |
| `GET/POST/DELETE /host/vehicles` | host | DELETE gets a 409 while the vehicle is parked or reserved |
| `PATCH /host/support/{id}` | host | `{ "status": "Completed" }` |
| `GET /actuator/health` | public | For monitoring |

**Time format:** `entryTimestamp`, `expireTimestamp` and `endedAt` are epoch **milliseconds**. All other timestamps are ISO-8601 strings.

## Things to align with the team
- **Zone names**: only "North Row (Building Side)" is known (P06). The other zone names in `002_seed_and_realtime.sql` (`zone_for_spot`) are placeholders.
- **Payments are recorded, not charged.** There is no payment gateway; card or cash is only stored.
- **Reservations never expire** unless you set `RESERVATION_TTL_MINUTES`.
