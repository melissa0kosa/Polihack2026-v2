from pathlib import Path
from types import SimpleNamespace
from uuid import uuid4

import anthropic
import httpx2
import pytest

from app.config import settings
from app.extract import ExtractedSlide, ExtractionResult, SourceKind, TranscriptSegment
from app.generate.claude import FALLBACK_BETA, GenerationError
from app.generate.notes import (
    BulletCheck,
    DraftBullet,
    DraftCitation,
    DraftConcept,
    DraftExamTopic,
    DraftGlossaryEntry,
    DraftNotes,
    DraftSection,
    VerificationResult,
    generate_notes,
)
from app.generate.source import MAX_IMAGES, source_blocks
from app.models import Note

LECTURE = uuid4()


class FakeClaude:
    """Stands in for anthropic.Anthropic: returns queued responses from beta.messages.parse."""

    def __init__(self, *responses):
        self.responses = list(responses)
        self.calls: list[dict] = []
        self.beta = SimpleNamespace(messages=SimpleNamespace(parse=self._parse))

    def _parse(self, **kwargs):
        self.calls.append(kwargs)
        item = self.responses.pop(0)
        if isinstance(item, Exception):
            raise item
        return item


def reply(parsed, stop_reason="end_turn", model="claude-opus-5-5"):
    return SimpleNamespace(
        parsed_output=parsed,
        stop_reason=stop_reason,
        stop_details=SimpleNamespace(category="cyber") if stop_reason == "refusal" else None,
        model=model,
        usage=SimpleNamespace(input_tokens=10, output_tokens=5, cache_read_input_tokens=0),
        _request_id="req_test",
    )


def cite(slide=None, start=None, end=None, quote=None):
    return DraftCitation(slide=slide, start_sec=start, end_sec=end, quote=quote)


def slides(n=3) -> ExtractionResult:
    return ExtractionResult(
        kind=SourceKind.SLIDES,
        slides=[ExtractedSlide(slide=i, text=f"Slide {i} text " * 10) for i in range(1, n + 1)],
    )


def transcript() -> ExtractionResult:
    return ExtractionResult(
        kind=SourceKind.RECORDING,
        duration_sec=60,
        segments=[
            TranscriptSegment(start_sec=0, end_sec=10, text="Astazi vorbim despre heap-uri."),
            TranscriptSegment(start_sec=10, end_sec=25, text="Un heap este un arbore complet."),
            TranscriptSegment(start_sec=25, end_sec=60, text="Inserarea costa O(log n)."),
        ],
    )


def draft(**overrides) -> DraftNotes:
    data = dict(
        suggested_title=" Heaps ",
        summary="Heaps and priority queues.",
        summary_citations=[cite(slide=1)],
        sections=[
            DraftSection(
                heading="What is a heap",
                bullets=[
                    DraftBullet(text="A heap is a complete tree.", citations=[cite(slide=2)]),
                    DraftBullet(
                        text="Root is the minimum.", citations=[cite(slide=3, quote="min")]
                    ),
                ],
            )
        ],
        key_concepts=[
            DraftConcept(term="Heap", explanation="A tree.", example="", citations=[cite(slide=2)])
        ],
        glossary=[
            DraftGlossaryEntry(
                term="Heap", definition="A tree.", original_term="Heap", citations=[cite(slide=2)]
            )
        ],
        exam_topics=[DraftExamTopic(topic="Insert", why="Said so.", citations=[cite(slide=3)])],
    )
    data.update(overrides)
    return DraftNotes(**data)


def all_verified(*ids):
    return VerificationResult(checks=[BulletCheck(id=i, supported=True) for i in ids])


# --- happy paths ---------------------------------------------------------------------------


def test_slide_notes_end_to_end():
    claude = FakeClaude(reply(draft()), reply(all_verified("s1b1", "s1b2")))

    result = generate_notes(slides(), LECTURE, "en", client=claude)

    note = result.note
    Note.model_validate(note.model_dump())  # contract shape
    assert result.suggested_title == "Heaps"
    assert note.lecture_id == LECTURE and note.language == "en"
    assert [b.id for b in note.content.sections[0].bullets] == ["s1b1", "s1b2"]
    assert note.content.sections[0].bullets[1].citations[0].quote == "min"
    assert note.content.key_concepts[0].id == "k1"
    assert note.content.key_concepts[0].example is None  # empty string normalised
    assert note.content.glossary[0].original_term is None  # same as term
    assert note.content.exam_topics[0].id == "e1"
    assert note.verified is True
    assert note.model == "claude-opus-5-5"
    assert len(claude.calls) == 2


