"""Is a quoted excerpt really in the source? Shared by chat (#72) and notes/quiz checks (#112).

Matching ignores case, accents, punctuation and whitespace, so "Ecuația caracteristică:"
matches "ecuatia caracteristica". Models often trim quotes with "..." or wrap them in
quotation marks; both are ignored. A quote joined from non-adjacent slide lines matches
when each line is there, in order. A quote of fewer than 3 letters never matches.
"""

import re
import unicodedata

_QUOTE_MARKS = "\"'“”„«»‘’…"
_PARTS = re.compile(r"\s*(?:\.\.\.|…|\n)\s*")
# Transcript lines reach the model as "[t=12.0-25.0] text" (generate/source.py); a quote
# copied with its marker is still a real quote.
_TIME_MARKER = re.compile(r"\[t=[\d.]+-[\d.]+\]")


def fold(text: str) -> str:
    text = unicodedata.normalize("NFKD", text.lower())
    text = "".join(ch for ch in text if not unicodedata.combining(ch))
    return " ".join(re.sub(r"[^\w\s]", " ", text).split())


def quote_in(quote: str, text: str) -> bool:
    quote = _TIME_MARKER.sub("\n", quote).strip().strip(_QUOTE_MARKS).removesuffix("...").strip()
    folded = fold(quote)
    if len(folded) < 3:
        return False
    if folded in fold(text):
        return True
    # A quote joined from several slide lines, or with "..." in the middle: every part
    # must be there, in order.
    parts = [fold(p) for p in _PARTS.split(quote)]
    parts = [p for p in parts if len(p) >= 3]
    if len(parts) < 2:
        return False
    haystack, start = fold(text), 0
    for part in parts:
        found = haystack.find(part, start)
        if found < 0:
            return False
        start = found + len(part)
    return True
