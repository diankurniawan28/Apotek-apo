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
_OPENSSL_PASS_ENV = "APOTEK_OPENSSL_PASS"
_TEMP_PREFIX = ".apotek-backup-"


def _secure_temp_file(directory: Path, suffix: str) -> Path:
    fd, raw_name = tempfile.mkstemp(prefix=_TEMP_PREFIX, suffix=suffix, dir=str(directory))
    os.close(fd)
    os.chmod(raw_name, 0o600)
    return Path(raw_name)


def _openssl_env(passphrase: str) -> dict[str, str]:
    env = os.environ.copy()
    env[_OPENSSL_PASS_ENV] = passphrase
    return env


def _run_openssl(source: Path, dest: Path, *, passphrase: str, decrypt: bool) -> None:
    cmd = [
        "openssl",
        "enc",
        "-d" if decrypt else "-e",
        "-aes-256-cbc",
        "-pbkdf2",
        "-salt",
        "-pass",
        f"env:{_OPENSSL_PASS_ENV}",
        "-in",
        str(source),
        "-out",
        str(dest),
    ]
    proc = subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        check=False,
        env=_openssl_env(passphrase),
    )
    if proc.returncode != 0:
        action = "Dekripsi" if decrypt else "Enkripsi"
        raise RuntimeError(f"{action} openssl gagal: {proc.stderr.strip()}")


def _apply_private_permissions(path: Path, mode: int) -> None:
    try:
        os.chmod(path, mode)
    except OSError:
        # Direktori bisa berada di filesystem yang tidak mendukung chmod.
        pass


def _ensure_private_dir(directory: Path) -> None:
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    _apply_private_permissions(directory, 0o700)


def _fsync_file(path: Path) -> None:
    with path.open("rb") as handle:
        os.fsync(handle.fileno())


def _fsync_dir(directory: Path) -> None:
    try:
        fd = os.open(str(directory), os.O_RDONLY)
    except OSError:
        return
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def verify_sqlite_backup(backup_db_path: str | os.PathLike[str]) -> BackupVerifyResult:
    path = Path(backup_db_path)
    if not path.is_file():
        raise FileNotFoundError(f"File backup tidak ditemukan: {path}")
    conn = sqlite3.connect(f"{path.resolve().as_uri()}?mode=ro&immutable=1", uri=True)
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
        with tempfile.TemporaryDirectory(prefix=_TEMP_PREFIX) as tmpdir:
            os.chmod(tmpdir, 0o700)
            restored = _secure_temp_file(Path(tmpdir), ".db")
            try:
                _run_openssl(path, restored, passphrase=passphrase, decrypt=True)
                return verify_sqlite_backup(restored)
            finally:
                restored.unlink(missing_ok=True)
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

    # Retensi harian berdasarkan tanggal kalender UTC unik (bukan jumlah file mentah)
    # agar beberapa backup pada hari yang sama tidak menggusur backup hari sebelumnya.
    daily_dates: set[tuple[int, int, int]] = set()
    for dt, path in entries:
        if len(daily_dates) >= max(0, retention_daily):
            break
        day_key = (dt.year, dt.month, dt.day)
        if day_key not in daily_dates:
            daily_dates.add(day_key)
            keep.add(path)

    weekly_seen: set[tuple[int, int]] = set()
    for dt, path in entries:
        if path in keep:
            continue
        day_key = (dt.year, dt.month, dt.day)
        if day_key in daily_dates:
            continue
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

    if not encrypt_passphrase:
        encrypt_passphrase = os.environ.get(_OPENSSL_PASS_ENV) or None

    out_dir = Path(backup_dir)
    _ensure_private_dir(out_dir)

    ts = (now or datetime.now(timezone.utc)).astimezone(timezone.utc).strftime("%Y%m%d-%H%M%S")
    final_file = out_dir / f"apotek-sync-{ts}.db{'.enc' if encrypt_passphrase else ''}"
    publish_tmp = _secure_temp_file(out_dir, ".publish.tmp")
    verified_res: BackupVerifyResult | None = None
    encrypted = bool(encrypt_passphrase)

    try:
        with tempfile.TemporaryDirectory(prefix=_TEMP_PREFIX, dir=str(out_dir)) as workdir:
            _apply_private_permissions(Path(workdir), 0o700)
            plain_tmp = _secure_temp_file(Path(workdir), ".db.tmp")
            src_conn = sqlite3.connect(f"file:{src_path}?mode=ro", uri=True, timeout=30.0)
            dest_conn = sqlite3.connect(str(plain_tmp))
            try:
                src_conn.backup(dest_conn)
                dest_conn.commit()
            finally:
                dest_conn.close()
                src_conn.close()
            _apply_private_permissions(plain_tmp, 0o600)

            if verify and not encrypt_passphrase:
                verified_res = verify_sqlite_backup(plain_tmp)

            if encrypt_passphrase:
                _run_openssl(plain_tmp, publish_tmp, passphrase=encrypt_passphrase, decrypt=False)
                _apply_private_permissions(publish_tmp, 0o600)
                if verify:
                    restored = _secure_temp_file(Path(workdir), ".restore.db")
                    try:
                        _run_openssl(publish_tmp, restored, passphrase=encrypt_passphrase, decrypt=True)
                        verified_res = verify_sqlite_backup(restored)
                    finally:
                        restored.unlink(missing_ok=True)
            else:
                os.replace(plain_tmp, publish_tmp)

        _fsync_file(publish_tmp)
        os.replace(publish_tmp, final_file)
        _fsync_dir(out_dir)
    finally:
        publish_tmp.unlink(missing_ok=True)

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
    parser.add_argument(
        "--db",
        default=os.environ.get("APOTEK_SYNC_DB", "sync_data/apotek_sync.db"),
        help="Path database sumber (default dari APOTEK_SYNC_DB)",
    )
    parser.add_argument(
        "--backup-dir",
        default=os.environ.get("APOTEK_SYNC_BACKUP_DIR", "sync_backups"),
        help="Direktori tujuan backup (default dari APOTEK_SYNC_BACKUP_DIR)",
    )
    parser.add_argument("--retention-daily", type=int, default=7)
    parser.add_argument("--retention-weekly", type=int, default=4)
    parser.add_argument(
        "--encrypt-passphrase",
        default=os.environ.get("APOTEK_OPENSSL_PASS")
        or os.environ.get("APOTEK_SYNC_BACKUP_PASSPHRASE"),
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
