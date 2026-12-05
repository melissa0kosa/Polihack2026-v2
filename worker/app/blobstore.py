"""Copy of the worker's files in Supabase Storage (issue #218).

On Render's free plan the disk is wiped on every restart and sleep. With `STORAGE_MIRROR=true`
the store writes each file it saves to the private `worker-files` bucket too (same relative
path), and fetches a file back when it is missing locally. Locally the mirror is off.

Every call is best effort: a storage failure is logged and the worker carries on with its disk.
"""

import logging
from urllib.parse import quote

import httpx

from app.config import settings

log = logging.getLogger(__name__)


class BlobStore:
    def __init__(self, url: str, service_key: str, bucket: str, client: httpx.Client | None = None):
        self.base = url.rstrip("/") + "/storage/v1"
        self.bucket = bucket
        self.client = client or httpx.Client(timeout=30.0)
        self.headers = {"apikey": service_key, "Authorization": f"Bearer {service_key}"}

    def _object(self, key: str) -> str:
        return f"{self.base}/object/{self.bucket}/{quote(key)}"

    def put(self, key: str, data: bytes, content_type: str = "application/json") -> bool:
        try:
            r = self.client.post(
                self._object(key),
                content=data,
                headers={**self.headers, "Content-Type": content_type, "x-upsert": "true"},
            )
        except httpx.HTTPError as exc:
            log.warning("Storage copy of %s failed: %s", key, exc)
            return False
        if r.status_code >= 300:
            log.warning("Storage copy of %s failed: %s %s", key, r.status_code, r.text[:200])
            return False
        return True

    def get(self, key: str) -> bytes | None:
        """The object, or None if it doesn't exist (or storage can't be reached)."""
        try:
            r = self.client.get(self._object(key), headers=self.headers)
        except httpx.HTTPError as exc:
            log.warning("Storage read of %s failed: %s", key, exc)
            return None
        if r.status_code == 200:
            return r.content
        if r.status_code >= 500:
            log.warning("Storage read of %s failed: %s", key, r.status_code)
        return None  # 400/404: not there

    def delete(self, keys: list[str]) -> None:
        if not keys:
            return
        try:
            r = self.client.request(
                "DELETE",
                f"{self.base}/object/{self.bucket}",
                headers={**self.headers, "Content-Type": "application/json"},
                json={"prefixes": keys},
            )
            if r.status_code >= 300:
                log.warning("Storage delete failed: %s %s", r.status_code, r.text[:200])
        except httpx.HTTPError as exc:
            log.warning("Storage delete failed: %s", exc)

    def list(self, prefix: str) -> list[str]:
        """Names directly under `prefix/` (files and folders), up to 1000."""
        try:
            r = self.client.post(
                f"{self.base}/object/list/{self.bucket}",
                headers={**self.headers, "Content-Type": "application/json"},
                json={"prefix": prefix.rstrip("/") + "/", "limit": 1000, "offset": 0},
            )
        except httpx.HTTPError as exc:
            log.warning("Storage list of %s failed: %s", prefix, exc)
            return []
        if r.status_code != 200:
            log.warning("Storage list of %s failed: %s", prefix, r.status_code)
            return []
        return [item["name"] for item in r.json() if item.get("name")]


def blobstore_from_settings() -> BlobStore | None:
    if not settings.storage_mirror:
        return None
    if not (settings.supabase_url and settings.supabase_service_key):
        log.warning("STORAGE_MIRROR is on but Supabase is not configured; mirror off")
        return None
    return BlobStore(settings.supabase_url, settings.supabase_service_key, settings.worker_bucket)
