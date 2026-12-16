"""Exercise generation and HTTPS loading on a temporary Actions server."""

import argparse
import os
from pathlib import Path
import secrets
import ssl
import subprocess
import tempfile
from threading import Thread

from sync_server.server import ServerConfig, create_server
from tool.p1_fixture.loader import FixtureApi, FixtureError, load_fixture, make_pairing, new_test_server


def _start_https_server(scratch):
    cert, key = scratch / "ca.pem", scratch / "tls.key"
    subprocess.run([
        "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
        "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1",
        "-keyout", str(key), "-out", str(cert),
    ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    state = scratch / "server"
    server, storage = new_test_server(state)
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(cert, key)
    server.socket = tls.wrap_socket(server.socket, server_side=True)
    return server, storage, cert, state / "bootstrap.json"


def _load_over_https(directory, scratch, url, cert, bootstrap):
    api = FixtureApi(url, cert)
    private = scratch / "operator"
    count = load_fixture(api, directory, bootstrap, private)
    try:
        load_fixture(api, directory, bootstrap, scratch / "duplicate")
    except FixtureError as error:
        if str(error) != "Server uji sudah berisi rekaman.":
            raise
    else:
        raise RuntimeError("Server berisi rekaman seharusnya ditolak.")
    pairing = private / "pairing.json"
    make_pairing(api, private, pairing)
    return {
        "APOTEK_P1_CA": str(cert), "APOTEK_P1_PAIRING": str(pairing),
        "APOTEK_P1_PUSHED": str(count),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("small", "full", "replay"))
    parser.add_argument("directory", type=Path)
    parser.add_argument("--version", required=True, choices=("v0.10.7", "v0.10.8", "v0.10.13"))
    args = parser.parse_args()
    directory = args.directory.resolve()

    with tempfile.TemporaryDirectory(prefix="apotek-p1-") as temporary:
        scratch = Path(temporary)
        if args.mode == "replay":
            server, storage, cert, bootstrap = _start_https_server(scratch)
            url = f"https://127.0.0.1:{server.server_port}"
        else:
            secret = secrets.token_urlsafe(32)
            server, storage = create_server(ServerConfig(
                host="127.0.0.1",
                port=0,
                db_path=str(scratch / "server.sqlite"),
                bootstrap_secret=secret,
            ))
            url = f"http://127.0.0.1:{server.server_port}"
        thread = Thread(target=server.serve_forever)
        thread.start()
        try:
            credentials = (
                _load_over_https(directory, scratch, url, cert, bootstrap)
                if args.mode == "replay" else {"APOTEK_P1_BOOTSTRAP": secret}
            )
            subprocess.run(
                ["flutter", "test", "--reporter", "expanded", "tool/p1_fixture/fixture_test.dart"],
                env={
                    **os.environ,
                    "TZ": "Asia/Jakarta",
                    "APOTEK_P1_MODE": args.mode,
                    "APOTEK_P1_DIRECTORY": str(directory),
                    "APOTEK_P1_VERSION": args.version,
                    "APOTEK_P1_SERVER": url,
                    **credentials,
                },
                check=True,
            )
        finally:
            server.shutdown()
            thread.join()
            server.server_close()
            storage.close()


if __name__ == "__main__":
    main()