def test_request_uses_settings_fallback_and_structured_output(monkeypatch):
    monkeypatch.setattr(settings, "notes_model", "claude-opus-5-5")
    monkeypatch.setattr(settings, "notes_effort", "medium")
    claude = FakeClaude(reply(draft()), reply(all_verified("s1b1", "s1b2")))

    generate_notes(slides(), LECTURE, "ro", client=claude)

    call = claude.calls[0]
    assert call["model"] == "claude-opus-5-5"
    assert call["output_format"] is DraftNotes
    assert call["output_config"] == {"effort": "medium"}
    assert call["betas"] == [FALLBACK_BETA] and call["fallbacks"] == "default"
    task = call["messages"][0]["content"][-1]["text"]
    assert 'BCP-47 code "ro"' in task and "slide deck with 3 slides" in task
    # verification reuses the same source blocks (prompt cache) with low effort
    verify = claude.calls[1]
    assert verify["messages"][0]["content"][:-1] == call["messages"][0]["content"][:-1]
    assert verify["output_config"] == {"effort": "low"}
    assert verify["output_format"] is VerificationResult


def test_served_by_fallback_model_is_recorded():
    claude = FakeClaude(reply(draft(), model="claude-opus-4-8"), reply(all_verified()))
    assert generate_notes(slides(), LECTURE, "en", client=claude).note.model == "claude-opus-4-8"


def test_transcript_citations_snap_to_segments():
    notes = draft(
        summary_citations=[],
        sections=[
            DraftSection(
                heading="Heaps",
                bullets=[
                    # inside a segment, end past the recording -> clamped
                    DraftBullet(text="A heap is complete.", citations=[cite(start=12, end=999)]),
                    # 3 s after a segment ends -> nearest segment; slide is ignored
                    DraftBullet(text="Insert is log n.", citations=[cite(slide=4, start=62)]),
                ],
            )
        ],
    )
    claude = FakeClaude(reply(notes), reply(all_verified("s1b1", "s1b2")))

    content = generate_notes(transcript(), LECTURE, "en", client=claude).note.content

    first, second = (b.citations[0] for b in content.sections[0].bullets)
    assert (first.start_sec, first.end_sec, first.slide) == (10, 60, None)
    assert (second.start_sec, second.end_sec, second.slide) == (25, 60, None)
    # summary had no valid citation -> falls back to the start of the lecture
    assert (content.summary.citations[0].start_sec, content.summary.citations[0].end_sec) == (0, 10)


# --- citation checks -----------------------------------------------------------------------


def test_items_without_valid_citations_are_dropped_and_ids_renumbered():
    notes = draft(
        sections=[
            DraftSection(
                heading="Gone", bullets=[DraftBullet(text="x", citations=[cite(slide=9)])]
            ),
            DraftSection(
                heading="Kept",
                bullets=[
                    DraftBullet(text="no cite", citations=[]),
                    DraftBullet(text="ok", citations=[cite(slide=0), cite(slide=1)]),
                ],
            ),
        ],
        key_concepts=[DraftConcept(term="t", explanation="e", example=None, citations=[])],
    )
    claude = FakeClaude(reply(notes), reply(all_verified("s1b1")))

    result = generate_notes(slides(), LECTURE, "en", client=claude)

    sections = result.note.content.sections
    assert [(s.id, s.heading) for s in sections] == [("s1", "Kept")]
    assert [(b.id, b.text) for b in sections[0].bullets] == [("s1b1", "ok")]
    assert [c.slide for c in sections[0].bullets[0].citations] == [1]
    assert result.note.content.key_concepts == []
    assert result.dropped_items == 3  # section bullet, uncited bullet, concept


def test_no_traceable_notes_is_an_error():
    notes = draft(
        sections=[DraftSection(heading="x", bullets=[DraftBullet(text="y", citations=[])])]
    )
    with pytest.raises(GenerationError):
        generate_notes(slides(), LECTURE, "en", client=FakeClaude(reply(notes)))


