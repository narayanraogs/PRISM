# CORE ↔ Host Software Remote Operations Protocol Specification

**Version**: `1.0`  
**Transport**: WebSocket (`RFC 6455`) + UTF-8 JSON  
**Endpoint**: `ws://<host>:<port>/ws/remote`  
**Audience**: CORE Client Designers & Host Checkout/Equipment Software Designers  
**Reference Implementation Example**: **CSRSP v4.1** (Checkout Software for Remote Sensing Payloads)

---

## 1. Purpose & Design Philosophy

This document defines a **standardized, reusable remote-control protocol** between **CORE** (the central automated test/checkout controller) and any **Host Software** (such as CSRSP, RF/demodulator controllers, payload checkout stations, or test simulators).

By adopting one common WebSocket + JSON envelope, capability self-discovery contract, state model, and responsibility split across all host applications:
- **CORE** implements a single transport & request/event engine (`remote_set`, `remote_read`, `remote_action`, `remote_wait`) and dynamically discovers each host's parameters, valid options, actions, and events via `ACTION "describe"` — enabling offline static validation/autocomplete in `C3`, fail-fast waiting in `CTEx`, and zero-code onboarding of future host software.
- **Host Software** teams implement a thin WebSocket adapter over their existing local operations without binary framing, byte-padding, or custom TCP parsers.
- **Local Operators** retain full visibility and safe coexistence with automated CORE runs via optional read-only Remote UI mirroring.

### Core Principles
1. **JSON over WebSocket (Zero Binary Framing)**: RFC 6455 guarantees message framing and built-in Ping/Pong liveness; JSON eliminates endianness, word-length arithmetic, and byte-padding bugs.
2. **Zero-Hardcoding Self-Discovery (`describe`)**: Every host exposes a strictly read-only `ACTION "describe"` manifest returning live `set_params`, `read_keys`, `actions`, `events`, and a deterministic `capabilities_hash`, plus an optional `capabilities_changed` push event on live configuration updates.
3. **Native Connection Presence**: Opening `/ws/remote` immediately signals to the Host Software (and its connected operator UIs) that CORE is attached; closing or dropping the socket signals detachment.
4. **Transport Status (`ok`) vs Domain Outcome (`data`)**:
   - Top-level `"ok": true` strictly means *the request was valid and executed*.
   - Domain outcomes (e.g. receiver unlocked, telemetry warnings/errors, BER parameter means) are always returned inside `"data"`, never disguised as protocol failures.
5. **Mutual Exclusion on Active Operations (Not on Connection)**:
   - Keeping CORE connected on standby **must not** block local operators from running manual local operations.
   - Mutual exclusion applies **only while an operation is actively executing**: an active local run rejects CORE's start request with `BUSY`; an active CORE run blocks local starts (`409 Conflict`) until finished.
6. **No Interactive Auth — Dedicated IP Whitelist**:
   - Software-to-software automation requires no login/password handshake.
   - Access is controlled by a dedicated `remote.allowed_ips` whitelist and `remote.enabled` kill-switch in the host's configuration.

---

## 2. Responsibilities Split

### 2.1 CORE (WebSocket Client) Responsibilities
| Area | Responsibility |
|---|---|
| **Connection & Reconnect** | Connect to `ws://<host>:<port>/ws/remote` (optionally `?events=false` for strict Request/Reply mode). Implement automatic reconnect with bounded exponential backoff (e.g. `1s → 2s → 5s → 10s`) and respond to RFC 6455 `Ping` frames automatically. Parse structured JSON error bodies on HTTP `403`/`409` upgrade rejections for cleanroom operator diagnostics. |
| **Capability Discovery & Caching** | On connect (when `connected.data.capabilities_hash` differs from cache or is absent), on `capabilities_changed` event, or on manual Refresh, invoke `ACTION "describe"` and cache the manifest in CORE's database for offline `C3` validation/autocomplete and `CTEx` fail-fast event handling. |
| **Full-Duplex Demuxing** | Run a dedicated reader goroutine that inspects `"kind"`: route `"response"` messages to waiting callers by `request_id`, and dispatch `"event"` messages to an async event handler/channel. **Never** assume the next frame read after a `WriteJSON` is the matching response (an async event may arrive in between). |
| **Unique `request_id`** | Generate a unique non-empty `request_id` per request (e.g. monotonic counter or UUID) and enforce per-request client timeouts. |
| **Atomic Parameter Staging** | Stage required parameters with `SET` (and optionally verify via `READ`) before issuing `ACTION` commands. Do not assume previous runs' parameters persist across host restarts. |
| **Status Separation** | Check `resp.ok` first for command/transport success; then inspect `resp.data` for domain results (lock status, warning/error counts, measurement means). |
| **Fail-Fast Waiting** | When waiting on a terminal event (`remote_wait`), immediately fail the wait if any event marked `is_error: true` in `describe.events` (e.g. `acquisition_failed`) arrives for the active `session_id`/`acquisition_id`. |
| **Contention Handling (`BUSY`)** | Handle `code: "BUSY"` gracefully (e.g., alert test operator or retry/abort test step) when a local operator is actively using the host hardware. |
| **Reconnect State Recovery** | On reconnect, read the initial `"connected"` event (or issue `READ ["state", ...]`) to resynchronize if a bounded or grace-window operation is already running on the host. |
| **Clean Shutdown** | Issue `stop_*` for any active `USER_DEFINED` operation before closing the WebSocket cleanly (`CloseNormalClosure`). |

