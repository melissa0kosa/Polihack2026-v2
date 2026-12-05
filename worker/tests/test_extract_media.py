import json
from pathlib import Path

import httpx
import pytest

from app.config import settings
from app.extract import ExtractionError, ExtractionErrorCode, SourceKind, extract_file
from app.extract.media import AudioChunk, _parse_duration, prepare_audio
from app.extract.transcribe import Transcriber, language_code
from tests.conftest import make_wav


@pytest.fixture(autouse=True)
def transcription_settings(monkeypatch):
    monkeypatch.setattr(settings, "transcription_api_key", "test-key")
    monkeypatch.setattr(settings, "transcription_api_url", "https://stt.example/v1")
    monkeypatch.setattr(settings, "transcription_model", "whisper-1")


def fake_transcriber(responses: list[httpx.Response], calls: list[httpx.Request]) -> Transcriber:
    queue = list(responses)

    def handler(request: httpx.Request) -> httpx.Response:
        calls.append(request)
        return queue.pop(0)

    return Transcriber(
        client=httpx.Client(transport=httpx.MockTransport(handler)), sleep=lambda _s: None
    )


def ok(segments: list[dict], language: str = "romanian") -> httpx.Response:
    return httpx.Response(200, json={"language": language, "duration": 3.0, "segments": segments})


# --- ffmpeg -----------------------------------------------------------------------------


def test_prepare_audio_single_chunk(tmp_path: Path):
    wav = make_wav(tmp_path / "talk.wav", 3)
    chunks, duration = prepare_audio(wav, tmp_path / "audio", chunk_sec=60)
    assert len(chunks) == 1 and chunks[0].start_sec == 0
    assert chunks[0].path.exists() and chunks[0].path.stat().st_size > 0
    assert duration == pytest.approx(3, abs=0.2)


def test_prepare_audio_splits_long_recordings(tmp_path: Path):
    wav = make_wav(tmp_path / "talk.wav", 7)
    chunks, duration = prepare_audio(wav, tmp_path / "audio", chunk_sec=2)
    assert len(chunks) >= 3
    starts = [c.start_sec for c in chunks]
    assert starts[0] == 0 and starts == sorted(starts)
    assert all(c.path.exists() for c in chunks)
    assert duration == pytest.approx(7, abs=0.2)


def test_prepare_audio_rejects_non_audio(tmp_path: Path):
    bad = tmp_path / "bad.mp4"
    bad.write_bytes(b"not a video")
    with pytest.raises(ExtractionError) as err:
        prepare_audio(bad, tmp_path / "audio", chunk_sec=60)
    assert err.value.code == ExtractionErrorCode.EXTRACTION_FAILED


def test_parse_duration():
    assert _parse_duration("  Duration: 01:02:03.50, start: 0") == pytest.approx(3723.5)
    assert _parse_duration("no duration here") is None
    log = "Duration: N/A, bitrate: N/A\nsize= 1kB time=00:00:01.00\nsize= 9kB time=00:01:30.25"
    assert _parse_duration(log) == pytest.approx(90.25)


# --- transcription client ---------------------------------------------------------------


def test_transcriber_offsets_chunks_and_detects_language(tmp_path: Path):
    a, b = tmp_path / "a.ogg", tmp_path / "b.ogg"
    a.write_bytes(b"a")
    b.write_bytes(b"b")
    calls: list[httpx.Request] = []
    transcriber = fake_transcriber(
        [
            ok(
                [
                    {"start": 0.0, "end": 2.5, "text": " Bun venit "},
                    {"start": 2.5, "end": 3, "text": " "},
                ]
            ),
            ok([{"start": 1.0, "end": 4.0, "text": "Heap-ul"}]),
        ],
        calls,
    )

    segments, language = transcriber.transcribe(
        [AudioChunk(a, 0), AudioChunk(b, 1200)], language="ro"
    )

    assert [(s.start_sec, s.end_sec, s.text) for s in segments] == [
        (0.0, 2.5, "Bun venit"),
        (1201.0, 1204.0, "Heap-ul"),
    ]
    assert language == "ro"
    assert str(calls[0].url) == "https://stt.example/v1/audio/transcriptions"
    assert calls[0].headers["authorization"] == "Bearer test-key"
    body = calls[0].content.decode(errors="replace")
    assert 'name="response_format"' in body and "verbose_json" in body
    assert 'name="language"' in body


def test_transcriber_auto_language_is_not_sent(tmp_path: Path):
    a = tmp_path / "a.ogg"
    a.write_bytes(b"a")
    calls: list[httpx.Request] = []
    fake_transcriber([ok([{"start": 0, "end": 1, "text": "hi"}])], calls).transcribe(
        [AudioChunk(a, 0)], language="auto"
    )
    assert 'name="language"' not in calls[0].content.decode(errors="replace")


