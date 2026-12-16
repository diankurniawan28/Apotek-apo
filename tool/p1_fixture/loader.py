"""Load a generated P1 fixture into a dedicated, empty HTTPS test server."""

import argparse
import hashlib
from itertools import islice
import json
import os
from pathlib import Path
import secrets
import ssl
from urllib.error import URLError
from urllib.parse import urlsplit
from urllib.request import HTTPSHandler, HTTPRedirectHandler, Request, build_opener

from sync_server.server import ServerConfig, SyncRequestHandler, create_server


_HEADER = "X-Apotek-P1-Fixture"
_MARKER = "test-server-v1"


class FixtureError(Exception):
    pass


class _FixtureHandler(SyncRequestHandler):
    def end_headers(self):
        if self.path == "/health":
            self.send_header(_HEADER, _MARKER)
        super().end_headers()


def new_test_server(state, port=0):
    state.mkdir(mode=0o700)
    secret = secrets.token_urlsafe(32)
    _write_private(state / "bootstrap.json", {"secret": secret})
    server, storage = create_server(ServerConfig(
        host="127.0.0.1", port=port, db_path=str(state / "server.sqlite"),
        bootstrap_secret=secret, quiet=True,
    ))
    server.RequestHandlerClass = _FixtureHandler
    return server, storage


class _NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class FixtureApi:
    def __init__(self, approved_url, ca=None):
        url = urlsplit(approved_url)
        if (url.scheme != "https" or not url.hostname or url.username is not None
                or url.path not in ("", "/") or url.query or url.fragment):
            raise FixtureError("Gunakan origin HTTPS uji yang disetujui.")
        context = ssl.create_default_context()
        if ca:
            context.load_verify_locations(cafile=ca)
        self.origin = f"https://{url.netloc}"
        self.opener = build_opener(HTTPSHandler(context=context), _NoRedirect())

    def request(self, path, *, body=None, token=None):
        headers = {"Accept": "application/json"}
        if token:
            headers["Authorization"] = f"Bearer {token}"
        data = None
        if body is not None:
            headers["Content-Type"] = "application/json"
            data = json.dumps(body, separators=(",", ":")).encode()
        request = Request(self.origin + path, headers=headers, data=data)
        try:
            with self.opener.open(request, timeout=30) as response:
                marker = response.headers.get(_HEADER)
                return json.load(response), marker
        except URLError as error:
            raise FixtureError(
                f"Permintaan {path} gagal (HTTP {error.code})."
                if hasattr(error, "code") else f"Koneksi HTTPS gagal pada {path}."
            ) from None

    def health(self):
        data, marker = self.request("/health")
        if marker != _MARKER or data.get("status") != "ok":
            raise FixtureError("Tujuan bukan server khusus fixture P1.")
        return data["latest_server_seq"]


def _read_private(path):
    if path.is_symlink() or not path.is_file() or path.stat().st_mode & 0o077:
        raise FixtureError("Berkas rahasia harus berupa berkas biasa berizin 0600.")
    return json.loads(path.read_text(encoding="utf-8"))


def _write_private(path, data):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as output:
        json.dump(data, output)


def _read_manifest(fixture):
    manifest = json.loads((fixture / "manifest.json").read_text(encoding="utf-8"))
    if (manifest.get("format") != 1 or manifest.get("source_version") != "v0.10.7"
            or manifest["baseline"]["sales"] not in (6, 10000)):
        raise FixtureError("Gunakan paket sintetis P1 dari GitHub Actions.")
    with (fixture / "events.jsonl").open("rb") as events:
        if hashlib.file_digest(events, "sha256").hexdigest() != manifest["events_sha256"]:
            raise FixtureError("Checksum rekaman berbeda dari manifest.")
    return manifest


def _fixture_events(fixture):
    with (fixture / "events.jsonl").open(encoding="utf-8") as stream:
        for line in stream:
            yield json.loads(line)