### 2.2 Host Software (WebSocket Server) Responsibilities
| Area | Responsibility |
|---|---|
| **Single-Port Hosting & Access Control** | Expose `/ws/remote` on the host's existing HTTP server port. Enforce `remote.enabled` (`403 Forbidden`), `remote.allowed_ips` (`403 Forbidden`), and single-controller exclusivity (`409 Conflict`), returning structured JSON error bodies (see Section 2.3). |
| **Self-Describing Manifest (`describe`)** | Implement the reserved `ACTION "describe"` (Section 4.6) strictly read-only in all states (including `RUNNING`, `PROCESSING`, and `local_busy: true`) populated live from the host's active configuration/database. Emit `capabilities_changed` whenever live DB/config mutations alter capabilities while CORE is connected. |
| **Thread-Safe Writing & Keepalive** | Use a single dedicated writer goroutine per connection with write deadlines. Send RFC 6455 `Ping` frames every `10s` with a `25s` `Pong` read deadline to detect silent network drops / cable pulls. |
| **Atomic `SET` Validation** | Validate all fields in a `SET` request against the host's authoritative config/database before mutating state. If any field is invalid, reject the entire request (`INVALID_PARAM` / `UNKNOWN_PARAM`) with zero partial updates. Reject `SET` while a remote operation is `RUNNING` or `PROCESSING` (`INVALID_STATE`). |
| **Active-Operation Mutual Exclusion** | Allow local operators to operate freely while CORE is merely connected and `IDLE`. Enforce a shared execution lock so: (a) local start fails with `409 Conflict` while a CORE operation is active, and (b) CORE `start_*` fails with `ok: false, code: "BUSY"` while a local operation is active. Never allow CORE to stop a local operator's run (`INVALID_STATE`). |
| **Non-Blocking Stop & Race-Free Finalization** | When receiving a `stop_*` action, initiate graceful stop immediately and return `ok: true` (`state: "PROCESSING"`) without blocking the WebSocket for pipeline draining or archival. Commit `state: "COMPLETED"` and the finalized summary **before** emitting `"event": "results_ready"` so an immediate `check_data`, `SET`, or `start_*` never races. |
| **Safe Unexpected-Disconnect Handling** | When CORE disconnects mid-operation: (a) allow self-terminating operations (`FRAME_BASED`, `TIME_BASED`) to finish cleanly; (b) for unbounded (`USER_DEFINED`) operations, wait `disconnect_grace_sec` seconds (default `30s`; `0` = stop immediately) and gracefully stop & finalize if CORE does not reconnect in time. Cancel the timer if CORE reconnects within the grace window. |
| **Operator UI Mirroring** | Broadcast live `remote_state` to all connected operator UIs. Display a **Local \| Remote** switch whenever CORE is connected (defaulting to **Local** so ongoing work is never interrupted). In **Remote** view, render a read-only live mirror of CORE's staged parameters, active execution telemetry, and final results. |
| **Audit Logging** | Log every connect, disconnect, `SET`, `READ`, `ACTION`, response `code`, and emitted `event` with client IP, `request_id`, and timestamp. |

### 2.3 HTTP Upgrade Rejection Payloads (`403` / `409`)
When `/ws/remote` rejects a connection prior to WebSocket upgrade, the host MUST return `Content-Type: application/json` with a machine-readable `code` and operator-facing `message` (alongside legacy `error`):

| HTTP Status | Condition | JSON Response Body |
|---|---|---|
| `403 Forbidden` | `remote.enabled == false` | `{"code": "REMOTE_DISABLED", "message": "Remote control is disabled in host configuration", "error": "remote control disabled"}` |
| `403 Forbidden` | Client IP not in `remote.allowed_ips` | `{"code": "IP_NOT_ALLOWED", "message": "Client IP <ip> is not in remote.allowed_ips", "error": "client IP not allowed for remote control"}` |
| `409 Conflict` | Another CORE controller is already connected | `{"code": "ALREADY_CONNECTED", "message": "Another remote controller is already connected from <ip>", "error": "another remote controller is already connected", "client_ip": "<ip>"}` |

---

## 3. Host Configuration Standard (`config.json`)

Every compliant host software should expose a `remote` configuration section:

```json
{
  "remote": {
    "enabled": true,
    "allowed_ips": ["127.0.0.1", "::1", "172.20.*"],
    "disconnect_grace_sec": 30
  }
}
```

| Field | Type | Default | Description |
|---|---|---|---|
| `enabled` | `bool` | `true` | Enables or disables `/ws/remote`. |
| `allowed_ips` | `[]string` | `["127.0.0.1", "::1"]` | Dedicated IP allowlist for CORE clients (supports exact IPv4/IPv6, prefix wildcards like `172.20.*`, or `"*"` for open lab benches). Kept separate from operator UI IP whitelists. |
| `disconnect_grace_sec` | `int` | `30` | Seconds to wait before auto-stopping an unbounded (`USER_DEFINED`) remote operation after an unexpected CORE disconnect (`0` = stop immediately). |

---

## 4. Universal Wire Protocol (`v1.0`)

All messages are single UTF-8 JSON objects carried in WebSocket Text frames.

### 4.1 Message Envelopes

#### Client → Host: Request (`"kind": "request"`)
```json
{
  "version": "1.0",
  "kind": "request",
  "request_id": "req-0001",
  "type": "set" | "read" | "action",
  "params": {},
  "action": "",
  "args": {}
}
```
- `set`: carries `"params": { "<key>": <value>, ... }` (JSON object).
- `read`: carries `"params": ["<key1>", "<key2>"]` (JSON string array; omit or `[]` to read all).
- `action`: carries `"action": "<action_name>"` and optional `"args": { ... }`.

#### Host → Client: Response (`"kind": "response"`)
```json
{
  "version": "1.0",
  "kind": "response",
  "request_id": "req-0001",
  "type": "set" | "read" | "action",
  "ok": true,
  "code": "OK",
  "message": "Human-readable status or error details",
  "data": {},
  "timestamp": "2026-11-26T08:00:00Z"
}
```

#### Host → Client: Unsolicited Event (`"kind": "event"`)
```json
{
  "version": "1.0",
  "kind": "event",
  "event": "<event_name>",
  "data": {},
  "timestamp": "2026-11-26T08:00:05Z"
}
```
*(Clients that only want synchronous Request/Reply may connect to `/ws/remote?events=false` to suppress `"event"` frames.)*

### 4.2 Standard Error `code` Registry
All host software must use these canonical codes (and may add namespaced host-specific codes only if necessary):

