from __future__ import annotations

import hashlib
import hmac
import json
import os
import secrets
import sqlite3
import threading
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Callable


class StorageError(Exception):
    def __init__(self, status_code: int, error: str, message: str) -> None:
        super().__init__(message)
        self.status_code = status_code
        self.error = error
        self.message = message


def _utc_now(clock: Callable[[], datetime] | None = None) -> datetime:
    if clock is not None:
        dt = clock()
        return dt.astimezone(timezone.utc) if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
    return datetime.now(timezone.utc)


def _iso(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).isoformat()


def _sha256_hex(raw: str) -> str:
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


def _index_to_device_code(index: int) -> str:
    """Mengonversi indeks 0 -> 'A', 1 -> 'B', ..., 25 -> 'Z', 26 -> 'AA'."""
    if index < 0:
        raise ValueError("Device code index must be >= 0")
    chars: list[str] = []
    n = index
    while True:
        chars.append(chr(ord("A") + (n % 26)))
        n = (n // 26) - 1
        if n < 0:
            break
    return "".join(reversed(chars))


_PAIRING_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"


class SyncStorage:
    def __init__(
        self,
        db_path: str | os.PathLike[str],
        *,
        clock: Callable[[], datetime] | None = None,
        pairing_ttl_seconds: int = 600,
    ) -> None:
        self.db_path = Path(db_path)
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._clock = clock
        self._pairing_ttl_seconds = pairing_ttl_seconds
        self._lock = threading.Lock()
        self._conn = sqlite3.connect(
            str(self.db_path),
            timeout=30.0,
            check_same_thread=False,
            isolation_level=None,
        )
        self._conn.row_factory = sqlite3.Row
        self._init_db()

    def _init_db(self) -> None:
        with self._lock:
            cur = self._conn.cursor()
            cur.execute("PRAGMA journal_mode=WAL")
            cur.execute("PRAGMA synchronous=NORMAL")
            cur.execute("PRAGMA busy_timeout=5000")
            cur.execute("PRAGMA foreign_keys=ON")
            cur.executescript(
                """
                CREATE TABLE IF NOT EXISTS devices (
                    device_id TEXT PRIMARY KEY,
                    device_code TEXT NOT NULL UNIQUE,
                    device_name TEXT NOT NULL,
                    device_role TEXT NOT NULL CHECK (device_role IN ('utama', 'pendamping')),
                    token_hash TEXT NOT NULL UNIQUE,
                    revoked INTEGER NOT NULL DEFAULT 0 CHECK (revoked IN (0, 1)),
                    created_at TEXT NOT NULL,
                    last_seen_at TEXT
                );

                CREATE TABLE IF NOT EXISTS pairing_codes (
                    code_hash TEXT PRIMARY KEY,
                    created_by_device_id TEXT NOT NULL,
                    expires_at TEXT NOT NULL,
                    used_at TEXT,
                    used_by_device_id TEXT,
                    created_at TEXT NOT NULL
                );

                CREATE TABLE IF NOT EXISTS events (
                    server_seq INTEGER PRIMARY KEY AUTOINCREMENT,
                    event_id TEXT NOT NULL UNIQUE,
                    source_device_id TEXT NOT NULL,
                    aggregate_type TEXT NOT NULL,
                    aggregate_id TEXT NOT NULL,
                    event_type TEXT NOT NULL,
                    hlc_timestamp TEXT NOT NULL,
                    payload_json TEXT NOT NULL,
                    created_at TEXT NOT NULL,
                    received_at TEXT NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_events_device_seq
                ON events(source_device_id, server_seq);
                """
            )
            cur.close()

    def close(self) -> None:
        with self._lock:
            self._conn.close()

    def get_health(self) -> dict[str, Any]:
        with self._lock:
            row = self._conn.execute(
                "SELECT COALESCE(MAX(server_seq), 0) AS latest_seq FROM events"
            ).fetchone()
            return {
                "status": "ok",
                "latest_server_seq": int(row["latest_seq"]),
            }

    def bootstrap_primary(
        self,
        *,
        bootstrap_secret: str,
        expected_secret: str,
        device_id: str,
        device_name: str,
    ) -> dict[str, Any]:
        if not expected_secret:
            raise StorageError(
                503,
                "bootstrap_disabled",
                "Bootstrap secret server belum dikonfigurasi.",
            )
        if not hmac.compare_digest(bootstrap_secret.strip(), expected_secret):
            raise StorageError(403, "invalid_secret", "Bootstrap secret salah.")

        clean_id = device_id.strip()
        clean_name = device_name.strip() or "Perangkat Utama"
        if not clean_id:
            raise StorageError(400, "invalid_device_id", "device_id wajib diisi.")

        now_iso = _iso(_utc_now(self._clock))
        token = secrets.token_urlsafe(32)
        token_hash = _sha256_hex(token)

        with self._lock:
            cur = self._conn.cursor()
            cur.execute("BEGIN IMMEDIATE")
            try:
                existing_primary = cur.execute(
                    """
                    SELECT device_id, device_code, revoked
                    FROM devices
                    WHERE device_role = 'utama' AND revoked = 0
                    LIMIT 1
                    """
                ).fetchone()

                if existing_primary is not None:
                    if existing_primary["device_id"] != clean_id:
                        raise StorageError(
                            409,
                            "primary_already_exists",
                            "Perangkat Utama aktif sudah terdaftar di server ini.",
                        )
                    cur.execute(
                        """
                        UPDATE devices
                        SET device_name = ?, token_hash = ?, last_seen_at = ?
                        WHERE device_id = ?
                        """,
                        (clean_name, token_hash, now_iso, clean_id),
                    )
                    device_code = str(existing_primary["device_code"])
                else:
                    existing_same = cur.execute(
                        "SELECT device_id FROM devices WHERE device_id = ?",
                        (clean_id,),
                    ).fetchone()
                    if existing_same is not None:
                        raise StorageError(
                            409,
                            "device_already_registered",
                            "device_id sudah terdaftar dengan peran lain atau sudah dicabut.",
                        )
                    device_code = self._allocate_next_device_code(cur, prefer="A")
                    cur.execute(
                        """
                        INSERT INTO devices (
                            device_id, device_code, device_name, device_role,
                            token_hash, revoked, created_at, last_seen_at
                        ) VALUES (?, ?, ?, 'utama', ?, 0, ?, ?)
                        """,
                        (clean_id, device_code, clean_name, token_hash, now_iso, now_iso),
                    )
                cur.execute("COMMIT")
            except Exception:
                cur.execute("ROLLBACK")
                raise
            finally:
                cur.close()

        return {
            "device_id": clean_id,
            "device_code": device_code,
            "device_role": "utama",
            "auth_token": token,
        }

    def create_pairing_code(self, *, actor_token: str) -> dict[str, Any]:
        actor = self.authenticate_device(actor_token)
        if actor["device_role"] != "utama":
            raise StorageError(
                403,
                "forbidden_role",
                "Hanya Perangkat Utama yang dapat membuat kode pairing.",
            )

        now = _utc_now(self._clock)
        expires = now + timedelta(seconds=self._pairing_ttl_seconds)
        code = "".join(secrets.choice(_PAIRING_ALPHABET) for _ in range(8))
        code_hash = _sha256_hex(code)

        with self._lock:
            cur = self._conn.cursor()
            cur.execute("BEGIN IMMEDIATE")
            try:
                cur.execute(
                    """
                    INSERT INTO pairing_codes (
                        code_hash, created_by_device_id, expires_at, created_at
                    ) VALUES (?, ?, ?, ?)
                    """,
                    (code_hash, actor["device_id"], _iso(expires), _iso(now)),
                )
                cur.execute("COMMIT")
            except Exception:
                cur.execute("ROLLBACK")
                raise
            finally:
                cur.close()

        return {
            "pairing_code": code,
            "expires_at": _iso(expires),
        }

    def claim_pairing_code(
        self,
        *,
        pairing_code: str,
        device_id: str,
        device_name: str,
    ) -> dict[str, Any]:
        clean_code = pairing_code.strip().upper()
        clean_id = device_id.strip()
        clean_name = device_name.strip() or "Perangkat Pendamping"
        if not clean_code or not clean_id:
            raise StorageError(
                400,
                "invalid_request",
                "pairing_code dan device_id wajib diisi.",
            )

        now = _utc_now(self._clock)
        now_iso = _iso(now)
        code_hash = _sha256_hex(clean_code)
        token = secrets.token_urlsafe(32)
        token_hash = _sha256_hex(token)

        with self._lock:
            cur = self._conn.cursor()
            cur.execute("BEGIN IMMEDIATE")
            try:
                code_row = cur.execute(
                    "SELECT * FROM pairing_codes WHERE code_hash = ?",
                    (code_hash,),
                ).fetchone()
                if code_row is None:
                    raise StorageError(
                        404,
                        "invalid_pairing_code",
                        "Kode pairing tidak valid.",
                    )
                if code_row["used_at"] is not None:
                    raise StorageError(
                        409,
                        "pairing_code_used",
                        "Kode pairing sudah pernah dipakai.",
                    )
                expires_dt = datetime.fromisoformat(str(code_row["expires_at"]))
                if expires_dt.tzinfo is None:
                    expires_dt = expires_dt.replace(tzinfo=timezone.utc)
                if now > expires_dt:
                    raise StorageError(
                        410,
                        "pairing_code_expired",
                        "Kode pairing sudah kedaluwarsa.",
                    )

                existing_dev = cur.execute(
                    "SELECT device_code, device_role, revoked FROM devices WHERE device_id = ?",
                    (clean_id,),
                ).fetchone()
                if existing_dev is not None:
                    if int(existing_dev["revoked"]) == 1:
                        raise StorageError(
                            403,
                            "device_revoked",
                            "Perangkat ini telah dicabut aksesnya.",
                        )
                    if existing_dev["device_role"] == "utama":
                        raise StorageError(
                            409,
                            "cannot_demote_primary",
                            "Perangkat Utama aktif tidak bisa diklaim sebagai Pendamping.",
                        )
                    device_code = str(existing_dev["device_code"])
                    cur.execute(
                        """
                        UPDATE devices
                        SET device_name = ?, token_hash = ?, last_seen_at = ?
                        WHERE device_id = ?
                        """,
                        (clean_name, token_hash, now_iso, clean_id),
                    )
                else:
                    device_code = self._allocate_next_device_code(cur)
                    cur.execute(
                        """
                        INSERT INTO devices (
                            device_id, device_code, device_name, device_role,
                            token_hash, revoked, created_at, last_seen_at
                        ) VALUES (?, ?, ?, 'pendamping', ?, 0, ?, ?)
                        """,
                        (clean_id, device_code, clean_name, token_hash, now_iso, now_iso),
                    )

                cur.execute(
                    """
                    UPDATE pairing_codes
                    SET used_at = ?, used_by_device_id = ?
                    WHERE code_hash = ?
                    """,
                    (now_iso, clean_id, code_hash),
                )
                cur.execute("COMMIT")
            except Exception:
                cur.execute("ROLLBACK")
                raise
            finally:
                cur.close()

        return {
            "device_id": clean_id,
            "device_code": device_code,
            "device_role": "pendamping",
            "auth_token": token,
        }

    def authenticate_device(self, token: str) -> dict[str, Any]:
        clean = token.strip()
        if not clean:
            raise StorageError(401, "unauthorized", "Bearer token wajib disertakan.")
        token_hash = _sha256_hex(clean)

        with self._lock:
            row = self._conn.execute(
                "SELECT * FROM devices WHERE token_hash = ?",
                (token_hash,),
            ).fetchone()
            if row is None:
                raise StorageError(401, "unauthorized", "Token perangkat tidak sah.")
            if int(row["revoked"]) == 1:
                raise StorageError(
                    403,
                    "device_revoked",
                    "Akses perangkat ini telah dicabut.",
                )
            return dict(row)

    def push_events(
        self,
        *,
        actor_token: str,
        events: list[dict[str, Any]],
    ) -> dict[str, Any]:
        actor = self.authenticate_device(actor_token)
        if not isinstance(events, list):
            raise StorageError(400, "invalid_payload", "events harus berupa list.")
        if len(events) > 200:
            raise StorageError(
                400,
                "batch_too_large",
                "Maksimal 200 event per permintaan push.",
            )

        now_iso = _iso(_utc_now(self._clock))
        results: list[dict[str, Any]] = []

        with self._lock:
            cur = self._conn.cursor()
            cur.execute("BEGIN IMMEDIATE")
            try:
                for ev in events:
                    if not isinstance(ev, dict):
                        raise StorageError(400, "invalid_event", "Format event tidak valid.")
                    event_id = str(ev.get("event_id") or "").strip()
                    agg_type = str(ev.get("aggregate_type") or "").strip()
                    agg_id = str(ev.get("aggregate_id") or "").strip()
                    ev_type = str(ev.get("event_type") or "").strip()
                    hlc = str(ev.get("hlc_timestamp") or "").strip()
                    source_id = str(ev.get("source_device_id") or actor["device_id"]).strip()
                    created_at = str(ev.get("created_at") or now_iso).strip()

                    if not (event_id and agg_type and agg_id and ev_type and hlc):
                        raise StorageError(
                            400,
                            "invalid_event",
                            "Field event wajib (event_id, aggregate_type, aggregate_id, event_type, hlc_timestamp) tidak lengkap.",
                        )
                    if source_id != actor["device_id"]:
                        raise StorageError(
                            403,
                            "source_mismatch",
                            "source_device_id event tidak cocok dengan identitas token pengirim.",
                        )

                    payload = ev.get("payload")
                    if not isinstance(payload, dict):
                        raise StorageError(
                            400,
                            "invalid_event_payload",
                            "payload event harus berupa JSON object.",
                        )

                    cur.execute(
                        """
                        INSERT INTO events (
                            event_id, source_device_id, aggregate_type, aggregate_id,
                            event_type, hlc_timestamp, payload_json, created_at, received_at
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT(event_id) DO NOTHING
                        """,
                        (
                            event_id,
                            source_id,
                            agg_type,
                            agg_id,
                            ev_type,
                            hlc,
                            json.dumps(payload, separators=(",", ":"), ensure_ascii=False),
                            created_at,
                            now_iso,
                        ),
                    )
                    inserted = cur.rowcount == 1
                    seq_row = cur.execute(
                        "SELECT server_seq FROM events WHERE event_id = ?",
                        (event_id,),
                    ).fetchone()
                    results.append(
                        {
                            "event_id": event_id,
                            "server_seq": int(seq_row["server_seq"]),
                            "status": "inserted" if inserted else "duplicate",
                        }
                    )

                cur.execute(
                    "UPDATE devices SET last_seen_at = ? WHERE device_id = ?",
                    (now_iso, actor["device_id"]),
                )
                latest_row = cur.execute(
                    "SELECT COALESCE(MAX(server_seq), 0) AS latest_seq FROM events"
                ).fetchone()
                cur.execute("COMMIT")
            except Exception:
                cur.execute("ROLLBACK")
                raise
            finally:
                cur.close()

        return {
            "results": results,
            "latest_server_seq": int(latest_row["latest_seq"]),
        }

    def pull_events(
        self,
        *,
        actor_token: str,
        since_seq: int,
        limit: int = 100,
    ) -> dict[str, Any]:
        actor = self.authenticate_device(actor_token)
        if since_seq < 0:
            raise StorageError(400, "invalid_since_seq", "since_seq harus >= 0.")
        bounded_limit = max(1, min(int(limit), 500))
        now_iso = _iso(_utc_now(self._clock))

        with self._lock:
            rows = self._conn.execute(
                """
                SELECT *
                FROM events
                WHERE server_seq > ?
                ORDER BY server_seq ASC
                LIMIT ?
                """,
                (since_seq, bounded_limit + 1),
            ).fetchall()
            latest_row = self._conn.execute(
                "SELECT COALESCE(MAX(server_seq), 0) AS latest_seq FROM events"
            ).fetchone()
            cur = self._conn.cursor()
            cur.execute("BEGIN IMMEDIATE")
            try:
                cur.execute(
                    "UPDATE devices SET last_seen_at = ? WHERE device_id = ?",
                    (now_iso, actor["device_id"]),
                )
                cur.execute("COMMIT")
            except Exception:
                cur.execute("ROLLBACK")
                raise
            finally:
                cur.close()

        has_more = len(rows) > bounded_limit
        page_rows = rows[:bounded_limit]
        events_out = [
            {
                "server_seq": int(r["server_seq"]),
                "event_id": str(r["event_id"]),
                "source_device_id": str(r["source_device_id"]),
                "aggregate_type": str(r["aggregate_type"]),
                "aggregate_id": str(r["aggregate_id"]),
                "event_type": str(r["event_type"]),
                "hlc_timestamp": str(r["hlc_timestamp"]),
                "payload": json.loads(str(r["payload_json"])),
                "created_at": str(r["created_at"]),
                "received_at": str(r["received_at"]),
            }
            for r in page_rows
        ]
        next_seq = events_out[-1]["server_seq"] if events_out else since_seq
        return {
            "events": events_out,
            "next_seq": int(next_seq),
            "latest_server_seq": int(latest_row["latest_seq"]),
            "has_more": has_more,
        }

    def list_devices(self, *, actor_token: str) -> dict[str, Any]:
        actor = self.authenticate_device(actor_token)
        if actor["device_role"] != "utama":
            raise StorageError(
                403,
                "forbidden_role",
                "Hanya Perangkat Utama yang dapat melihat daftar perangkat.",
            )
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT device_id, device_code, device_name, device_role,
                       revoked, created_at, last_seen_at
                FROM devices
                ORDER BY created_at ASC, device_code ASC
                """
            ).fetchall()
        return {
            "devices": [
                {
                    "device_id": str(r["device_id"]),
                    "device_code": str(r["device_code"]),
                    "device_name": str(r["device_name"]),
                    "device_role": str(r["device_role"]),
                    "revoked": bool(r["revoked"]),
                    "created_at": str(r["created_at"]),
                    "last_seen_at": r["last_seen_at"],
                }
                for r in rows
            ]
        }

    def revoke_device(self, *, actor_token: str, target_device_id: str) -> dict[str, Any]:
        actor = self.authenticate_device(actor_token)
        if actor["device_role"] != "utama":
            raise StorageError(
                403,
                "forbidden_role",
                "Hanya Perangkat Utama yang dapat mencabut akses perangkat.",
            )
        clean_target = target_device_id.strip()
        if not clean_target:
            raise StorageError(400, "invalid_device_id", "device_id target wajib diisi.")
        if clean_target == actor["device_id"]:
            raise StorageError(
                400,
                "cannot_revoke_self",
                "Perangkat Utama aktif tidak dapat mencabut dirinya sendiri.",
            )

        with self._lock:
            cur = self._conn.cursor()
            cur.execute("BEGIN IMMEDIATE")
            try:
                target = cur.execute(
                    "SELECT device_id FROM devices WHERE device_id = ?",
                    (clean_target,),
                ).fetchone()
                if target is None:
                    raise StorageError(
                        404,
                        "device_not_found",
                        "Perangkat target tidak ditemukan.",
                    )
                cur.execute(
                    "UPDATE devices SET revoked = 1 WHERE device_id = ?",
                    (clean_target,),
                )
                cur.execute("COMMIT")
            except Exception:
                cur.execute("ROLLBACK")
                raise
            finally:
                cur.close()

        return {"status": "revoked", "device_id": clean_target}

    def _allocate_next_device_code(
        self,
        cur: sqlite3.Cursor,
        *,
        prefer: str | None = None,
    ) -> str:
        used_codes = {
            str(r["device_code"])
            for r in cur.execute("SELECT device_code FROM devices").fetchall()
        }
        if prefer and prefer not in used_codes:
            return prefer
        idx = 0 if prefer == "A" else 1
        while True:
            candidate = _index_to_device_code(idx)
            if candidate not in used_codes:
                return candidate
            idx += 1
