from __future__ import annotations

import shutil
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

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


if __name__ == "__main__":  # pragma: no cover
    unittest.main()
