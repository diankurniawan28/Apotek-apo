from __future__ import annotations

import argparse
import json
import math
import os
import threading
import time
from collections import deque
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import parse_qs, unquote, urlparse

from .storage import StorageError, SyncStorage


@dataclass(slots=True)
class ServerConfig:
    host: str = "127.0.0.1"
    port: int = 8787
    db_path: str = "sync_data/apotek_sync.db"
    bootstrap_secret: str = ""
    quiet: bool = False
    socket_timeout: float = 15.0
    rate_limit_attempts: int = 5
    rate_limit_window_seconds: float = 60.0


class _RateLimiter:
    def __init__(self, *, max_attempts: int, window_seconds: float) -> None:
        self._max_attempts = max(1, int(max_attempts))
        self._window_seconds = max(1.0, float(window_seconds))
        self._hits: dict[str, deque[float]] = {}
        self._lock = threading.Lock()

    def hit(self, key: str, *, now: float | None = None) -> int | None:
        current = time.monotonic() if now is None else now
        cutoff = current - self._window_seconds
        with self._lock:
            hits = self._hits.setdefault(key, deque())
            while hits and hits[0] <= cutoff:
                hits.popleft()
            if len(hits) >= self._max_attempts:
                retry_after = max(1, math.ceil(hits[0] + self._window_seconds - current))
                return retry_after
            hits.append(current)
            if len(self._hits) > 4096:
                self._prune(cutoff)
            return None

    def _prune(self, cutoff: float) -> None:
        stale = [key for key, hits in self._hits.items() if not hits or hits[-1] <= cutoff]
        for key in stale:
            self._hits.pop(key, None)


class _SyncHttpServer(ThreadingHTTPServer):
    allow_reuse_address = True
    daemon_threads = True
    block_on_close = False

    def __init__(
        self,
        server_address: tuple[str, int],
        handler_cls: type[BaseHTTPRequestHandler],
        storage: SyncStorage,
        config: ServerConfig,
    ) -> None:
        self.storage = storage
        self.config = config
        self.rate_limiter = _RateLimiter(
            max_attempts=config.rate_limit_attempts,
            window_seconds=config.rate_limit_window_seconds,
        )
        super().__init__(server_address, handler_cls)


class SyncRequestHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 15.0

    def setup(self) -> None:
        self.timeout = self.config.socket_timeout
        super().setup()

    @property
    def storage(self) -> SyncStorage:
        return self.server.storage  # type: ignore[attr-defined]

    @property
    def config(self) -> ServerConfig:
        return self.server.config  # type: ignore[attr-defined]

    def log_message(self, format: str, *args: Any) -> None:
        if self.config.quiet:
            return
        super().log_message(format, *args)

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        path = parsed.path

        try:
            if path == "/health":
                self._send_json(200, self.storage.get_health())
                return

            if path == "/v1/sync/pull":
                token = self._extract_bearer_token()
                qs = parse_qs(parsed.query)
                since_raw = qs.get("since_seq", ["0"])[0]
                limit_raw = qs.get("limit", ["100"])[0]
                try:
                    since_seq = int(since_raw)
                    limit = int(limit_raw)
                except ValueError:
                    raise StorageError(
                        400,
                        "invalid_query",
                        "since_seq dan limit harus berupa bilangan bulat.",
                    )
                data = self.storage.pull_events(
                    actor_token=token,
                    since_seq=since_seq,
                    limit=limit,
                )
                self._send_json(200, data)
                return

            if path == "/v1/devices":
                token = self._extract_bearer_token()
                data = self.storage.list_devices(actor_token=token)
                self._send_json(200, data)
                return

            self._send_error_json(404, "not_found", "Endpoint tidak ditemukan.")
        except StorageError as exc:
            self._send_error_json(
                exc.status_code,
                exc.error,
                exc.message,
                retry_after=exc.retry_after,
            )
        except Exception as exc:  # pragma: no cover - safeguard
            self._handle_internal_error(exc)

    def do_POST(self) -> None:
        parsed = urlparse(self.path)
        path = parsed.path

        try:
            if path == "/v1/pairing/bootstrap":
                self._enforce_rate_limit("bootstrap:ip", self._client_ip())
                secret_header = self.headers.get("X-Bootstrap-Secret")
                body_length = self._validated_content_length()
                body: dict[str, Any] | None = None
                if not secret_header:
                    if body_length is None:
                        raise StorageError(400, "empty_body", "Body JSON wajib disertakan.")
                    if body_length == 0:
                        raise StorageError(400, "empty_body", "Body JSON tidak boleh kosong.")
                    raw_body = self.rfile.read(body_length)
                    try:
                        candidate = json.loads(raw_body.decode("utf-8"))
                    except Exception:
                        raise StorageError(400, "invalid_json", "Body bukan JSON UTF-8 yang valid.")
                    if not isinstance(candidate, dict):
                        raise StorageError(400, "invalid_json", "Root JSON harus berupa object.")
                    body = candidate
                    supplied_secret = str(body.get("bootstrap_secret") or "")
                else:
                    supplied_secret = secret_header
                self.storage.verify_bootstrap_secret(
                    supplied_secret,
                    self.config.bootstrap_secret,
                )
                if body is None:
                    body = self._read_json_body()
                data = self.storage.bootstrap_primary(
                    bootstrap_secret=supplied_secret,
                    expected_secret=self.config.bootstrap_secret,
                    device_id=str(body.get("device_id") or ""),
                    device_name=str(body.get("device_name") or ""),
                )
                self._send_json(200, data)
                return

            if path == "/v1/pairing/create":
                token = self._require_authenticated()
                self._read_json_body(allow_empty=True)
                data = self.storage.create_pairing_code(actor_token=token)
                self._send_json(200, data)
                return

            if path == "/v1/pairing/claim":
                self._enforce_rate_limit("claim:ip", self._client_ip())
                body = self._read_json_body()
                pairing_code = str(body.get("pairing_code") or "").strip().upper()
                self._enforce_rate_limit("claim:code", pairing_code or "<empty>")
                data = self.storage.claim_pairing_code(
                    pairing_code=pairing_code,
                    device_id=str(body.get("device_id") or ""),
                    device_name=str(body.get("device_name") or ""),
                )
                self._send_json(200, data)
                return

            if path == "/v1/sync/push":
                token = self._require_authenticated()
                body = self._read_json_body()
                events = body.get("events")
                if not isinstance(events, list):
                    raise StorageError(
                        400,
                        "invalid_payload",
                        "Body JSON wajib berisi list 'events'.",
                    )
                data = self.storage.push_events(actor_token=token, events=events)
                self._send_json(200, data)
                return

            if path.startswith("/v1/devices/") and path.endswith("/revoke"):
                token = self._require_authenticated()
                self._read_json_body(allow_empty=True)
                inner = path[len("/v1/devices/") : -len("/revoke")]
                target_id = unquote(inner).strip("/")
                data = self.storage.revoke_device(
                    actor_token=token,
                    target_device_id=target_id,
                )
                self._send_json(200, data)
                return

            self._send_error_json(404, "not_found", "Endpoint tidak ditemukan.")
        except StorageError as exc:
            self._send_error_json(
                exc.status_code,
                exc.error,
                exc.message,
                retry_after=exc.retry_after,
            )
        except Exception as exc:  # pragma: no cover - safeguard
            self._handle_internal_error(exc)

    def _client_ip(self) -> str:
        return str(self.client_address[0])

    def _enforce_rate_limit(self, scope: str, key: str) -> None:
        retry_after = self.server.rate_limiter.hit(f"{scope}:{key}")  # type: ignore[attr-defined]
        if retry_after is not None:
            raise StorageError(
                429,
                "rate_limited",
                f"Terlalu banyak percobaan. Coba lagi dalam {retry_after} detik.",
                retry_after=retry_after,
            )

    def _handle_internal_error(self, exc: Exception) -> None:
        self.log_error("internal_error: %s", exc)
        self._send_error_json(
            500,
            "internal_error",
            "Terjadi kesalahan internal pada server.",
        )

    def _require_authenticated(self) -> str:
        token = self._extract_bearer_token()
        self.storage.authenticate_device(token)
        return token

    def _extract_bearer_token(self) -> str:
        header = self.headers.get("Authorization") or ""
        parts = header.split(None, 1)
        if len(parts) != 2 or parts[0].lower() != "bearer":
            raise StorageError(
                401,
                "unauthorized",
                "Header Authorization: Bearer <token> wajib disertakan.",
            )
        return parts[1].strip()

    def _validated_content_length(self) -> int | None:
        length_hdr = self.headers.get("Content-Length")
        if length_hdr is None:
            return None
        try:
            length = int(length_hdr)
        except ValueError:
            raise StorageError(400, "invalid_content_length", "Content-Length tidak valid.")
        if length < 0:
            raise StorageError(400, "invalid_content_length", "Content-Length tidak valid.")
        if length > 8 * 1024 * 1024:
            raise StorageError(413, "payload_too_large", "Ukuran payload melebihi batas 8 MiB.")
        return length

    def _read_json_body(self, *, allow_empty: bool = False) -> dict[str, Any]:
        length = self._validated_content_length()
        if length is None:
            if allow_empty:
                return {}
            raise StorageError(400, "empty_body", "Body JSON wajib disertakan.")
        if length == 0:
            if allow_empty:
                return {}
            raise StorageError(400, "empty_body", "Body JSON tidak boleh kosong.")
        raw = self.rfile.read(length)
        try:
            decoded = json.loads(raw.decode("utf-8"))
        except Exception:
            raise StorageError(400, "invalid_json", "Body bukan JSON UTF-8 yang valid.")
        if not isinstance(decoded, dict):
            raise StorageError(400, "invalid_json", "Root JSON harus berupa object.")
        return decoded

    def _send_json(
        self,
        status_code: int,
        payload: dict[str, Any],
        *,
        retry_after: int | None = None,
    ) -> None:
        encoded = json.dumps(payload, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
        if status_code >= 400:
            self.close_connection = True
        self.send_response(status_code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(encoded)))
        self.send_header("Cache-Control", "no-store")
        if status_code == 429:
            effective_retry = (
                max(1, int(retry_after))
                if retry_after is not None
                else max(1, int(self.config.rate_limit_window_seconds))
            )
            self.send_header("Retry-After", str(effective_retry))
        if self.close_connection:
            self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(encoded)

    def _send_error_json(
        self,
        status_code: int,
        error: str,
        message: str,
        *,
        retry_after: int | None = None,
    ) -> None:
        self._send_json(
            status_code,
            {
                "error": error,
                "message": message,
            },
            retry_after=retry_after,
        )


