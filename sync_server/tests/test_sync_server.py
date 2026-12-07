from __future__ import annotations

import json
import tempfile
import threading
import unittest
from unittest import mock
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from sync_server.server import ServerConfig, create_server
from sync_server.storage import StorageError, SyncStorage


class _MutableClock:
    def __init__(self, current: datetime) -> None:
        self.current = current

    def __call__(self) -> datetime:
        return self.current

    def advance(self, seconds: int) -> None:
        self.current = self.current + timedelta(seconds=seconds)


class SyncServerHttpTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmpdir = tempfile.TemporaryDirectory(prefix="apotek_sync_test_")
        self.db_path = Path(self.tmpdir.name) / "sync.db"
        self.config = ServerConfig(
            host="127.0.0.1",
            port=0,
            db_path=str(self.db_path),
            bootstrap_secret="rahasia-bootstrap-uji-2026",
            quiet=True,
        )
        self.httpd, self.storage = create_server(self.config)
        port = self.httpd.server_address[1]
        self.base_url = f"http://127.0.0.1:{port}"
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self) -> None:
        self.httpd.shutdown()
        self.httpd.server_close()
        self.storage.close()
        self.tmpdir.cleanup()

    def _req(
        self,
        method: str,
        path: str,
        *,
        token: str | None = None,
        body: dict[str, Any] | None = None,
        headers_override: dict[str, str] | None = None,
    ) -> tuple[int, dict[str, Any]]:
        headers: dict[str, str] = {"Accept": "application/json"}
        if token is not None:
            headers["Authorization"] = f"Bearer {token}"
        if headers_override:
            headers.update(headers_override)
        data: bytes | None = None
        if body is not None:
            data = json.dumps(body).encode("utf-8")
            headers.setdefault("Content-Type", "application/json")
        req = Request(f"{self.base_url}{path}", data=data, headers=headers, method=method)
        try:
            with urlopen(req, timeout=5) as resp:
                return resp.status, json.loads(resp.read().decode("utf-8"))
        except HTTPError as err:
            raw = err.read().decode("utf-8")
            parsed = json.loads(raw) if raw else {}
            parsed["_connection"] = err.headers.get("Connection")
            return err.code, parsed

    def test_health_bootstrap_pairing_push_pull_pagination_and_revoke(self) -> None:
        code, health = self._req("GET", "/health")
        self.assertEqual(code, 200)
        self.assertEqual(health["status"], "ok")
        self.assertEqual(health["latest_server_seq"], 0)

        # Bootstrap dengan secret salah ditolak.
        code, _ = self._req(
            "POST",
            "/v1/pairing/bootstrap",
            body={
                "bootstrap_secret": "salah",
                "device_id": "dev-a",
                "device_name": "HP Utama",
            },
        )
        self.assertEqual(code, 403)

        # Bootstrap perangkat utama -> kode 'A'.
        code, boot_a = self._req(
            "POST",
            "/v1/pairing/bootstrap",
            body={
                "device_id": "dev-a",
                "device_name": "HP Utama",
            },
            headers_override={"X-Bootstrap-Secret": "rahasia-bootstrap-uji-2026"},
        )
        self.assertEqual(code, 200)
        self.assertEqual(boot_a["device_code"], "A")
        self.assertEqual(boot_a["device_role"], "utama")
        token_a = boot_a["auth_token"]

        # Bootstrap ulang tidak mengganti token utama aktif.
        code, _ = self._req(
            "POST",
            "/v1/pairing/bootstrap",
            body={"device_id": "dev-a", "device_name": "HP Utama"},
            headers_override={"X-Bootstrap-Secret": "rahasia-bootstrap-uji-2026"},
        )
        self.assertEqual(code, 409)
        code, _ = self._req("GET", "/v1/devices", token=token_a)
        self.assertEqual(code, 200)

        # Bootstrap perangkat lain ketika utama aktif sudah ada -> 409.
        code, _ = self._req(
            "POST",
            "/v1/pairing/bootstrap",
            body={
                "device_id": "dev-lain",
                "device_name": "HP Penyusup",
            },
            headers_override={"X-Bootstrap-Secret": "rahasia-bootstrap-uji-2026"},
        )
        self.assertEqual(code, 409)

        # Buat kode pairing oleh utama dan klaim oleh pendamping B.
        code, pcode_res = self._req("POST", "/v1/pairing/create", token=token_a, body={})
        self.assertEqual(code, 200)
        pairing_code = pcode_res["pairing_code"]

        code, claim_b = self._req(
            "POST",
            "/v1/pairing/claim",
            body={
                "pairing_code": pairing_code,
                "device_id": "dev-b",
                "device_name": "HP Kasir 2",
            },
        )
        self.assertEqual(code, 200)
        self.assertEqual(claim_b["device_code"], "B")
        self.assertEqual(claim_b["device_role"], "pendamping")
        token_b = claim_b["auth_token"]

        # Kode pairing bersifat single-use: klaim ulang -> 409.
        code, _ = self._req(
            "POST",
            "/v1/pairing/claim",
            body={
                "pairing_code": pairing_code,
                "device_id": "dev-c",
                "device_name": "HP Kasir 3",
            },
        )
        self.assertEqual(code, 409)

        # Perangkat pendamping dilarang membuat kode pairing -> 403.
        code, _ = self._req("POST", "/v1/pairing/create", token=token_b, body={})
        self.assertEqual(code, 403)

        # Push > 200 event ditolak -> 400.
        oversized = [
            {
                "event_id": f"ev-over-{i}",
                "source_device_id": "dev-a",
                "aggregate_type": "obat",
                "aggregate_id": f"o-{i}",
                "event_type": "obat_upserted",
                "hlc_timestamp": f"1765000000000-{i:04d}-A",
                "payload": {"i": i},
            }
            for i in range(201)
        ]
        code, _ = self._req("POST", "/v1/sync/push", token=token_a, body={"events": oversized})
        self.assertEqual(code, 400)

        # Push 5 event + ulang 1 duplikat idempoten.
        events_batch = [
            {
                "event_id": f"ev-{i}",
                "source_device_id": "dev-a",
                "aggregate_type": "transaksi",
                "aggregate_id": f"trx-{i}",
                "event_type": "transaksi_created",
                "hlc_timestamp": f"1765000000000-000{i}-A",
                "payload": {"idx": i},
            }
            for i in range(1, 6)
        ]
        code, push1 = self._req("POST", "/v1/sync/push", token=token_a, body={"events": events_batch})
        self.assertEqual(code, 200)
        self.assertEqual(push1["latest_server_seq"], 5)
        self.assertTrue(all(r["status"] == "inserted" for r in push1["results"]))

        code, push_dup = self._req(
            "POST",
            "/v1/sync/push",
            token=token_a,
            body={"events": [events_batch[0]]},
        )
        self.assertEqual(code, 200)
        self.assertEqual(push_dup["results"][0]["status"], "duplicate")
        self.assertEqual(push_dup["results"][0]["server_seq"], 1)
        self.assertEqual(push_dup["latest_server_seq"], 5)

        # Pull paginasi (limit=2 -> 2 halaman has_more=True + 1 halaman has_more=False).
        code, p1 = self._req("GET", "/v1/sync/pull?since_seq=0&limit=2", token=token_b)
        self.assertEqual(code, 200)
        self.assertEqual([e["server_seq"] for e in p1["events"]], [1, 2])
        self.assertEqual(p1["next_seq"], 2)
        self.assertTrue(p1["has_more"])

        code, p2 = self._req("GET", "/v1/sync/pull?since_seq=2&limit=2", token=token_b)
        self.assertEqual(code, 200)
        self.assertEqual([e["server_seq"] for e in p2["events"]], [3, 4])
        self.assertEqual(p2["next_seq"], 4)
        self.assertTrue(p2["has_more"])

        code, p3 = self._req("GET", "/v1/sync/pull?since_seq=4&limit=2", token=token_b)
        self.assertEqual(code, 200)
        self.assertEqual([e["server_seq"] for e in p3["events"]], [5])
        self.assertEqual(p3["next_seq"], 5)
        self.assertFalse(p3["has_more"])

        # List devices & revoke B -> B ditolak (403) pada push & pull.
        code, dev_list = self._req("GET", "/v1/devices", token=token_a)
        self.assertEqual(code, 200)
        self.assertEqual(len(dev_list["devices"]), 2)

        code, _ = self._req("POST", "/v1/devices/dev-b/revoke", token=token_a, body={})
        self.assertEqual(code, 200)

        code, _ = self._req("GET", "/v1/sync/pull?since_seq=0&limit=10", token=token_b)
        self.assertIn(code, (401, 403))
        code, _ = self._req(
            "POST",
            "/v1/sync/push",
            token=token_b,
            body={"events": []},
        )
        self.assertIn(code, (401, 403))

        # Token tidak valid -> 401.
        code, _ = self._req("GET", "/v1/sync/pull?since_seq=0", token="token-ngawur")
        self.assertEqual(code, 401)

    def test_bootstrap_secret_from_body_and_active_primary_conflict(self) -> None:
        code, boot = self._req(
            "POST",
            "/v1/pairing/bootstrap",
            body={
                "bootstrap_secret": "rahasia-bootstrap-uji-2026",
                "device_id": "dev-a",
                "device_name": "HP Utama",
            },
        )
        self.assertEqual(code, 200)
        token = boot["auth_token"]

        code, _ = self._req(
            "POST",
            "/v1/pairing/bootstrap",
            body={
                "bootstrap_secret": "rahasia-bootstrap-uji-2026",
                "device_id": "dev-a",
                "device_name": "HP Utama",
            },
        )
        self.assertEqual(code, 409)
        code, _ = self._req("GET", "/v1/devices", token=token)
        self.assertEqual(code, 200)

    def test_body_auth_and_connection_close_for_oversized_requests(self) -> None:
        code, invalid = self._req(
            "POST",
            "/v1/sync/push",
            body={"events": []},
        )
        self.assertEqual(code, 401)
        self.assertEqual(invalid["error"], "unauthorized")

        req = Request(
            f"{self.base_url}/v1/sync/push",
            data=b"{}",
            headers={"Authorization": "Bearer invalid", "Content-Length": str(9 * 1024 * 1024)},
            method="POST",
        )
        try:
            with urlopen(req, timeout=5) as response:
                self.fail(f"Expected HTTP error, got {response.status}")
        except HTTPError as err:
            self.assertEqual(err.code, 401)

        req = Request(
            f"{self.base_url}/v1/pairing/claim",
            data=b"{}",
            headers={"Content-Length": str(9 * 1024 * 1024)},
            method="POST",
        )
        try:
            with urlopen(req, timeout=5) as response:
                self.fail(f"Expected HTTP error, got {response.status}")
        except HTTPError as err:
            self.assertEqual(err.code, 413)
            self.assertEqual(err.headers.get("Connection"), "close")

    def test_internal_error_does_not_leak_exception_details(self) -> None:
        original = self.storage.get_health

        def fail() -> dict[str, Any]:
            raise RuntimeError("detail-rahasia-yang-tidak-boleh-bocor")

        self.storage.get_health = fail  # type: ignore[method-assign]
        try:
            code, payload = self._req("GET", "/health")
        finally:
            self.storage.get_health = original  # type: ignore[method-assign]
        self.assertEqual(code, 500)
        self.assertEqual(payload["error"], "internal_error")
        self.assertNotIn("detail-rahasia", payload["message"])

    def test_pairing_attempt_rate_limit_by_ip_and_code(self) -> None:
        self.assertTrue(self.httpd.daemon_threads)
        self.assertGreater(self.config.socket_timeout, 0)

        for attempt in range(5):
            status, _ = self._req(
                "POST",
                "/v1/pairing/claim",
                body={"pairing_code": f"BAD{attempt}", "device_id": f"bad-{attempt}"},
            )
            self.assertEqual(status, 404)
        status, limited = self._req(
            "POST",
            "/v1/pairing/claim",
            body={"pairing_code": "BAD5", "device_id": "bad-5"},
        )
        self.assertEqual(status, 429)
        self.assertEqual(limited["error"], "rate_limited")

    def test_bootstrap_rate_limit_and_per_code_claim_limit(self) -> None:
        for attempt in range(5):
            status, _ = self._req(
                "POST",
                "/v1/pairing/bootstrap",
                body={
                    "bootstrap_secret": f"wrong-{attempt}",
                    "device_id": f"dev-{attempt}",
                    "device_name": "HP Salah",
                },
            )
            self.assertEqual(status, 403)
        status, limited = self._req(
            "POST",
            "/v1/pairing/bootstrap",
            body={
                "bootstrap_secret": "wrong-5",
                "device_id": "dev-5",
                "device_name": "HP Salah",
            },
        )
        self.assertEqual(status, 429)
        self.assertEqual(limited["error"], "rate_limited")

        # Per-code limit: walaupun IP berbeda-beda, percobaan berulang pada satu pairing_code diblokir.
        limiter = self.httpd.rate_limiter  # type: ignore[attr-defined]
        for _ in range(5):
            self.assertIsNone(limiter.hit("claim:code:SAME-CODE"))
        self.assertIsNotNone(limiter.hit("claim:code:SAME-CODE"))

    def test_pairing_code_ttl_expiration_and_concurrent_push(self) -> None:
        clock = _MutableClock(datetime(2026, 12, 6, 10, 0, tzinfo=timezone.utc))
        db_file = Path(self.tmpdir.name) / "ttl_sync.db"
        store = SyncStorage(db_file, clock=clock, pairing_ttl_seconds=600)
        try:
            boot_a = store.bootstrap_primary(
                bootstrap_secret="sec",
                expected_secret="sec",
                device_id="dev-a",
                device_name="Utama",
            )
            created = store.create_pairing_code(actor_token=boot_a["auth_token"])
            clock.advance(601)
            with self.assertRaises(StorageError) as ctx:
                store.claim_pairing_code(
                    pairing_code=created["pairing_code"],
                    device_id="dev-b",
                    device_name="Telat",
                )
            self.assertEqual(ctx.exception.status_code, 410)

            # Klaim perangkat kedua saat kode baru belum kedaluwarsa, lalu push serentak multithread WAL.
            fresh_code = store.create_pairing_code(actor_token=boot_a["auth_token"])
            boot_b = store.claim_pairing_code(
                pairing_code=fresh_code["pairing_code"],
                device_id="dev-b",
                device_name="Kasir B",
            )
            errors: list[Exception] = []

            def push_worker(dev_id: str, tok: str, prefix: str) -> None:
                try:
                    store.push_events(
                        actor_token=tok,
                        events=[
                            {
                                "event_id": f"{prefix}-{i}",
                                "source_device_id": dev_id,
                                "aggregate_type": "transaksi",
                                "aggregate_id": f"{prefix}-agg-{i}",
                                "event_type": "transaksi_created",
                                "hlc_timestamp": f"1765000000000-{i:04d}-{prefix}",
                                "payload": {"n": i},
                            }
                            for i in range(25)
                        ],
                    )
                except Exception as exc:  # pragma: no cover
                    errors.append(exc)

            t1 = threading.Thread(
                target=push_worker,
                args=("dev-a", boot_a["auth_token"], "A"),
            )
            t2 = threading.Thread(
                target=push_worker,
                args=("dev-b", boot_b["auth_token"], "B"),
            )
            t1.start()
            t2.start()
            t1.join()
            t2.join()
            self.assertEqual(errors, [])
            self.assertEqual(store.get_health()["latest_server_seq"], 50)
        finally:
            store.close()

    def test_retry_after_header_matches_dynamic_remaining_seconds(self) -> None:
        with mock.patch.object(self.httpd.rate_limiter, "hit", return_value=17):
            req = Request(
                f"{self.base_url}/v1/pairing/bootstrap",
                data=b'{"bootstrap_secret":"x","device_id":"d","device_name":"n"}',
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            try:
                with urlopen(req, timeout=5) as response:
                    self.fail(f"Expected 429, got {response.status}")
            except HTTPError as err:
                self.assertEqual(err.code, 429)
                self.assertEqual(err.headers.get("Retry-After"), "17")
                body = json.loads(err.read().decode("utf-8"))
                self.assertIn("17 detik", body["message"])


if __name__ == "__main__":  # pragma: no cover
    unittest.main()