def test_transcriber_retries_then_succeeds(tmp_path: Path):
    a = tmp_path / "a.ogg"
    a.write_bytes(b"a")
    calls: list[httpx.Request] = []
    transcriber = fake_transcriber(
        [httpx.Response(503), httpx.Response(429), ok([{"start": 0, "end": 1, "text": "hi"}])],
        calls,
    )
    segments, _ = transcriber.transcribe([AudioChunk(a, 0)])
    assert len(calls) == 3 and segments[0].text == "hi"


def test_transcriber_does_not_retry_client_errors(tmp_path: Path):
    a = tmp_path / "a.ogg"
    a.write_bytes(b"a")
    calls: list[httpx.Request] = []
    transcriber = fake_transcriber([httpx.Response(401, text="bad key")], calls)
    with pytest.raises(ExtractionError) as err:
        transcriber.transcribe([AudioChunk(a, 0)])
    assert err.value.code == ExtractionErrorCode.TRANSCRIPTION_FAILED
    assert "401" in err.value.message and len(calls) == 1


def test_transcriber_gives_up_after_max_attempts(tmp_path: Path):
    a = tmp_path / "a.ogg"
    a.write_bytes(b"a")
    calls: list[httpx.Request] = []
    transcriber = fake_transcriber([httpx.Response(500)] * 3, calls)
    with pytest.raises(ExtractionError):
        transcriber.transcribe([AudioChunk(a, 0)])
    assert len(calls) == 3


def test_transcriber_text_without_segments(tmp_path: Path):
    a = tmp_path / "a.ogg"
    a.write_bytes(b"a")
    response = httpx.Response(200, content=json.dumps({"text": "Only text", "duration": 4}))
    segments, language = fake_transcriber([response], []).transcribe([AudioChunk(a, 30)])
    assert [(s.start_sec, s.end_sec, s.text) for s in segments] == [(30, 34, "Only text")]
    assert language is None


def test_transcriber_requires_api_key(monkeypatch, tmp_path: Path):
    monkeypatch.setattr(settings, "transcription_api_key", "")
    with pytest.raises(ExtractionError) as err:
        Transcriber().transcribe([AudioChunk(tmp_path / "a.ogg", 0)])
    assert err.value.code == ExtractionErrorCode.TRANSCRIPTION_FAILED


def test_language_code():
    assert language_code("Romanian") == "ro"
    assert language_code("hi") == "hi"
    assert language_code("klingon") is None
    assert language_code(None) is None


# --- full pipeline ----------------------------------------------------------------------


def test_extract_recording_end_to_end(tmp_path: Path, work_dir: Path):
    wav = make_wav(tmp_path / "talk.wav", 3)
    calls: list[httpx.Request] = []
    transcriber = fake_transcriber([ok([{"start": 0.2, "end": 2.8, "text": "Bun venit"}])], calls)

    result = extract_file(wav, "audio/wav", work_dir, delete_source=True, transcriber=transcriber)

    assert result.kind == SourceKind.RECORDING
    assert result.segments[0].text == "Bun venit"
    assert result.source_language == "ro"
    assert result.duration_sec == pytest.approx(3, abs=0.2)
    assert result.slide_count is None and result.estimated_minutes == 15
    assert not wav.exists(), "uploaded media must be deleted"
    assert not (work_dir / "audio").exists(), "temporary audio must be deleted"
    assert len(calls) == 1


def test_extract_recording_without_speech_fails(tmp_path: Path, work_dir: Path):
    wav = make_wav(tmp_path / "silence.wav", 2, silent=True)
    transcriber = fake_transcriber([ok([])], [])
    with pytest.raises(ExtractionError) as err:
        extract_file(wav, "audio/wav", work_dir, transcriber=transcriber)
    assert err.value.code == ExtractionErrorCode.EXTRACTION_FAILED
    assert not (work_dir / "audio").exists()


def test_transcription_failure_still_cleans_up(tmp_path: Path, work_dir: Path):
    wav = make_wav(tmp_path / "talk.wav", 2)
    transcriber = fake_transcriber([httpx.Response(400)], [])
    with pytest.raises(ExtractionError) as err:
        extract_file(wav, "audio/wav", work_dir, delete_source=True, transcriber=transcriber)
    assert err.value.code == ExtractionErrorCode.TRANSCRIPTION_FAILED
    assert not wav.exists() and not (work_dir / "audio").exists()