def create_server(config: ServerConfig) -> tuple[_SyncHttpServer, SyncStorage]:
    storage = SyncStorage(config.db_path)
    httpd = _SyncHttpServer(
        (config.host, config.port),
        SyncRequestHandler,
        storage,
        config,
    )
    return httpd, storage


def parse_args(argv: list[str] | None = None) -> ServerConfig:
    parser = argparse.ArgumentParser(description="Apotek Pribadi Private Sync Server")
    parser.add_argument(
        "--host",
        default=os.environ.get("APOTEK_SYNC_HOST", "127.0.0.1"),
        help="Host bind (default 127.0.0.1)",
    )
    parser.add_argument(
        "--port",
        type=int,
        default=int(os.environ.get("APOTEK_SYNC_PORT", "8787")),
        help="Port HTTP lokal di balik Tailscale Serve (default 8787)",
    )
    parser.add_argument(
        "--db",
        default=os.environ.get("APOTEK_SYNC_DB", "sync_data/apotek_sync.db"),
        help="Path file SQLite sync server",
    )
    parser.add_argument(
        "--bootstrap-secret",
        default=os.environ.get("APOTEK_SYNC_BOOTSTRAP_SECRET", ""),
        help="Bootstrap secret untuk inisialisasi perangkat utama",
    )
    args = parser.parse_args(argv)
    return ServerConfig(
        host=args.host,
        port=args.port,
        db_path=args.db,
        bootstrap_secret=args.bootstrap_secret,
    )


def main(argv: list[str] | None = None) -> None:
    config = parse_args(argv)
    httpd, storage = create_server(config)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:  # pragma: no cover
        pass
    finally:
        httpd.server_close()
        storage.close()


if __name__ == "__main__":  # pragma: no cover
    main()
