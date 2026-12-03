"""Serve the download website and local release files on loopback."""

import argparse
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import mimetypes
import os
from pathlib import Path
import shutil
from urllib.parse import unquote


ROOT = Path(__file__).resolve().parent
DOWNLOADS = {
    "HuanhuaCanvas-Setup-0.1.0.exe",
    "HuanhuaCanvas-Portable-0.1.0.zip",
    "HuanhuaCanvas-0.1.0-macos-arm64-local.dmg",
    "HuanhuaCanvas-0.1.0-macos-x86_64-local.dmg",
    "SHA256SUMS.txt",
}


class PreviewHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.serve_file(include_body=True)

    def do_HEAD(self):
        self.serve_file(include_body=False)

    def serve_file(self, *, include_body):
        try:
            path = unquote(self.path.partition("?")[0], errors="strict")
        except UnicodeDecodeError:
            self.send_error(HTTPStatus.NOT_FOUND)
            return

        parts = path[1:].split("/")
        if (
            not path.startswith("/")
            or any(character in path for character in ("\\", ":", "\0"))
            or any(part in (".", "..") for part in parts)
        ):
            self.send_error(HTTPStatus.NOT_FOUND)
            return

        download = parts[0] == "downloads"
        if download:
            if len(parts) != 2 or parts[1] not in DOWNLOADS:
                self.send_error(HTTPStatus.NOT_FOUND)
                return
            directory = ROOT / "release"
            request_file = directory / parts[1]
        else:
            directory = ROOT / "docs"
            if not parts[-1]:
                parts[-1] = "index.html"
            request_file = directory.joinpath(*parts)

        try:
            resolved_file = request_file.resolve(strict=True)
            if not resolved_file.is_relative_to(directory) or not resolved_file.is_file():
                self.send_error(HTTPStatus.NOT_FOUND)
                return
            source = resolved_file.open("rb")
        except (OSError, RuntimeError):
            self.send_error(HTTPStatus.NOT_FOUND)
            return

        with source:
            content_type = mimetypes.guess_type(resolved_file.name)[0]
            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", content_type or "application/octet-stream")
            self.send_header("Content-Length", str(os.fstat(source.fileno()).st_size))
            if download:
                self.send_header("Content-Disposition", f'attachment; filename="{parts[1]}"')
            self.end_headers()
            if include_body:
                try:
                    shutil.copyfileobj(source, self.wfile)
                except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
                    pass


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=4178)
    args = parser.parse_args()

    with ThreadingHTTPServer(("127.0.0.1", args.port), PreviewHandler) as server:
        print(f"Preview: http://127.0.0.1:{server.server_port}/", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