| `code` | `ok` | Meaning |
|---|---|---|
| `OK` | `true` | Command parsed, validated, and executed. |
| `INVALID_PACKET` | `false` | Malformed JSON, missing `request_id`/`kind`/`type`, or unsupported protocol `version`/`type`. |
| `INVALID_PARAM` | `false` | Parameter value failed validation (bad type, out of range, or not found in host config/DB). |
| `UNKNOWN_PARAM` | `false` | Unrecognized parameter key in `SET` or `READ`. |
| `UNKNOWN_ACTION` | `false` | Unrecognized `action` name in `ACTION`. |
| `INVALID_STATE` | `false` | Command not permitted in current host state (e.g. `SET` while `RUNNING`, `stop` while `IDLE`). |
| `BUSY` | `false` | Another operation (e.g., local operator run) currently holds the hardware/execution lock. |
| `HARDWARE_NOT_LOCKED` | `false` | Required ground equipment / receiver lock check failed before starting operation. |
| `IN_PROGRESS` | `false` | Result query (`check_data`) called before the active operation has finished processing. |
| `NOT_FOUND` | `false` | No completed remote operation or requested ID exists. |
| `INTERNAL_ERROR` | `false` | Unexpected host runtime failure (details in `message`). |

### 4.3 Standard Execution State Machine
Every host tracks a deterministic remote operation state:

```mermaid
stateDiagram-v2
    [*] --> IDLE: CORE connects
    IDLE --> IDLE: describe / SET / READ / pre-checks / reset_params
    IDLE --> RUNNING: start_* (not BUSY & pre-checks pass)
    RUNNING --> PROCESSING: stop_* / limit reached / grace timeout
    PROCESSING --> COMPLETED: commit state & summary, then emit results_ready
    RUNNING --> FAILED: fatal runtime error (emit *_failed)
    PROCESSING --> FAILED: fatal processing error (emit *_failed)
    COMPLETED --> IDLE: SET / reset_params
    COMPLETED --> RUNNING: start_*
    FAILED --> IDLE: SET / reset_params
    FAILED --> RUNNING: start_*
```

*(Note: `ACTION "describe"`, `READ`, and read-only status queries are permitted in **all** states without altering state.)*

### 4.4 Mandatory Common `connected` Event & Identity Discovery
Immediately upon WebSocket upgrade (when `events=true`), every host sends a `"connected"` event so CORE can verify identity, check whether its cached `capabilities_hash` is still fresh, and resynchronize state:

```json
{
  "version": "1.0",
  "kind": "event",
  "event": "connected",
  "data": {
    "protocol_version": "1.0",
    "software": "csrsp",
    "software_version": "v4.1.0",
    "satellite": "Oceansat-3A",
    "system_name": "PCC-M",
    "test_phase": "TVAC",
    "capabilities_hash": "sha256:9f84c2...",
    "state": "IDLE",
    "mode_type": "",
    "session_id": "",
    "acquisition_id": 0,
    "local_busy": false,
    "params": {
      "acquisition_mode": "",
      "configuration": "",
      "acquisition_type": "USER_DEFINED",
      "frame_count": 0,
      "duration_sec": 0,
      "result_profile": "None",
      "remarks": ""
    }
  },
  "timestamp": "2026-11-26T08:00:00Z"
}
```
- **Common fields**: `protocol_version`, `software`, `software_version`, `system_name`, `capabilities_hash`, `state`, `local_busy`, `params`.
- **Host-applicable identity & run fields**: CSRSP also includes `satellite`, `test_phase`, `mode_type`, `session_id`, and `acquisition_id` directly in `connected` so CORE has immediate context without an extra `READ`.

### 4.5 Reference Go Structs (Reusable Across CORE & Host Servers)
Both CORE and Go-based Host Software can share these minimal envelope types directly:

```go
type Envelope struct {
	Version   string          `json:"version"`
	Kind      string          `json:"kind"`                 // "request", "response", "event"
	RequestID string          `json:"request_id,omitempty"` // required for request & response
	Type      string          `json:"type,omitempty"`       // "set", "read", "action"
	Params    json.RawMessage `json:"params,omitempty"`     // object for set, []string for read
	Action    string          `json:"action,omitempty"`     // for action requests
	Args      json.RawMessage `json:"args,omitempty"`       // optional action arguments
	OK        *bool           `json:"ok,omitempty"`         // response only
	Code      string          `json:"code,omitempty"`       // response only
	Message   string          `json:"message,omitempty"`    // response only
	Event     string          `json:"event,omitempty"`      // event only
	Data      json.RawMessage `json:"data,omitempty"`       // response & event payload
	Timestamp string          `json:"timestamp,omitempty"`  // RFC3339 UTC
}
```

### 4.6 Standard Reserved Action `describe` & Optional `capabilities_changed` Event

Every compliant host implements the reserved `ACTION "describe"` to return a self-describing capability manifest for CORE (`C3` offline validation/autocomplete, `CTEx` fail-fast event handling, and Dashboard introspection).

#### Request Envelope
```json
{
  "version": "1.0",
  "kind": "request",
  "request_id": "req-000",
  "type": "action",
  "action": "describe"
}
```

#### Behavioral Contract
1. **Strictly Read-Only & Allowed in All States**: Must succeed in `IDLE`, `RUNNING`, `PROCESSING`, `COMPLETED`, and `FAILED` states — including when `local_busy: true`. Must never acquire the execution lock or mutate staged parameters/state.
2. **Live Authoritative Data**: Dynamic option lists (`enum`, `enum_by_parent`, `value_metadata`, `test_phase`) are populated live from the host's active database/configuration.
3. **Deterministic `capabilities_hash`**: Computed as `"sha256:<hex>"` over the canonical JSON encoding of the capability payload (with `capabilities_hash` omitted during hashing). CORE can compare `connected.data.capabilities_hash` against its cache to skip redundant fetches/writes on reconnect.

#### Response `data` Schema

Top-level fields inside `data`:

