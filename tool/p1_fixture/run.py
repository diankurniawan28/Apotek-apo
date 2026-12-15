"""Run a fixture phase against a new loopback-only sync server."""

import argparse
import os
from pathlib import Path
import secrets
import subprocess
import tempfile
from threading import Thread

from sync_server.server import ServerConfig, create_server


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("small", "full", "replay"))
    parser.add_argument("directory", type=Path)
    parser.add_argument("--version", required=True, choices=("v0.10.7", "v0.10.8"))
    args = parser.parse_args()
    directory = args.directory.resolve()

    with tempfile.TemporaryDirectory(prefix="apotek-p1-") as scratch:
        secret = secrets.token_urlsafe(32)
        server, storage = create_server(
            ServerConfig(
                host="127.0.0.1",
                port=0,
                db_path=str(Path(scratch) / "server.sqlite"),
                bootstrap_secret=secret,
            )
        )
        thread = Thread(target=server.serve_forever)
        thread.start()
        try:
            subprocess.run(
                ["flutter", "test", "--reporter", "expanded", "tool/p1_fixture/fixture_test.dart"],
                env={
                    **os.environ,
                    "TZ": "Asia/Jakarta",
                    "APOTEK_P1_MODE": args.mode,
                    "APOTEK_P1_DIRECTORY": str(directory),
                    "APOTEK_P1_VERSION": args.version,
                    "APOTEK_P1_SERVER": f"http://127.0.0.1:{server.server_port}",
                    "APOTEK_P1_BOOTSTRAP": secret,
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
