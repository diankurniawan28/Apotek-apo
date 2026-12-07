from __future__ import annotations

import argparse
import os
import re
import sqlite3
import subprocess
import tempfile
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path


@dataclass(slots=True)
class BackupVerifyResult:
    integrity: str
    devices_count: int
    pairing_codes_count: int
    events_count: int


@dataclass(slots=True)
class BackupOutcome:
    backup_file: Path
    encrypted: bool
    verified: BackupVerifyResult | None
    pruned_files: list[Path]


_TS_REGEX = re.compile(r"^apotek-sync-(\d{8}-\d{6})\.db(?:\.enc)?$")


def verify_sqlite_backup(backup_db_path: str | os.PathLike[str]) -> BackupVerifyResult:
    path = Path(backup_db_path)
    if not path.is_file():
        raise FileNotFoundError(f"File backup tidak ditemukan: {path}")
    conn = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    try:
        integrity_rows = conn.execute("PRAGMA integrity_check").fetchall()
        integrity = str(integrity_rows[0][0]) if integrity_rows else ""
        if integrity.lower() != "ok":
            raise RuntimeError(f"PRAGMA integrity_check gagal: {integrity}")

        tables = {
            str(r[0])
            for r in conn.execute(
                "SELECT name FROM sqlite_master WHERE type = 'table'"
            ).fetchall()
        }
        for required in ("devices", "pairing_codes", "events"):
            if required not in tables:
                raise RuntimeError(f"Tabel wajib tidak ada di backup: {required}")

        devices_count = int(conn.execute("SELECT COUNT(*) FROM devices").fetchone()[0])
        pairing_count = int(conn.execute("SELECT COUNT(*) FROM pairing_codes").fetchone()[0])
        events_count = int(conn.execute("SELECT COUNT(*) FROM events").fetchone()[0])
        return BackupVerifyResult(
            integrity=integrity,
            devices_count=devices_count,
            pairing_codes_count=pairing_count,
            events_count=events_count,
        )
    finally:
        conn.close()


def verify_restore_artifact(
    backup_file: str | os.PathLike[str],
    *,
    passphrase: str | None = None,
) -> BackupVerifyResult:
    path = Path(backup_file)
    if path.name.endswith(".enc"):
        if not passphrase:
            raise ValueError("Passphrase wajib diberikan untuk memverifikasi backup .enc")
        with tempfile.TemporaryDirectory(prefix="apotek_verify_") as tmpdir:
            restored = Path(tmpdir) / "restored.db"
            cmd = [
                "openssl",
                "enc",
                "-d",
                "-aes-256-cbc",
                "-pbkdf2",
                "-pass",
                f"pass:{passphrase}",
                "-in",
                str(path),
                "-out",
                str(restored),
            ]
            proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
            if proc.returncode != 0:
                raise RuntimeError(f"Dekripsi openssl gagal: {proc.stderr.strip()}")
            return verify_sqlite_backup(restored)
    return verify_sqlite_backup(path)


def rotate_backups(
    backup_dir: str | os.PathLike[str],
    *,
    retention_daily: int = 7,
    retention_weekly: int = 4,
) -> list[Path]:
    directory = Path(backup_dir)
    entries: list[tuple[datetime, Path]] = []
    for item in directory.iterdir():
        if not item.is_file():
            continue
        match = _TS_REGEX.match(item.name)
        if not match:
            continue
        dt = datetime.strptime(match.group(1), "%Y%m%d-%H%M%S").replace(tzinfo=timezone.utc)
        entries.append((dt, item))

    entries.sort(key=lambda pair: pair[0], reverse=True)
    keep: set[Path] = set()

    for _, path in entries[: max(0, retention_daily)]:
        keep.add(path)

    weekly_seen: set[tuple[int, int]] = set()
    for dt, path in entries[max(0, retention_daily) :]:
        if len(weekly_seen) >= max(0, retention_weekly):
            break
        iso_cal = dt.isocalendar()
        wk = (iso_cal.year, iso_cal.week)
        if wk not in weekly_seen:
            weekly_seen.add(wk)
            keep.add(path)

    pruned: list[Path] = []
    for _, path in entries:
        if path not in keep:
            path.unlink(missing_ok=True)
            pruned.append(path)
    return pruned