| Field | Type | Required | Description |
|---|---|---|---|
| `protocol_version` | `string` | Yes | `"1.0"` |
| `software` | `string` | Yes | Canonical host software identifier (e.g., `"csrsp"`) |
| `software_version` | `string` | Yes | Host software version (e.g., `"v4.1.0"`) |
| `system_name` | `string` | Yes | Station / checkout system name (e.g., `"PCC-M"`) |
| `satellite` | `string` | Optional | Active satellite identifier, if applicable |
| `test_phase` | `string` | Optional | Active test phase, if applicable |
| `capabilities_hash` | `string` | Optional | Deterministic `"sha256:<hex>"` hash of the capability payload |
| `set_params` | `object` | Yes | Map of `<param_key>` → `ParamSchema` |
| `read_keys` | `object` | Yes | Map of `<read_key>` → `ReadKeySchema` |
| `actions` | `object` | Yes | Map of `<action_name>` → `ActionSchema` |
| `events` | `object` | Yes | Map of `<event_name>` → `EventSchema` |

**`ParamSchema` (entries in `set_params`):**

| Field | Type | Required | Description |
|---|---|---|---|
| `type` | `string` | Yes | `"string"` \| `"integer"` \| `"number"` \| `"boolean"` |
| `description` | `string` | Yes | Short human-readable description for `C3` hover/autocomplete and CORE Dashboard |
| `default` | `any` | Optional | Default value used on `reset_params` or initial connect |
| `enum` | `[]any` | Optional | Exhaustive list of allowed literal values (static or dynamically loaded from host DB) |
| `allow_empty` | `bool` | Optional | If `true`, `""` is accepted even when `enum` is specified (e.g., `result_profile`) |
| `min` | `number` | Optional | Inclusive minimum numeric bound (for `"integer"` / `"number"`) |
| `max` | `number` | Optional | Inclusive maximum numeric bound (for `"integer"` / `"number"`) |
| `max_length` | `integer` | Optional | Maximum string length (for `"string"`) |
| `depends_on` | `string` | Optional | Name of another `set_params` key whose value determines valid options for this key |
| `enum_by_parent` | `object` | Optional | Map of `<parent_value>` → `[]string` of allowed values when `depends_on` is set |
| `value_metadata` | `object` | Optional | Map of `<enum_value>` → `{...}` for UI/procedure hints (e.g., `mode_type`) |

**`ReadKeySchema` (entries in `read_keys`):**

| Field | Type | Required | Description |
|---|---|---|---|
| `type` | `string` | Yes | `"string"` \| `"integer"` \| `"number"` \| `"boolean"` \| `"object"` \| `"array"` |
| `category` | `string` | Yes | `"param"` \| `"identity"` \| `"state"` \| `"capability"` |
| `description` | `string` | Yes | Short human-readable description |

**`ActionSchema` (entries in `actions`):**

| Field | Type | Required | Description |
|---|---|---|---|
| `description` | `string` | Yes | Short human-readable description |
| `read_only` | `bool` | Optional | `true` for query-only actions (`describe`, `check_lock_status`, `check_data`) |
| `allowed_states` | `[]string` | Optional | States in which this action is permitted (informational for UI/docs) |
| `args` | `object` | Yes | Map of `<arg_name>` → `{type, required, min, max, enum, description}` (`{}` if none) |
| `result_fields` | `[]string` | Optional | Top-level keys returned in response `data` |

**`EventSchema` (entries in `events`):**

| Field | Type | Required | Description |
|---|---|---|---|
| `description` | `string` | Yes | Short human-readable description |
| `terminal` | `bool` | Optional | `true` if the event marks the end of an operation (`results_ready`, `acquisition_failed`) |
| `is_error` | `bool` | Optional | `true` if the event signals fatal failure; CORE immediately fails any pending `remote_wait` |
| `data_fields` | `[]string` | Optional | Top-level keys carried in event `data` |

#### Optional Push Event: `capabilities_changed`
When live host settings change while CORE is connected (e.g., active test phase switched or result profiles edited), the host emits:

```json
{
  "version": "1.0",
  "kind": "event",
  "event": "capabilities_changed",
  "data": {
    "reason": "test_phase_changed"
  },
  "timestamp": "2026-11-26T08:15:00Z"
}
```
Upon receiving `capabilities_changed`, CORE automatically issues `ACTION "describe"` to refresh its cached capability snapshot.

---

## 5. Reference Host Profile — Example: CSRSP v4.1

This section shows a complete concrete profile for **CSRSP v4.1** supporting both **Telemetry (`Acquisition`)** and **BER (`BER`)** modes over the exact same protocol.

### 5.1 CSRSP `SET` Parameters
All fields in `params` are optional per call (partial atomic update):

| Key | Type | Default | Validation / Notes |
|---|---|---|---|
| `acquisition_mode` | `string` | `""` | Validated against `project.db.AcquisitionModes` for active `SatName` (both `Acquisition` and `BER` types supported). Changing mode clears an incompatible `configuration` unless also supplied in the same `SET`. |
| `configuration` | `string` | `""` | Must belong to the selected `acquisition_mode`'s `ConfigNames`. |
| `acquisition_type` | `string` | `"USER_DEFINED"` | `"USER_DEFINED"`, `"FRAME_BASED"`, or `"TIME_BASED"`. |
| `frame_count` | `int64` | `0` | Must be `> 0` when set; required for `FRAME_BASED` on `start_acquisition`. |
| `duration_sec` | `int64` | `0` | Must be `> 0` when set; required for `TIME_BASED` on `start_acquisition`. |
| `result_profile` | `string` | `"None"` | `""` or `"None"` disables profiling, or a valid `ProfileName` in `project.db.ResultProfiles`. **Canonicalization**: CSRSP normalizes `""` → `"None"` and always echoes `"None"` in `SET` responses and `READ ["result_profile"]`. |
| `remarks` | `string` | `""` | Pass remarks (max `2000` chars). |

**Example `SET` Request**:
```json
{
  "version": "1.0",
  "kind": "request",
  "request_id": "req-001",
  "type": "set",
  "params": {
    "acquisition_mode": "All-Packets",
    "configuration": "Config1",
    "acquisition_type": "FRAME_BASED",
    "frame_count": 5000,
    "result_profile": "Standard-Check",
    "remarks": "CORE Thermal Cycle 1"
  }
}
```