def test_long_quotes_are_truncated_to_contract_limit():
    notes = draft(
        sections=[
            DraftSection(
                heading="h",
                bullets=[DraftBullet(text="b", citations=[cite(slide=1, quote="q" * 500)])],
            )
        ]
    )
    claude = FakeClaude(reply(notes), reply(all_verified("s1b1")))
    bullet = (
        generate_notes(slides(), LECTURE, "en", client=claude).note.content.sections[0].bullets[0]
    )
    assert len(bullet.citations[0].quote) == 200


# --- verification --------------------------------------------------------------------------


def test_unsupported_bullet_makes_note_unverified():
    checks = VerificationResult(
        checks=[BulletCheck(id="s1b1", supported=True), BulletCheck(id="s1b2", supported=False)]
    )
    claude = FakeClaude(reply(draft()), reply(checks))
    note = generate_notes(slides(), LECTURE, "en", client=claude).note
    assert [b.verified for b in note.content.sections[0].bullets] == [True, False]
    assert note.verified is False


def test_verification_failure_is_not_fatal():
    claude = FakeClaude(reply(draft()), reply(None, stop_reason="max_tokens"))
    note = generate_notes(slides(), LECTURE, "en", client=claude).note
    assert note.verified is False and note.content.sections


def test_verification_can_be_disabled(monkeypatch):
    monkeypatch.setattr(settings, "verify_notes", False)
    claude = FakeClaude(reply(draft()))
    note = generate_notes(slides(), LECTURE, "en", client=claude).note
    assert len(claude.calls) == 1 and note.verified is False


# --- failures ------------------------------------------------------------------------------


@pytest.mark.parametrize(
    ("response", "message"),
    [
        (reply(None, stop_reason="refusal"), "declined"),
        (reply(None, stop_reason="max_tokens"), "too long"),
        (reply(None), "expected format"),
    ],
)
def test_bad_responses_raise_generation_error(response, message):
    with pytest.raises(GenerationError) as err:
        generate_notes(slides(), LECTURE, "en", client=FakeClaude(response))
    assert message in err.value.message and err.value.code == "generation_failed"


def test_connection_error_is_mapped():
    error = anthropic.APIConnectionError(
        request=httpx2.Request("POST", "https://api.anthropic.com")
    )
    with pytest.raises(GenerationError) as err:
        generate_notes(slides(), LECTURE, "en", client=FakeClaude(error))
    assert "reach" in err.value.message


def test_status_error_is_mapped():
    request = httpx2.Request("POST", "https://api.anthropic.com")
    error = anthropic.InternalServerError(
        "boom", response=httpx2.Response(500, request=request), body=None
    )
    with pytest.raises(GenerationError) as err:
        generate_notes(slides(), LECTURE, "en", client=FakeClaude(error))
    assert "500" in err.value.message


# --- source blocks -------------------------------------------------------------------------


def test_source_blocks_attach_images_for_low_text_slides(tmp_path: Path):
    image = tmp_path / "1.png"
    image.write_bytes(b"\x89PNG fake")
    extraction = ExtractionResult(
        kind=SourceKind.SLIDES,
        slides=[
            ExtractedSlide(slide=1, text="", image_path=image),
            ExtractedSlide(
                slide=2, text="long text " * 20, speaker_notes="say this", image_path=image
            ),
        ],
    )
    blocks = source_blocks(extraction)

    types = [b["type"] for b in blocks]
    assert types.count("image") == 1  # only the low-text slide
    texts = "\n".join(b["text"] for b in blocks if b["type"] == "text")
    assert '<slide n="1">' in texts and "(no text on this slide)" in texts
    assert "<speaker_notes>\nsay this\n</speaker_notes>" in texts
    assert blocks[-1]["cache_control"] == {"type": "ephemeral"}
    assert sum("cache_control" in b for b in blocks) == 1


def test_source_blocks_cap_images(tmp_path: Path):
    image = tmp_path / "s.png"
    image.write_bytes(b"\x89PNG fake")
    extraction = ExtractionResult(
        kind=SourceKind.SLIDES,
        slides=[ExtractedSlide(slide=i, text="", image_path=image) for i in range(1, 40)],
    )
    assert [b["type"] for b in source_blocks(extraction)].count("image") == MAX_IMAGES


def test_transcript_source_has_time_markers():
    (block,) = source_blocks(transcript())
    assert "[t=10.0-25.0] Un heap este un arbore complet." in block["text"]
