"""Response cache: identical requests are generated once (deduplication).

The key hashes everything that determines the output: provider, model, effort, the full
prompt (images by content hash) and the output schema. Lecture and course ids are not in
the prompt, so the same lecture file processed for many students hits the same entry.
"""

import hashlib
import json
import logging
import os
import tempfile
from pathlib import Path

from app.llm.types import Image, LLMRequest, Text

log = logging.getLogger(__name__)

# Bump when prompts or post-processing change in a way that should invalidate old results.
PIPELINE_VERSION = 1


def request_key(request: LLMRequest, provider: str, model: str) -> str:
    content = [
        {"text": b.text} if isinstance(b, Text) else {"image": hashlib.sha256(b.data).hexdigest()}
        for b in request.content
        if isinstance(b, Text | Image)
    ]
    payload = {
        "v": PIPELINE_VERSION,
        "provider": provider,
        "model": model,
        "task": request.task.value,
        "effort": request.effort,
        "schema": request.output.model_json_schema(),
        "content": content,
    }
    raw = json.dumps(payload, sort_keys=True, ensure_ascii=False).encode("utf-8")
    return hashlib.sha256(raw).hexdigest()


class ResponseCache:
    """One JSON file per key under `root`. Safe for concurrent writers (atomic rename)."""

    def __init__(self, root: Path):
        self.root = root

    def get(self, key: str) -> dict | None:
        path = self._path(key)
        try:
            return json.loads(path.read_text(encoding="utf-8"))
        except FileNotFoundError:
            return None
        except (OSError, ValueError):
            log.warning("Ignoring unreadable cache entry %s", path.name)
            return None

    def put(self, key: str, value: dict) -> None:
        path = self._path(key)
        path.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=path.parent, suffix=".tmp")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(value, f, ensure_ascii=False)
            os.replace(tmp, path)
        except OSError:
            Path(tmp).unlink(missing_ok=True)
            log.warning("Could not write cache entry %s", path.name)

    def _path(self, key: str) -> Path:
        return self.root / key[:2] / f"{key}.json"


class NullCache:
    def get(self, key: str) -> dict | None:
        return None

    def put(self, key: str, value: dict) -> None:
        pass