**Example `SET` Success Response** (echoes full staged state):
```json
{
  "version": "1.0",
  "kind": "response",
  "request_id": "req-001",
  "type": "set",
  "ok": true,
  "code": "OK",
  "message": "Acquisition parameters updated",
  "data": {
    "params": {
      "acquisition_mode": "All-Packets",
      "configuration": "Config1",
      "acquisition_type": "FRAME_BASED",
      "frame_count": 5000,
      "duration_sec": 0,
      "result_profile": "Standard-Check",
      "remarks": "CORE Thermal Cycle 1"
    }
  },
  "timestamp": "2026-11-26T08:00:01Z"
}
```

### 5.2 CSRSP `READ` Keys & Exact Shapes
Pass specific keys in `"params": [...]`, or omit / pass `[]` to receive a single flat JSON object containing **all 22 keys** below:

- **Staged Parameters**: `acquisition_mode`, `configuration`, `acquisition_type`, `frame_count`, `duration_sec`, `result_profile`, `remarks`
- **Host Identity & Capabilities (Read-Only)**: `software`, `software_version`, `satellite`, `system_name`, `test_phase`, `available_modes`, `available_result_profiles`
- **Live Execution State (Read-Only)**: `state`, `mode_type`, `session_id`, `acquisition_id`, `frames_acquired`, `elapsed_ms`, `local_busy`, `last_error`

**`IDLE` Default Values (never `null` or omitted)**:
- Before any pass has run: `mode_type: ""`, `session_id: ""`, `acquisition_id: 0`, `frames_acquired: 0`, `elapsed_ms: 0`, `last_error: ""`, `result_profile: "None"`, `acquisition_type: "USER_DEFINED"`.
- After a pass finishes and a subsequent `SET` transitions `COMPLETED → IDLE`: `session_id`, `acquisition_id`, and `mode_type` retain the last run's values until the next `start_acquisition`, while `elapsed_ms` returns `0` and `last_error` is cleared to `""`.

**Exact JSON Shapes of `available_modes` and `available_result_profiles`**:
- `available_modes`: JSON array of objects (`[]` when empty, never `null`):
  ```json
  [
    { "mode_name": "All-Packets", "type": "Acquisition", "configurations": ["Config1", "Config2"] },
    { "mode_name": "BER-XBand",   "type": "BER",         "configurations": ["BER_Chain1"] }
  ]
  ```
- `available_result_profiles`: JSON array of DB profile name strings (`[]` when empty, never `null`; **omits `"None"`** — note that `describe.set_params.result_profile.enum` includes `"None"` explicitly alongside these profiles):
  ```json
  ["Standard-Check", "Strict-Check"]
  ```

**Example `READ` Request & Response**:
```json
// Request
{
  "version": "1.0",
  "kind": "request",
  "request_id": "req-002",
  "type": "read",
  "params": ["acquisition_mode", "configuration", "state", "frames_acquired", "local_busy", "available_modes", "available_result_profiles"]
}

// Response
{
  "version": "1.0",
  "kind": "response",
  "request_id": "req-002",
  "type": "read",
  "ok": true,
  "code": "OK",
  "message": "OK",
  "data": {
    "acquisition_mode": "All-Packets",
    "configuration": "Config1",
    "state": "RUNNING",
    "frames_acquired": 2410,
    "local_busy": false,
    "available_modes": [
      { "mode_name": "All-Packets", "type": "Acquisition", "configurations": ["Config1", "Config2"] },
      { "mode_name": "BER-XBand",   "type": "BER",         "configurations": ["BER_Chain1"] }
    ],
    "available_result_profiles": ["Standard-Check", "Strict-Check"]
  },
  "timestamp": "2026-11-26T08:00:06Z"
}
```

### 5.3 CSRSP `ACTION` Commands

| Action | Read-Only | Description | Response `data` |
|---|---|---|---|
| `describe` | Yes | Returns live self-describing host capability schema (allowed in all states, including `RUNNING`/`PROCESSING`/`local_busy`). | Section 5.6 `RemoteDescribeData` manifest. |
| `configure_receivers` | No | Tunes ground receivers for staged `acquisition_mode`. | `{ "all_locked": bool, "acquisition_mode": "...", "receivers": [...] }` |
| `check_lock_status` | Yes | Checks receiver connectivity & lock for staged `acquisition_mode` (or all receivers if unset). Returns `ok: true` with domain status in `data`. | `{ "all_locked": bool, "acquisition_mode": "...", "receivers": [...] }` |
| `start_acquisition` | No | Checks no local/remote run is active (`BUSY`), validates params & receiver lock (`HARDWARE_NOT_LOCKED`), starts TM or BER pass transparently based on mode type. | `{ "session_id", "acquisition_id", "mode_type", "state": "RUNNING", "started_at" }` |
| `stop_acquisition` | No | Immediately triggers graceful stop on the active remote pass and returns `ok: true` right away; final summary arrives via `results_ready` event. | `{ "session_id", "acquisition_id", "mode_type", "state": "PROCESSING" }` |
| `check_data` | Yes | Returns finalized summary for the latest remote pass (or optional `args.acquisition_id`). Returns `IN_PROGRESS` if the active pass is still running/processing. | **TM Mode**: `OK` / `X warnings` / `Y errors` + breakdown.<br>**BER Mode**: per-stream mean/min/max of logged parameters. |
| `reset_params` | No | Resets staged parameters to defaults (`USER_DEFINED`, `result_profile: "None"`; disallowed while `RUNNING`/`PROCESSING`). | `{ "params": { ... } }` |

#### Example: `check_lock_status` Response
```json
{
  "version": "1.0",
  "kind": "response",
  "request_id": "req-003",
  "type": "action",
  "ok": true,
  "code": "OK",
  "message": "Receiver lock check completed",
  "data": {
    "all_locked": true,
    "acquisition_mode": "All-Packets",
    "receivers": [
      {
        "receiver_name": "HDR-1",
        "receiver_type": "HDR",
        "ip_address": "172.20.10.21",
        "connected": true,
        "locked": true,
        "status": "LOCKED"
      }
    ]
  },
  "timestamp": "2026-11-26T08:00:02Z"
}
```