def _validate_events(fixture, manifest):
    users = count = 0
    device_id = None
    for event in _fixture_events(fixture):
        count += 1
        device_id = device_id or event["source_device_id"]
        if not device_id or device_id != event["source_device_id"]:
            raise FixtureError("Paket harus berasal dari satu perangkat fixture.")
        if event["event_type"] == "pengguna_upserted":
            users += 1
            user = event["payload"]["pengguna"]
            if user.get("nama") != "APJ Fiktif P1" or {"pin_hash", "pin_salt"} & user.keys():
                raise FixtureError("Akun dalam paket bukan akun sintetis P1 tanpa PIN.")
    if count != manifest["exported_events"] or users != 1:
        raise FixtureError("Jumlah rekaman atau akun sintetis tidak cocok.")
    return device_id


def load_fixture(api, fixture, bootstrap, private_dir):
    fixture = fixture.resolve()
    private_dir = private_dir.resolve()
    if private_dir.is_relative_to(fixture):
        raise FixtureError("Simpan sesi dan kode pairing di luar folder artefak.")
    manifest = _read_manifest(fixture)
    device_id = _validate_events(fixture, manifest)
    if api.health() != 0:
        raise FixtureError("Server uji sudah berisi rekaman.")
    secret = _read_private(bootstrap)["secret"]
    private_dir.mkdir(mode=0o700)
    primary, _ = api.request("/v1/pairing/bootstrap", body={
        "bootstrap_secret": secret, "device_id": device_id, "device_name": "Pemuat P1",
    })
    token = primary["auth_token"]
    pin = f"{secrets.randbelow(900000) + 100000:06d}"
    events = _fixture_events(fixture)
    sent = 0
    while batch := list(islice(events, 200)):
        for event in batch:
            if event["event_type"] == "pengguna_upserted":
                salt = secrets.token_bytes(16)
                iterations = 120000
                pin_hash = hashlib.pbkdf2_hmac("sha256", pin.encode(), salt, iterations)
                event["payload"]["pengguna"].update(
                    pin_hash=pin_hash.hex(), pin_salt=salt.hex(), pin_iterations=iterations,
                )
        response, _ = api.request("/v1/sync/push", body={"events": batch}, token=token)
        expected = [(event["event_id"], "inserted") for event in batch]
        actual = [(result["event_id"], result["status"]) for result in response["results"]]
        if actual != expected:
            raise FixtureError("Kiriman tidak utuh. Gunakan instance uji kosong yang baru.")
        sent += len(actual)
    if sent != manifest["exported_events"] or api.health() != sent:
        raise FixtureError("Jumlah rekaman server berbeda dari paket.")
    _write_private(private_dir / "session.json", {"url": api.origin, "token": token, "pin": pin})
    return sent


def make_pairing(api, private_dir, output):
    session = _read_private(private_dir / "session.json")
    if session["url"] != api.origin:
        raise FixtureError("Origin berbeda dari sesi P1.")
    api.health()
    pairing, _ = api.request("/v1/pairing/create", body={}, token=session["token"])
    _write_private(output, {
        "url": api.origin, "pairing_code": pairing["pairing_code"],
        "expires_at": pairing["expires_at"], "pin": session["pin"],
    })


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    serve = commands.add_parser("serve")
    serve.add_argument("state", type=Path, help="Direktori privat baru untuk instance uji")
    serve.add_argument("--port", type=int, default=8788)
    load = commands.add_parser("load")
    load.add_argument("fixture", type=Path)
    load.add_argument("bootstrap", type=Path)
    pair = commands.add_parser("pair")
    pair.add_argument("output", help="Nama berkas pairing baru di direktori sesi")
    for command in (load, pair):
        command.add_argument("private_dir", type=Path)
        command.add_argument("--approved-url", required=True)
        command.add_argument("--ca", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "serve":
            server, storage = new_test_server(args.state, args.port)
            try:
                print("Server uji P1 siap di loopback.", flush=True)
                server.serve_forever()
            except KeyboardInterrupt:
                pass
            finally:
                server.server_close()
                storage.close()
            return
        api = FixtureApi(args.approved_url, args.ca)
        if args.command == "load":
            print(f"{load_fixture(api, args.fixture, args.bootstrap, args.private_dir)} rekaman dimuat.")
        else:
            if not args.output or Path(args.output).name != args.output:
                raise FixtureError("Gunakan nama berkas di direktori sesi.")
            make_pairing(api, args.private_dir, args.private_dir / args.output)
            print("Berkas pairing dibuat di direktori privat.")
    except FixtureError as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
