#!/usr/bin/env python3
"""Download all objects below an S3-compatible wordbooks/ prefix.

The script intentionally uses only the Python standard library so it can be
run independently of the Flutter/Dart toolchain. Credentials are read from
S3_ACCESS_KEY_ID and S3_SECRET_ACCESS_KEY and are never printed.
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import hmac
import json
import os
import pathlib
import re
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from dataclasses import dataclass


DEFAULT_ENDPOINT = "s3.cstcloud.cn"
DEFAULT_BUCKET = "32be744530ff4a4b9be7bf802bd959b8"
DEFAULT_REGION = "us-east-1"
DEFAULT_USER_AGENT = "S3 browser 13.1.1"
EMPTY_PAYLOAD_HASH = hashlib.sha256(b"").hexdigest()


@dataclass(frozen=True)
class RemoteObject:
    key: str
    size: int
    etag: str | None
    last_modified: str | None


def aws_quote(value: str) -> str:
    return urllib.parse.quote(value, safe="-_.~")


def utc_now() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc)


def amz_date(value: dt.datetime) -> str:
    return value.strftime("%Y%m%dT%H%M%SZ")


def date_stamp(value: dt.datetime) -> str:
    return value.strftime("%Y%m%d")


def derive_signing_key(secret: str, day: str, region: str) -> bytes:
    def sign(key: bytes, message: str) -> bytes:
        return hmac.new(key, message.encode("utf-8"), hashlib.sha256).digest()

    return sign(sign(sign(sign(("AWS4" + secret).encode("utf-8"), day), region), "s3"), "aws4_request")


def signed_headers(
    method: str,
    path: str,
    query: dict[str, str],
    endpoint: str,
    access_key: str,
    secret_key: str,
    region: str,
    user_agent: str,
) -> dict[str, str]:
    now = utc_now()
    timestamp = amz_date(now)
    day = date_stamp(now)
    canonical_query = "&".join(
        f"{aws_quote(key)}={aws_quote(value)}"
        for key, value in sorted(query.items())
    )
    canonical_headers = (
        f"host:{endpoint}\n"
        f"x-amz-content-sha256:{EMPTY_PAYLOAD_HASH}\n"
        f"x-amz-date:{timestamp}\n"
    )
    signed = "host;x-amz-content-sha256;x-amz-date"
    canonical_request = "\n".join(
        [
            method,
            path,
            canonical_query,
            canonical_headers,
            signed,
            EMPTY_PAYLOAD_HASH,
        ]
    )
    scope = f"{day}/{region}/s3/aws4_request"
    string_to_sign = "\n".join(
        [
            "AWS4-HMAC-SHA256",
            timestamp,
            scope,
            hashlib.sha256(canonical_request.encode("utf-8")).hexdigest(),
        ]
    )
    signature = hmac.new(
        derive_signing_key(secret_key, day, region),
        string_to_sign.encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()
    return {
        "Authorization": (
            "AWS4-HMAC-SHA256 "
            f"Credential={access_key}/{scope}, "
            f"SignedHeaders={signed}, Signature={signature}"
        ),
        "x-amz-content-sha256": EMPTY_PAYLOAD_HASH,
        "x-amz-date": timestamp,
        "User-Agent": user_agent,
    }


def local_name(tag: str) -> str:
    return tag.rsplit("}", 1)[-1]


def child_text(element: ET.Element, name: str) -> str | None:
    for child in element.iter():
        if local_name(child.tag) == name:
            return child.text or ""
    return None


def parse_listing(body: bytes) -> tuple[list[RemoteObject], str | None]:
    root = ET.fromstring(body)
    if local_name(root.tag) != "ListBucketResult":
        raise ValueError("Expected an S3 ListBucketResult document")
    objects: list[RemoteObject] = []
    for element in root.iter():
        if local_name(element.tag) != "Contents":
            continue
        key = child_text(element, "Key") or ""
        size_text = child_text(element, "Size") or "0"
        objects.append(
            RemoteObject(
                key=key,
                size=int(size_text),
                etag=(child_text(element, "ETag") or "").strip('"') or None,
                last_modified=child_text(element, "LastModified"),
            )
        )
    truncated = (child_text(root, "IsTruncated") or "false").lower() == "true"
    token = child_text(root, "NextContinuationToken")
    if truncated and not token:
        raise ValueError("Truncated S3 listing has no continuation token")
    if any(not item.key or item.size < 0 for item in objects):
        raise ValueError("Listing contains an empty key or negative size")
    return objects, token if truncated else None


class S3Downloader:
    def __init__(self, args: argparse.Namespace) -> None:
        self.endpoint = args.endpoint
        self.bucket = args.bucket
        self.region = args.region
        self.user_agent = args.user_agent
        self.access_key = os.environ.get("S3_ACCESS_KEY_ID", "").strip()
        self.secret_key = os.environ.get("S3_SECRET_ACCESS_KEY", "").strip()
        if not self.access_key or not self.secret_key:
            raise RuntimeError(
                "Set S3_ACCESS_KEY_ID and S3_SECRET_ACCESS_KEY before running."
            )
        self.timeout = args.timeout
        self.retries = args.retries
        self.max_keys = args.max_keys

    def request(self, method: str, path: str, query: dict[str, str]) -> bytes:
        query_string = urllib.parse.urlencode(query)
        url = f"https://{self.endpoint}{path}"
        if query_string:
            url += "?" + query_string
        headers = signed_headers(
            method,
            path,
            query,
            self.endpoint,
            self.access_key,
            self.secret_key,
            self.region,
            self.user_agent,
        )
        last_error: Exception | None = None
        for attempt in range(self.retries + 1):
            try:
                request = urllib.request.Request(url, headers=headers, method=method)
                with urllib.request.urlopen(request, timeout=self.timeout) as response:
                    return response.read()
            except (urllib.error.HTTPError, urllib.error.URLError, TimeoutError) as error:
                last_error = error
                if attempt >= self.retries:
                    break
                time.sleep(min(2**attempt, 10))
        raise RuntimeError(f"S3 request failed: {method} {path}: {last_error}")

    def list_objects(self, prefix: str) -> list[RemoteObject]:
        objects: list[RemoteObject] = []
        seen_keys: set[str] = set()
        token: str | None = None
        seen_tokens: set[str] = set()
        while True:
            query = {"list-type": "2", "max-keys": str(self.max_keys), "prefix": prefix}
            if token:
                query["continuation-token"] = token
            body = self.request("GET", f"/{self.bucket}", query)
            page, next_token = parse_listing(body)
            for item in page:
                if item.key in seen_keys or not item.key.startswith(prefix):
                    raise ValueError("Listing contains a duplicate or out-of-prefix key")
                seen_keys.add(item.key)
            objects.extend(page)
            if not next_token:
                return objects
            if next_token in seen_tokens:
                raise RuntimeError("S3 listing returned a repeated continuation token")
            seen_tokens.add(next_token)
            token = next_token

    def download(self, remote: RemoteObject, destination: pathlib.Path) -> int:
        path = "/" + self.bucket + "/" + "/".join(aws_quote(part) for part in remote.key.split("/"))
        url = f"https://{self.endpoint}{path}"
        destination.parent.mkdir(parents=True, exist_ok=True)
        last_error: Exception | None = None
        for attempt in range(self.retries + 1):
            descriptor, temp_name = tempfile.mkstemp(
                prefix=destination.name + ".", suffix=".part", dir=destination.parent
            )
            os.close(descriptor)
            temporary = pathlib.Path(temp_name)
            try:
                headers = signed_headers(
                    "GET", path, {}, self.endpoint, self.access_key,
                    self.secret_key, self.region, self.user_agent
                )
                request = urllib.request.Request(url, headers=headers, method="GET")
                with urllib.request.urlopen(request, timeout=self.timeout) as response:
                    expected = response.headers.get("Content-Length")
                    expected_size = int(expected) if expected else remote.size
                    with temporary.open("wb") as output:
                        written = 0
                        while True:
                            chunk = response.read(1024 * 1024)
                            if not chunk:
                                break
                            output.write(chunk)
                            written += len(chunk)
                if written != expected_size or written != remote.size:
                    raise IOError(
                        f"size mismatch ({written} bytes, expected {expected_size}/{remote.size})"
                    )
                # Publish without replacing files created by another session.
                if os.name == "nt":
                    os.rename(temporary, destination)
                else:
                    os.link(temporary, destination)
                    temporary.unlink()
                return written
            except (urllib.error.HTTPError, urllib.error.URLError, TimeoutError, OSError) as error:
                last_error = error
                if attempt < self.retries:
                    time.sleep(min(2**attempt, 10))
            finally:
                temporary.unlink(missing_ok=True)
        raise RuntimeError(f"download failed: {remote.key}: {last_error}")


def safe_relative_path(key: str, prefix: str) -> pathlib.PurePosixPath:
    if not key.startswith(prefix):
        raise ValueError(f"object is outside requested prefix: {key}")
    relative = key[len(prefix) :]
    path = pathlib.PurePosixPath(relative)
    parts = relative.split("/")
    invalid = any(
        part in ("", ".", "..")
        or part.endswith((".", " "))
        or re.search(r'[<>:"\\|?*\x00-\x1f]', part)
        or re.fullmatch(r"(?i)(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?", part)
        for part in parts
    )
    if not relative or path.is_absolute() or invalid:
        raise ValueError(f"unsafe object key: {key}")
    return path


def write_manifest(path: pathlib.Path, objects: list[RemoteObject]) -> None:
    payload = [
        {
            "key": item.key,
            "size": item.size,
            "etag": item.etag,
            "last_modified": item.last_modified,
        }
        for item in objects
    ]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", default=r"L:\wordbook2.0", type=pathlib.Path)
    parser.add_argument("--prefix", default="wordbooks/")
    parser.add_argument("--manifest", type=pathlib.Path)
    parser.add_argument("--endpoint", default=os.environ.get("S3_ENDPOINT", DEFAULT_ENDPOINT))
    parser.add_argument("--bucket", default=os.environ.get("S3_BUCKET", DEFAULT_BUCKET))
    parser.add_argument("--region", default=os.environ.get("S3_REGION", DEFAULT_REGION))
    parser.add_argument("--user-agent", default=os.environ.get("S3_USER_AGENT", DEFAULT_USER_AGENT))
    parser.add_argument("--max-keys", type=int, default=1000)
    parser.add_argument("--retries", type=int, default=3)
    parser.add_argument("--timeout", type=int, default=60)
    parser.add_argument("--list-only", action="store_true")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    if not 1 <= args.max_keys <= 1000 or args.retries < 0 or args.timeout < 1:
        raise SystemExit("--max-keys, --timeout must be positive; --retries cannot be negative")
    if not args.prefix or not args.prefix.endswith("/"):
        raise SystemExit("--prefix must be a non-empty directory prefix ending in /")
    downloader = S3Downloader(args)
    objects = downloader.list_objects(args.prefix)
    total_bytes = sum(item.size for item in objects)
    print(f"Remote prefix: {args.prefix}")
    print(f"Remote objects: {len(objects)}")
    print(f"Remote bytes: {total_bytes}", flush=True)
    manifest = args.manifest or args.root / "_remote_wordbooks_manifest.json"
    write_manifest(manifest, objects)
    print(f"Manifest: {manifest}")
    if args.list_only:
        return 0

    succeeded = skipped = conflicts = failed = downloaded_bytes = directories = 0
    failures: list[dict[str, str]] = []
    root = args.root.resolve()
    seen_paths: set[str] = set()
    for item in objects:
        try:
            if item.key.endswith("/") and item.size == 0:
                if item.key != args.prefix:
                    safe_relative_path(item.key[:-1], args.prefix)
                directories += 1
                continue
            relative = safe_relative_path(item.key, args.prefix)
            destination = (root / pathlib.Path(*relative.parts)).resolve()
            if root != destination and root not in destination.parents:
                raise ValueError(f"resolved path escapes download root: {item.key}")
            folded = str(destination).casefold()
            if folded in seen_paths:
                raise ValueError(f"case-insensitive path collision: {item.key}")
            seen_paths.add(folded)
            if destination.exists():
                if destination.is_file() and destination.stat().st_size == item.size:
                    skipped += 1
                    continue
                conflicts += 1
                failures.append({"key": item.key, "error": "existing file has a different size"})
                continue
            print(f"Downloading: {item.key}", flush=True)
            written = downloader.download(item, destination)
            succeeded += 1
            downloaded_bytes += written
            print(f"Downloaded {succeeded}/{len(objects)}: {item.key} ({written} bytes)", flush=True)
        except Exception as error:  # keep the batch resumable
            failed += 1
            failures.append({"key": item.key, "error": str(error)})
            print(f"Failed: {item.key}: {error}", file=sys.stderr)

    failure_path = args.root / "_remote_wordbooks_failures.json"
    failure_path.write_text(json.dumps(failures, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(
        "Summary: "
        f"downloaded={succeeded}, skipped={skipped}, conflicts={conflicts}, "
        f"failed={failed}, directories={directories}, downloaded_bytes={downloaded_bytes}"
    )
    print(f"Failure report: {failure_path}")
    return 0 if not failures else 2


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ET.ParseError, RuntimeError, ValueError) as error:
        print(f"Error: {error}", file=sys.stderr)
        raise SystemExit(1)