#### Example: `check_data` & `results_ready` — Telemetry (`Acquisition`) Mode
```json
{
  "version": "1.0",
  "kind": "response",
  "request_id": "req-006",
  "type": "action",
  "ok": true,
  "code": "OK",
  "message": "OK (0 warnings, 0 errors)",
  "data": {
    "session_id": "ACQ-42-1764144002",
    "acquisition_id": 42,
    "mode_type": "Acquisition",
    "status": "OK",
    "summary": "OK (0 warnings, 0 errors)",
    "warnings": 0,
    "errors": 0,
    "total_frames": 5000,
    "duration_ms": 12450,
    "breakdown": {
      "aux": { "warnings": 0, "errors": 0 },
      "optical": { "warnings": 0, "errors": 0 },
      "lbt": { "warnings": 0, "errors": 0 }
    },
    "report_url": "/api/results/42/overview"
  },
  "timestamp": "2026-11-26T08:00:20Z"
}
```
*(Notes: `breakdown.lbt` is included whenever LBT frames are processed in the pass. When anomalies occur: `"status": "WARNING"` or `"ERROR"`, `"summary": "2 warnings, 5 errors"`, `"warnings": 2`, `"errors": 5`. `session_id` is always populated for live `results_ready` and latest-pass `check_data`; for historical `check_data` queries by explicit `args.acquisition_id` after a host restart, `session_id` may be omitted since transient session IDs are not stored in `results.db`.)*

#### Example: `check_data` & `results_ready` — BER (`BER`) Mode
```json
{
  "version": "1.0",
  "kind": "response",
  "request_id": "req-010",
  "type": "action",
  "ok": true,
  "code": "OK",
  "message": "BER session summary ready (1 streams, 15 samples)",
  "data": {
    "session_id": "BER-43-1764144045",
    "acquisition_id": 43,
    "mode_type": "BER",
    "duration_ms": 15000,
    "streams": [
      {
        "stream_no": 1,
        "display_label": "HDR-1 DMU (Chain 1)",
        "receiver_name": "HDR-1",
        "samples_count": 15,
        "params": [
          {
            "param_id": "P_BER_1",
            "name": "BER",
            "mean": 1.25e-7,
            "formatted_mean": "1.25e-07",
            "min": 0.0,
            "max": 3.1e-7,
            "valid_samples": 15
          },
          {
            "param_id": "P_EBNO_1",
            "name": "Eb/N0",
            "mean": 11.42,
            "formatted_mean": "11.42",
            "min": 11.2,
            "max": 11.65,
            "valid_samples": 15
          }
        ]
      }
    ]
  },
  "timestamp": "2026-11-26T08:01:00Z"
}
```

#### Example: Negative Acknowledgement When Local Operator Is Busy
```json
{
  "version": "1.0",
  "kind": "response",
  "request_id": "req-004",
  "type": "action",
  "ok": false,
  "code": "BUSY",
  "message": "a local acquisition is currently in progress",
  "timestamp": "2026-11-26T08:00:03Z"
}
```

### 5.4 CSRSP Push Events & Operational Guarantees
- `connected`: initial identity, `capabilities_hash`, and state snapshot on WebSocket connect (Section 4.4).
- `capabilities_changed`: `{ "reason": "test_phase_changed" | "result_profiles_updated" }` — emitted while keeping the WebSocket open whenever a local operator switches the active `TestPhase` or creates/updates/deletes a `ResultProfile` in CSRSP. *(Changing the active satellite requires updating `config.json` and restarting CSRSP, which closes the WebSocket and triggers CORE reconnect + fresh `connected`/`describe`.)*
- `acquisition_started`: `{ "session_id", "acquisition_id", "mode_type", "state": "RUNNING", "started_at" }`
- `acquisition_stopped`: `{ "session_id", "acquisition_id", "mode_type", "reason": "remote_stop" | "limit_reached" | "disconnect_timeout" }`
- `results_ready`: carries the exact same `data` object as `check_data` (including `session_id` and `acquisition_id`). **Ordering guarantee**: CSRSP transitions `state` to `"COMPLETED"` and caches the finalized summary *before* emitting `results_ready`, so an immediate `check_data`, `SET`, or `start_acquisition` upon receiving `results_ready` is strictly race-free.
- `acquisition_failed`: `{ "session_id", "acquisition_id", "mode_type", "error" }` (`terminal: true`, `is_error: true`).

### 5.5 End-to-End Sequence Example (CORE ↔ CSRSP ↔ Operator UI)

```mermaid
sequenceDiagram
    participant CORE as CORE (Go Client)
    participant CSRSP as CSRSP Server (/ws/remote)
    participant UI as CSRSP Browser UI (/ws/system)

    CORE->>CSRSP: WS Connect /ws/remote (IP checked vs remote.allowed_ips)
    CSRSP-->>CORE: event: connected (software="csrsp", capabilities_hash="sha256:...", state="IDLE")
    CSRSP-->>UI: remote_state (connected=true) → Show [Local | Remote] toggle

    opt Cache miss or hash changed
        CORE->>CSRSP: request[0] ACTION describe
        CSRSP-->>CORE: response[0] ok=true (set_params, read_keys, actions, events)
    end

    Note over UI: Operator may stay in Local (and even run local acq)<br/>or switch to Remote to mirror CORE read-only

    CORE->>CSRSP: request[1] SET {acquisition_mode, configuration, acquisition_type, remarks}
    CSRSP-->>CORE: response[1] ok=true (echoed params)
    CSRSP-->>UI: remote_state (phase="ACQUISITION", params=...)

    CORE->>CSRSP: request[2] ACTION check_lock_status
    CSRSP-->>CORE: response[2] ok=true, data={all_locked: true, receivers:[...]}

    CORE->>CSRSP: request[3] ACTION start_acquisition
    CSRSP-->>CORE: response[3] ok=true, data={session_id: "ACQ-42-...", acquisition_id: 42, state: "RUNNING"}
    CSRSP-->>CORE: event: acquisition_started
    CSRSP-->>UI: remote_state (phase="INTERMEDIATE") → Auto-switch mirrored UI

    CORE->>CSRSP: request[4] ACTION stop_acquisition
    CSRSP-->>CORE: response[4] ok=true, data={state: "PROCESSING"}
    CSRSP-->>CORE: event: acquisition_stopped (reason="remote_stop")

    Note over CSRSP: Drains pipeline, commits C1/C2 (or BER session),<br/>transitions state=COMPLETED, then emits results_ready

    CSRSP-->>CORE: event: results_ready (session_id, acquisition_id, OK/warnings/errors or BER means)
    CSRSP-->>UI: remote_state (phase="RESULTS", acquisition_id=42) → Auto-switch mirrored UI

    opt Optional synchronous pull
        CORE->>CSRSP: request[5] ACTION check_data
        CSRSP-->>CORE: response[5] ok=true, data={session_id:"ACQ-42-...", status:"OK", warnings:0, errors:0, ...}
    end
```