def create_backup(
    db_path: str | os.PathLike[str],
    backup_dir: str | os.PathLike[str],
    *,
    retention_daily: int = 7,
    retention_weekly: int = 4,
    encrypt_passphrase: str | None = None,
    verify: bool = True,
    now: datetime | None = None,
) -> BackupOutcome:
    src_path = Path(db_path)
    if not src_path.is_file():
        raise FileNotFoundError(f"Database sumber tidak ditemukan: {src_path}")

    out_dir = Path(backup_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    ts = (now or datetime.now(timezone.utc)).astimezone(timezone.utc).strftime("%Y%m%d-%H%M%S")
    plain_dest = out_dir / f"apotek-sync-{ts}.db"

    src_conn = sqlite3.connect(f"file:{src_path}?mode=ro", uri=True, timeout=30.0)
    dest_conn = sqlite3.connect(str(plain_dest))
    try:
        src_conn.backup(dest_conn)
        dest_conn.commit()
    finally:
        dest_conn.close()
        src_conn.close()

    verified_res: BackupVerifyResult | None = None
    if verify:
        verified_res = verify_sqlite_backup(plain_dest)

    final_file = plain_dest
    encrypted = False
    if encrypt_passphrase:
        enc_dest = out_dir / f"apotek-sync-{ts}.db.enc"
        cmd = [
            "openssl",
            "enc",
            "-aes-256-cbc",
            "-pbkdf2",
            "-salt",
            "-pass",
            f"pass:{encrypt_passphrase}",
            "-in",
            str(plain_dest),
            "-out",
            str(enc_dest),
        ]
        proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if proc.returncode != 0:
            raise RuntimeError(f"Enkripsi openssl gagal: {proc.stderr.strip()}")
        plain_dest.unlink(missing_ok=True)
        if verify:
            verified_res = verify_restore_artifact(enc_dest, passphrase=encrypt_passphrase)
        final_file = enc_dest
        encrypted = True

    pruned = rotate_backups(
        out_dir,
        retention_daily=retention_daily,
        retention_weekly=retention_weekly,
    )
    return BackupOutcome(
        backup_file=final_file,
        encrypted=encrypted,
        verified=verified_res,
        pruned_files=pruned,
    )


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description="Apotek Pribadi Sync Server SQLite Backup")
    parser.add_argument("--db", default="sync_data/apotek_sync.db", help="Path database sumber")
    parser.add_argument("--backup-dir", default="sync_backups", help="Direktori tujuan backup")
    parser.add_argument("--retention-daily", type=int, default=7)
    parser.add_argument("--retention-weekly", type=int, default=4)
    parser.add_argument(
        "--encrypt-passphrase",
        default=os.environ.get("APOTEK_SYNC_BACKUP_PASSPHRASE"),
        help="Passphrase opsional untuk enkripsi AES-256 via openssl",
    )
    parser.add_argument(
        "--verify",
        action="store_true",
        default=False,
        help="Verifikasi PRAGMA integrity_check setelah backup",
    )
    parser.add_argument(
        "--verify-restore",
        dest="verify_restore_file",
        help="Verifikasi integritas file backup/restore yang sudah ada",
    )
    args = parser.parse_args(argv)

    if args.verify_restore_file:
        res = verify_restore_artifact(
            args.verify_restore_file,
            passphrase=args.encrypt_passphrase,
        )
        print(
            f"RESTORE_OK integrity={res.integrity} devices={res.devices_count} "
            f"pairing_codes={res.pairing_codes_count} events={res.events_count}"
        )
        return

    outcome = create_backup(
        args.db,
        args.backup_dir,
        retention_daily=args.retention_daily,
        retention_weekly=args.retention_weekly,
        encrypt_passphrase=args.encrypt_passphrase,
        verify=args.verify,
    )
    print(
        f"BACKUP_OK file={outcome.backup_file} encrypted={outcome.encrypted} "
        f"pruned={len(outcome.pruned_files)}"
    )


if __name__ == "__main__":  # pragma: no cover
    main()
