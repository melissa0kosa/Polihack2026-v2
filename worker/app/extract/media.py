"""Audio/video -> small mono speech audio, split into chunks for transcription."""

import csv
import functools
import logging
import re
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path

import imageio_ffmpeg

from app.config import settings
from app.extract.models import ExtractionError, ExtractionErrorCode

log = logging.getLogger(__name__)

FFMPEG_TIMEOUT_SEC = 1800
_DURATION = re.compile(r"Duration:\s*(\d+):(\d{2}):(\d{2}(?:\.\d+)?)")
_PROGRESS = re.compile(r"time=(\d+):(\d{2}):(\d{2}(?:\.\d+)?)")

# Codec preference: Opus is smallest for speech; AAC is always built into ffmpeg.
_CODECS = (
    ("libopus", ".ogg", ["-c:a", "libopus", "-b:a", "24k", "-application", "voip"]),
    ("libmp3lame", ".mp3", ["-c:a", "libmp3lame", "-b:a", "32k"]),
    ("aac", ".m4a", ["-c:a", "aac", "-b:a", "32k"]),
)


@dataclass(frozen=True)
class AudioChunk:
    path: Path
    start_sec: float


@functools.cache
def ffmpeg_exe() -> str:
    """FFMPEG_PATH setting, else ffmpeg on PATH, else the binary bundled with imageio-ffmpeg."""
    if settings.ffmpeg_path:
        return settings.ffmpeg_path
    return shutil.which("ffmpeg") or imageio_ffmpeg.get_ffmpeg_exe()


@functools.cache
def _encoder() -> tuple[str, list[str]]:
    result = _run([ffmpeg_exe(), "-hide_banner", "-encoders"])
    for name, suffix, args in _CODECS:
        if re.search(rf"\s{name}\s", result.stdout):
            return suffix, args
    raise ExtractionError(
        ExtractionErrorCode.TRANSCRIPTION_FAILED, "ffmpeg has no usable audio encoder."
    )


def prepare_audio(source: Path, work_dir: Path, chunk_sec: int) -> tuple[list[AudioChunk], float]:
    """Convert `source` to 16 kHz mono speech audio and split it into chunks.

    Returns the chunks (with their start offsets in the recording) and the duration.
    """
    work_dir.mkdir(parents=True, exist_ok=True)
    suffix, codec_args = _encoder()
    audio = work_dir / f"audio{suffix}"

    result = _run(
        [
            ffmpeg_exe(),
            "-hide_banner",
            "-y",
            "-i",
            str(source),
            "-vn",
            "-ac",
            "1",
            "-ar",
            "16000",
            *codec_args,
            str(audio),
        ],
        check=False,
    )
    if result.returncode != 0 or not audio.exists():
        raise ExtractionError(
            ExtractionErrorCode.EXTRACTION_FAILED,
            "Could not read the audio track. " + _last_line(result.stderr),
        )
    duration = _parse_duration(result.stderr)
    if duration is None or duration <= 0:
        raise ExtractionError(ExtractionErrorCode.EXTRACTION_FAILED, "The recording is empty.")

    if duration <= chunk_sec:
        return [AudioChunk(audio, 0.0)], duration

    chunks = _split(audio, work_dir, suffix, chunk_sec)
    audio.unlink(missing_ok=True)
    return chunks, duration


def _split(audio: Path, work_dir: Path, suffix: str, chunk_sec: int) -> list[AudioChunk]:
    listing = work_dir / "chunks.csv"
    result = _run(
        [
            ffmpeg_exe(),
            "-hide_banner",
            "-y",
            "-i",
            str(audio),
            "-f",
            "segment",
            "-segment_time",
            str(chunk_sec),
            "-segment_list",
            str(listing),
            "-segment_list_type",
            "csv",
            "-c",
            "copy",
            str(work_dir / f"chunk_%03d{suffix}"),
        ],
        check=False,
    )
    if result.returncode != 0 or not listing.exists():
        raise ExtractionError(
            ExtractionErrorCode.EXTRACTION_FAILED,
            "Could not split the recording. " + _last_line(result.stderr),
        )
    with listing.open(newline="") as f:
        rows = [row for row in csv.reader(f) if row]
    listing.unlink(missing_ok=True)
    # Each row: file name, start time, end time (seconds).
    return [AudioChunk(work_dir / name, float(start)) for name, start, _end in rows]


def _parse_duration(ffmpeg_stderr: str) -> float | None:
    """Input duration from ffmpeg's log; falls back to the last progress `time=` when the
    container does not report one (e.g. `Duration: N/A` for some streams)."""
    match = _DURATION.search(ffmpeg_stderr)
    if match is None:
        progress = _PROGRESS.findall(ffmpeg_stderr)
        if not progress:
            return None
        hours, minutes, seconds = progress[-1]
    else:
        hours, minutes, seconds = match.groups()
    return int(hours) * 3600 + int(minutes) * 60 + float(seconds)


def _run(cmd: list[str], check: bool = True) -> subprocess.CompletedProcess[str]:
    try:
        return subprocess.run(
            cmd,
            check=check,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=FFMPEG_TIMEOUT_SEC,
        )
    except (subprocess.SubprocessError, OSError) as exc:
        raise ExtractionError(
            ExtractionErrorCode.EXTRACTION_FAILED, f"ffmpeg failed: {exc}"
        ) from exc


def _last_line(text: str) -> str:
    lines = [line for line in text.strip().splitlines() if line.strip()]
    return lines[-1] if lines else ""
