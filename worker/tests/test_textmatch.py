import pytest

from app.textmatch import fold, quote_in

SLIDE = (
    "Ecuația caracteristică: det(A − λI) = 0\n"
    "Pentru 2×2: λ² − tr(A)·λ + det(A) = 0\n"
    "λ < 0: își schimbă sensul"
)


def test_fold_ignores_case_accents_and_punctuation():
    assert fold("Ecuația  Caracteristică:") == "ecuatia caracteristica"


@pytest.mark.parametrize(
    "quote",
    [
        "ecuatia caracteristica",  # no accents
        '"Ecuația caracteristică: det(A − λI) = 0"',  # quotation marks and symbols
        "Ecuația caracteristică...",  # trailing ellipsis
        "Ecuația caracteristică ... își schimbă sensul",  # ellipsis in the middle
        "Ecuația caracteristică: det(A − λI) = 0\nλ < 0: își schimbă sensul",  # skipped line
        "λ² − tr(A)·λ",  # superscripts fold to digits on both sides
    ],
)
def test_quotes_that_are_in_the_source(quote):
    assert quote_in(quote, SLIDE)


@pytest.mark.parametrize(
    "quote",
    [
        "",
        "a.",  # too short to mean anything
        "valori proprii complexe",  # not there
        "își schimbă sensul ... Ecuația caracteristică",  # parts in the wrong order
        "Ecuația caracteristică\nvalori proprii complexe",  # one line invented
    ],
)
def test_quotes_that_are_not(quote):
    assert not quote_in(quote, SLIDE)


def test_transcript_time_markers_in_a_quote_are_ignored():
    text = "Un heap este un arbore complet. Inserarea costa O(log n)."
    assert quote_in("[t=10.0-25.0] Un heap este un arbore complet.", text)
    assert quote_in("arbore complet. [t=25.0-60.0] Inserarea costa", text)