### 5.6 Concrete CSRSP v4.1 `ACTION "describe"` Response Example

```json
{
  "version": "1.0",
  "kind": "response",
  "request_id": "req-000",
  "type": "action",
  "ok": true,
  "code": "OK",
  "message": "Capabilities described",
  "data": {
    "protocol_version": "1.0",
    "software": "csrsp",
    "software_version": "v4.1.0",
    "system_name": "PCC-M",
    "satellite": "Oceansat-3A",
    "test_phase": "TVAC",
    "capabilities_hash": "sha256:9f84c2...",
    "set_params": {
      "acquisition_mode": {
        "type": "string",
        "description": "Acquisition or BER mode from active satellite database",
        "enum": ["All-Packets", "BER-XBand"],
        "value_metadata": {
          "All-Packets": { "mode_type": "Acquisition" },
          "BER-XBand": { "mode_type": "BER" }
        }
      },
      "configuration": {
        "type": "string",
        "description": "Configuration belonging to the selected acquisition_mode",
        "depends_on": "acquisition_mode",
        "enum_by_parent": {
          "All-Packets": ["Config1", "Config2"],
          "BER-XBand": ["BER_Chain1"]
        }
      },
      "acquisition_type": {
        "type": "string",
        "description": "Stopping policy for acquisition",
        "default": "USER_DEFINED",
        "enum": ["USER_DEFINED", "FRAME_BASED", "TIME_BASED"]
      },
      "frame_count": {
        "type": "integer",
        "description": "Target frame count when acquisition_type is FRAME_BASED",
        "min": 1
      },
      "duration_sec": {
        "type": "integer",
        "description": "Target duration in seconds when acquisition_type is TIME_BASED",
        "min": 1
      },
      "result_profile": {
        "type": "string",
        "description": "Post-acquisition result check profile (empty string canonicalizes to 'None')",
        "default": "None",
        "allow_empty": true,
        "enum": ["None", "Standard-Check", "Strict-Check"]
      },
      "remarks": {
        "type": "string",
        "description": "Pass remarks stored with acquisition report",
        "max_length": 2000
      }
    },
    "read_keys": {
      "acquisition_mode":          { "type": "string",  "category": "param",      "description": "Staged acquisition mode" },
      "configuration":             { "type": "string",  "category": "param",      "description": "Staged configuration" },
      "acquisition_type":          { "type": "string",  "category": "param",      "description": "Staged acquisition type" },
      "frame_count":               { "type": "integer", "category": "param",      "description": "Staged frame limit" },
      "duration_sec":              { "type": "integer", "category": "param",      "description": "Staged duration limit (sec)" },
      "result_profile":            { "type": "string",  "category": "param",      "description": "Staged result profile" },
      "remarks":                   { "type": "string",  "category": "param",      "description": "Staged pass remarks" },
      "software":                  { "type": "string",  "category": "identity",   "description": "Host software identifier" },
      "software_version":          { "type": "string",  "category": "identity",   "description": "Host software version" },
      "satellite":                 { "type": "string",  "category": "identity",   "description": "Active satellite name" },
      "system_name":               { "type": "string",  "category": "identity",   "description": "Checkout station name" },
      "test_phase":                { "type": "string",  "category": "identity",   "description": "Active test phase" },
      "available_modes":           { "type": "array",   "category": "capability", "description": "Available acquisition/BER modes with configurations" },
      "available_result_profiles": { "type": "array",   "category": "capability", "description": "Available result profile names (excluding 'None')" },
      "state":                     { "type": "string",  "category": "state",      "description": "IDLE | RUNNING | PROCESSING | COMPLETED | FAILED" },
      "mode_type":                 { "type": "string",  "category": "state",      "description": "Acquisition | BER | empty string" },
      "session_id":                { "type": "string",  "category": "state",      "description": "Active or last session ID" },
      "acquisition_id":            { "type": "integer", "category": "state",      "description": "Active or last acquisition ID" },
      "frames_acquired":           { "type": "integer", "category": "state",      "description": "Live frame or BER sample counter" },
      "elapsed_ms":                { "type": "integer", "category": "state",      "description": "Elapsed active pass time in ms" },
      "local_busy":                { "type": "boolean", "category": "state",      "description": "True if a local operator acquisition/BER run is active" },
      "last_error":                { "type": "string",  "category": "state",      "description": "Last fatal error message, if any" }
    },
    "actions": {
      "describe": {
        "description": "Return self-describing host capability schema",
        "read_only": true,
        "allowed_states": ["IDLE", "RUNNING", "PROCESSING", "COMPLETED", "FAILED"],
        "args": {}
      },
      "configure_receivers": {
        "description": "Tune ground receivers for staged acquisition_mode",
        "read_only": false,
        "allowed_states": ["IDLE", "COMPLETED", "FAILED"],
        "args": {},
        "result_fields": ["all_locked", "acquisition_mode", "receivers"]
      },
      "check_lock_status": {
        "description": "Check receiver connectivity and lock status",
        "read_only": true,
        "allowed_states": ["IDLE", "RUNNING", "PROCESSING", "COMPLETED", "FAILED"],
        "args": {},
        "result_fields": ["all_locked", "acquisition_mode", "receivers"]
      },
      "start_acquisition": {
        "description": "Start TM or BER acquisition using staged parameters",
        "read_only": false,
        "allowed_states": ["IDLE", "COMPLETED", "FAILED"],
        "args": {},
        "result_fields": ["session_id", "acquisition_id", "mode_type", "state", "started_at"]
      },
      "stop_acquisition": {
        "description": "Trigger non-blocking graceful stop of active remote pass",
        "read_only": false,
        "allowed_states": ["RUNNING"],
        "args": {},
        "result_fields": ["session_id", "acquisition_id", "mode_type", "state"]
      },
      "check_data": {
        "description": "Return finalized TM or BER summary for latest or specified acquisition_id",
        "read_only": true,
        "allowed_states": ["IDLE", "COMPLETED", "FAILED"],
        "args": {
          "acquisition_id": {
            "type": "integer",
            "required": false,
            "min": 1,
            "description": "Optional specific acquisition ID (defaults to latest remote pass)"
          }
        },
        "result_fields": ["session_id", "acquisition_id", "mode_type", "status", "summary", "warnings", "errors", "total_frames", "duration_ms", "breakdown", "streams", "report_url"]
      },
      "reset_params": {
        "description": "Reset staged parameters to host defaults",
        "read_only": false,
        "allowed_states": ["IDLE", "COMPLETED", "FAILED"],
        "args": {},
        "result_fields": ["params"]
      }
    },
    "events": {
      "connected": {
        "description": "Initial identity, capability hash, and state snapshot sent on WebSocket connect",
        "terminal": false,
        "is_error": false,
        "data_fields": ["protocol_version", "software", "software_version", "satellite", "system_name", "test_phase", "capabilities_hash", "state", "mode_type", "session_id", "acquisition_id", "local_busy", "params"]
      },
      "capabilities_changed": {
        "description": "Emitted when host capabilities (test phase, modes, or result profiles) change at runtime",
        "terminal": false,
        "is_error": false,
        "data_fields": ["reason"]
      },
      "acquisition_started": {
        "description": "Emitted when remote acquisition transitions to RUNNING",
        "terminal": false,
        "is_error": false,
        "data_fields": ["session_id", "acquisition_id", "mode_type", "state", "started_at"]
      },
      "acquisition_stopped": {
        "description": "Emitted when acquisition stops and enters PROCESSING",
        "terminal": false,
        "is_error": false,
        "data_fields": ["session_id", "acquisition_id", "mode_type", "reason"]
      },
      "results_ready": {
        "description": "Emitted when post-processing finishes with finalized TM or BER summary",
        "terminal": true,
        "is_error": false,
        "data_fields": ["session_id", "acquisition_id", "mode_type", "status", "summary", "warnings", "errors", "total_frames", "duration_ms", "breakdown", "streams", "report_url"]
      },
      "acquisition_failed": {
        "description": "Emitted if the acquisition or post-processing fails fatally",
        "terminal": true,
        "is_error": true,
        "data_fields": ["session_id", "acquisition_id", "mode_type", "error"]
      }
    }
  },
  "timestamp": "2026-11-26T08:00:00Z"
}
```

