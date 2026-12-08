from __future__ import annotations

import os
import shutil
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest import mock

import sync_server.backup as backup_module
from sync_server.backup import (
    create_backup,
    main as backup_main,
    verify_restore_artifact,
)
from sync_server.storage import SyncStorage


class SyncBackupTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmpdir = tempfile.TemporaryDirectory(prefix="apotek_sync_bak_")
        self.root = Path(self.tmpdir.name)
        self.db_path = self.root / "sync.db"
        self.backup_dir = self.root / "backups"
        self.storage = SyncStorage(self.db_path)

    def tearDown(self) -> None:
        self.storage.close()
        self.tmpdir.cleanup()

    def test_online_backup_during_wal_verify_restore_and_retention(self) -> None:
        boot = self.storage.bootstrap_primary(
            bootstrap_secret="sec",
            expected_secret="sec",
            device_id="dev-a",
            device_name="Utama",
        )
        self.storage.push_events(
            actor_token=boot["auth_token"],
            events=[
                {
                    "event_id": f"ev-bak-{i}",
                    "source_device_id": "dev-a",
                    "aggregate_type": "obat",
                    "aggregate_id": f"o-{i}",
                    "event_type": "obat_upserted",
                    "hlc_timestamp": f"1765000000000-{i:04d}-A",
                    "payload": {"idx": i},
                }
                for i in range(5)
            ],
        )
        # Pastikan file WAL aktif ada sebelum backup online.
        wal_file = Path(f"{self.db_path}-wal")
        self.assertTrue(wal_file.exists())

        outcome = create_backup(
            self.db_path,
            self.backup_dir,
            retention_daily=2,
            retention_weekly=1,
            verify=True,
            now=datetime(2026, 12, 6, 2, 15, tzinfo=timezone.utc),
        )
        self.assertTrue(outcome.backup_file.is_file())
        self.assertFalse(outcome.encrypted)
        self.assertIsNotNone(outcome.verified)
        self.assertEqual(outcome.verified.integrity.lower(), "ok")
        self.assertEqual(outcome.verified.devices_count, 1)
        self.assertEqual(outcome.verified.events_count, 5)

        # CLI --verify-restore.
        backup_main(["--verify-restore", str(outcome.backup_file)])

        # Uji rotasi: tambah backup di hari berbeda & pekan berbeda.
        create_backup(
            self.db_path,
            self.backup_dir,
            retention_daily=2,
            retention_weekly=1,
            now=datetime(2026, 12, 13, 2, 15, tzinfo=timezone.utc),
        )
        create_backup(
            self.db_path,
            self.backup_dir,
            retention_daily=2,
            retention_weekly=1,
            now=datetime(2026, 12, 20, 2, 15, tzinfo=timezone.utc),
        )
        out_latest = create_backup(
            self.db_path,
            self.backup_dir,
            retention_daily=2,
            retention_weekly=1,
            now=datetime(2026, 12, 27, 2, 15, tzinfo=timezone.utc),
        )
        remaining = list(self.backup_dir.glob("apotek-sync-*.db"))
        # 2 harian terbaru + 1 mingguan = 3 file tetap dipertahankan, sisanya terhapus.
        self.assertEqual(len(remaining), 3)
        self.assertEqual(len(out_latest.pruned_files), 1)

    @unittest.skipUnless(shutil.which("openssl"), "openssl tidak tersedia di PATH")
    def test_encrypted_backup_and_verify_restore(self) -> None:
        boot = self.storage.bootstrap_primary(
            bootstrap_secret="sec",
            expected_secret="sec",
            device_id="dev-a",
            device_name="Utama",
        )
        self.storage.push_events(
            actor_token=boot["auth_token"],
            events=[
                {
                    "event_id": "ev-enc-1",
                    "source_device_id": "dev-a",
                    "aggregate_type": "obat",
                    "aggregate_id": "o-1",
                    "event_type": "obat_upserted",
                    "hlc_timestamp": "1765000000000-0001-A",
                    "payload": {"kode": "OBT-A-0001"},
                }
            ],
        )

        outcome = create_backup(
            self.db_path,
            self.backup_dir,
            encrypt_passphrase="kunci-backup-apotek-uji",
            verify=True,
            now=datetime(2026, 12, 6, 3, 0, tzinfo=timezone.utc),
        )
        self.assertTrue(outcome.encrypted)
        self.assertTrue(outcome.backup_file.name.endswith(".db.enc"))
        res = verify_restore_artifact(
            outcome.backup_file,
            passphrase="kunci-backup-apotek-uji",
        )
        self.assertEqual(res.integrity.lower(), "ok")
        self.assertEqual(res.events_count, 1)
        self.assertEqual(outcome.backup_file.stat().st_mode & 0o777, 0o600)
        self.assertEqual(self.backup_dir.stat().st_mode & 0o777, 0o700)
        self.assertEqual(list(self.backup_dir.glob(".apotek-backup-*")), [])

    @unittest.skipUnless(shutil.which("openssl"), "openssl tidak tersedia di PATH")
    def test_environment_passphrase_is_not_exposed_in_process_arguments(self) -> None:
        self.storage.bootstrap_primary(
            bootstrap_secret="sec",
            expected_secret="sec",
            device_id="dev-a",
            device_name="Utama",
        )
        passphrase = "environment-secret-for-tests"
        previous = os.environ.get("APOTEK_OPENSSL_PASS")
        os.environ["APOTEK_OPENSSL_PASS"] = passphrase
        try:
            original_run = backup_module.subprocess.run

            def capture_run(*args: object, **kwargs: object) -> object:
                cmd = list(args[0])  # type: ignore[arg-type]
                self.assertTrue(all(passphrase not in str(a) for a in cmd))
                self.assertIn("env:APOTEK_OPENSSL_PASS", cmd)
                self.assertEqual(kwargs["env"]["APOTEK_OPENSSL_PASS"], passphrase)  # type: ignore[index]
                return original_run(*args, **kwargs)  # type: ignore[arg-type]

            with mock.patch.object(backup_module.subprocess, "run", side_effect=capture_run):
                outcome = create_backup(
                    self.db_path,
                    self.backup_dir,
                    verify=True,
                    now=datetime(2026, 12, 6, 4, 0, tzinfo=timezone.utc),
                )
        finally:
            if previous is None:
                os.environ.pop("APOTEK_OPENSSL_PASS", None)
            else:
                os.environ["APOTEK_OPENSSL_PASS"] = previous
        self.assertTrue(outcome.encrypted)
        self.assertTrue(outcome.backup_file.name.endswith(".db.enc"))
        self.assertIsNotNone(outcome.verified)

    @unittest.skipUnless(shutil.which("openssl"), "openssl tidak tersedia di PATH")
    def test_restore_verification_temp_file_is_private_and_deleted(self) -> None:
        self.storage.bootstrap_primary(
            bootstrap_secret="sec",
            expected_secret="sec",
            device_id="dev-a",
            device_name="Utama",
        )
        observed: list[tuple[int, int, bool]] = []
        original_verify = backup_module.verify_sqlite_backup

        def capture_verify(path: str | os.PathLike[str]) -> object:
            candidate = Path(path)
            observed.append(
                (
                    candidate.stat().st_mode & 0o777,
                    candidate.parent.stat().st_mode & 0o777,
                    candidate.exists(),
                )
            )
            return original_verify(candidate)

        with mock.patch.object(backup_module, "verify_sqlite_backup", side_effect=capture_verify):
            outcome = create_backup(
                self.db_path,
                self.backup_dir,
                encrypt_passphrase="kunci-backup-apotek-uji",
                verify=True,
                now=datetime(2026, 12, 6, 5, 0, tzinfo=timezone.utc),
            )
        self.assertTrue(outcome.encrypted)
        restored_checks = [entry for entry in observed if entry[0] == 0o600]
        self.assertTrue(restored_checks)
        self.assertEqual(restored_checks[0][1], 0o700)
        self.assertTrue(restored_checks[0][2])

    def test_failed_encryption_removes_plaintext_temp_files(self) -> None:
        self.storage.bootstrap_primary(
            bootstrap_secret="sec",
            expected_secret="sec",
            device_id="dev-a",
            device_name="Utama",
        )
        with mock.patch.object(
            backup_module,
            "_run_openssl",
            side_effect=RuntimeError("enkripsi gagal"),
        ):
            with self.assertRaises(RuntimeError):
                create_backup(
                    self.db_path,
                    self.backup_dir,
                    encrypt_passphrase="kunci-backup-apotek-uji",
                    verify=False,
                    now=datetime(2026, 12, 6, 6, 0, tzinfo=timezone.utc),
                )
        self.assertEqual(list(self.backup_dir.glob("*.db")), [])
        self.assertEqual(list(self.backup_dir.glob("*.enc")), [])
        self.assertEqual(list(self.backup_dir.glob(".apotek-backup-*")), [])

    def test_daily_rotation_by_calendar_date_and_immutable_verify(self) -> None:
        self.storage.bootstrap_primary(
            bootstrap_secret="sec",
            expected_secret="sec",
            device_id="dev-a",
            device_name="Utama",
        )
        # 2 backup pada tanggal 2026-12-07 tidak boleh menggusur backup 2026-12-06 saat retention_daily=2.
        d1 = create_backup(
            self.db_path,
            self.backup_dir,
            retention_daily=2,
            retention_weekly=0,
            now=datetime(2026, 12, 6, 8, 0, tzinfo=timezone.utc),
        )
        create_backup(
            self.db_path,
            self.backup_dir,
            retention_daily=2,
            retention_weekly=0,
            now=datetime(2026, 12, 7, 8, 0, tzinfo=timezone.utc),
        )
        d2_late = create_backup(
            self.db_path,
            self.backup_dir,
            retention_daily=2,
            retention_weekly=0,
            now=datetime(2026, 12, 7, 16, 0, tzinfo=timezone.utc),
        )
        remaining = sorted(p.name for p in self.backup_dir.glob("apotek-sync-*.db"))
        self.assertEqual(len(remaining), 2)
        self.assertIn(d1.backup_file.name, remaining)
        self.assertIn(d2_late.backup_file.name, remaining)
        # Verifikasi backup pada direktori read-only tetap sukses berkat immutable=1.
        verified = verify_restore_artifact(d2_late.backup_file)
        self.assertEqual(verified.integrity.lower(), "ok")


if __name__ == "__main__":  # pragma: no cover
    unittest.main()
