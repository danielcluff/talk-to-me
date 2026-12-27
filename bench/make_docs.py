#!/usr/bin/env python3
"""Write the fixed benchmark documents used by the engine benchmarks.

The same files are read by the Zig Talk to Me benchmark and the Blood version,
so both sides see identical text. Word counts are exact under split().

    python3 bench/make_docs.py bench/docs
"""
from pathlib import Path
import sys

SENTENCES = [
    "Local speech keeps every word on this Mac and starts as soon as a job arrives.",
    "The queue plays one reply at a time while the next sentence is already being prepared.",
    "A short first chunk lets sound begin quickly even when the document is long.",
    "Markdown headings, lists and links are turned into natural spoken blocks.",
    "Code blocks are skipped and announced instead of being read aloud.",
    "Pauses at the end of a paragraph give the listener time to follow the argument.",
    "A global hotkey can read selected text from almost any application.",
    "When two agents finish together, their replies wait in arrival order.",
    "The pronunciation dictionary replaces awkward words before the voice sees them.",
    "Every finished job stays in history so it can be replayed later.",
    "The model stays warm between jobs and unloads after a quiet period.",
    "A single local queue means one place to pause, skip or stop any reply.",
]

TARGETS = {
    "small": 40,
    "medium": 150,
    "large": 450,
    "xlarge": 1000,
}


def body(target: int) -> str:
    out: list[str] = []
    words = 0
    i = 0
    para_start = True
    while words < target:
        sentence = SENTENCES[i % len(SENTENCES)]
        i += 1
        sw = len(sentence.split())
        if words + sw > target:
            # Trim the sentence to the exact remaining word count.
            sentence = " ".join(sentence.split()[: target - words])
            if not sentence.endswith((".", "!", "?")):
                sentence += "."
            sw = target - words
        if para_start:
            out.append("\n")
            para_start = False
        out.append(sentence + " ")
        words += sw
        # New paragraph and occasional list/heading structure every few sentences.
        if i % 5 == 0:
            para_start = True
        elif i % 7 == 0 and words < target:
            out.append("\n\n- ")
    return "".join(out).strip()


def main() -> None:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else "bench/docs")
    root.mkdir(parents=True, exist_ok=True)
    for name, target in TARGETS.items():
        # One heading and one short list exercise the Markdown path without
        # changing the requested word target.
        text = f"# {name.title()} document\n\n" + body(target) + "\n"
        (root / f"{name}.md").write_text(text, encoding="utf-8")
        print(f"{name}.md: {len(text.split())} words, {len(text)} chars")


if __name__ == "__main__":
    main()