---

## 6. Operator UI Mirroring Standard (For Host Software with Web/Desktop UIs)

1. **Non-Intrusive Toggle & Access Permission**: When CORE connects, show a **Local | Remote** toggle in the application header for permitted users (in CSRSP: `ACQUISITION` or `RESULT_VIEW` permission), keeping the user in **Local** mode by default.
2. **Coexistence in Local Mode (Shared Console)**: Operators continue using all screens normally—including starting and stopping manual local operations in shared console mode—whenever CORE is `IDLE`/`COMPLETED`/`FAILED`. Only while a remote operation is actively `RUNNING`/`PROCESSING` should local live-start controls be disabled with a clear `"Remote operation (CORE) in progress"` banner.
3. **Strict Read-Only Mirror in Remote Mode (No Local Stop/Abort)**: When an operator switches to **Remote**, the UI displays CORE's staged parameters and automatically follows execution phases (e.g., for CSRSP: `Acquisition` → `Intermediate Report` / `BER Live` → `Results View` / `BER Offline`). Local UI users cannot stop or abort a CORE-initiated run (`409 Conflict` enforced server-side); only CORE or `disconnect_grace_sec` terminates a remote run.
4. **Disconnect Grace Indicator**: If CORE disconnects unexpectedly during a `USER_DEFINED` run, show a non-blocking countdown banner (*"CORE disconnected — auto-stopping in Xs unless reconnected"*).

---

## 7. Checklist for Onboarding Additional Host Software

To bring any other test/checkout software onto this same CORE remote protocol:
1. Reuse Section 3 (`remote` config block), Section 2.3 (structured `403`/`409` JSON rejection bodies), and Section 4 (exact `/ws/remote` endpoint, `Envelope` struct, error `code` registry, Keepalive Ping/Pong, and state machine) verbatim.
2. Define your host's `software` identifier (returned in `"connected"`, `ACTION "describe"`, and `READ ["software"]`).
3. Implement `ACTION "describe"` (Section 4.6) returning your host's live `set_params`, `read_keys`, `actions`, `events` (marking fatal error events with `is_error: true`), and deterministic `capabilities_hash`. Emit `capabilities_changed` whenever live host configuration updates.
4. Define your host-specific `SET` parameter table, `READ` keys, `ACTION` commands, and domain-specific `results_ready` / `check_data` `data` schema (including `session_id` correlation, following the CSRSP profile in Section 5 as a template).
5. Enforce mutual exclusion strictly on **active operations** (`BUSY` vs `409 Conflict`), never on idle connection, and commit terminal state before emitting `results_ready`.
6. Implement `disconnect_grace_sec` handling for any unbounded remote operations.
7. Emit full audit logs for all remote commands and events.
