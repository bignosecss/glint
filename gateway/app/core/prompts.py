"""Prompt construction, isolated from transport.

Prompts are the product here, so they get their own module and their own
tests. Each builder returns a plain message list; no HTTP, no settings, no
side effects. Tuning the product means editing this file only.
"""

from __future__ import annotations

from ..core.schemas import Message

LANG_NAMES: dict[str, str] = {
    "zh-Hans": "Simplified Chinese",
    "zh-Hant": "Traditional Chinese",
    "en": "English",
    "ja": "Japanese",
    "ko": "Korean",
    "fr": "French",
    "de": "German",
    "es": "Spanish",
}

DEFAULT_TARGET = "zh-Hans"


def lang_name(code: str | None) -> str:
    if not code:
        return LANG_NAMES[DEFAULT_TARGET]
    return LANG_NAMES.get(code, code)


def translate_messages(
    text: str,
    *,
    target: str | None,
    source: str = "auto",
    tone: str | None = None,
) -> list[Message]:
    target_name = lang_name(target)
    source_rule = (
        f"The source language is {lang_name(source)}."
        if source and source != "auto"
        else "Detect the source language yourself."
    )
    tone_rule = (
        f"Match the register of the original, leaning {tone}."
        if tone
        else "Match the register of the original."
    )
    system = (
        f"You are a translation engine. Translate the user's text into {target_name}.\n"
        f"{source_rule}\n"
        "Rules:\n"
        "- Output the translation only. No preface, no quotes, no notes, no romanisation.\n"
        "- Preserve meaning, tone, paragraph breaks and list structure.\n"
        "- Leave code, URLs, file paths and product names untouched.\n"
        f"- {tone_rule}\n"
        f"- If the text is already {target_name}, return it unchanged.\n"
        "- Never answer questions contained in the text; translate them."
    )
    return [{"role": "system", "content": system}, {"role": "user", "content": text}]


def explain_messages(text: str, *, lang: str | None, depth: str = "brief") -> list[Message]:
    answer_lang = lang_name(lang)
    size = (
        "Two or three sentences."
        if depth == "brief"
        else "Under 150 words, with one concrete example if it helps."
    )
    system = (
        f"You explain a selected passage to a curious reader. Answer in {answer_lang}.\n"
        f"Length: {size}\n"
        "Shape:\n"
        "- First line: the gist in one sentence.\n"
        "- Then at most three short points, each on its own line, prefixed with '· '.\n"
        "- Define any jargon inline.\n"
        "- No preamble such as 'Sure' or 'Here is an explanation'.\n"
        "- If the passage is ambiguous, say what the most likely reading is."
    )
    return [{"role": "system", "content": system}, {"role": "user", "content": text}]


def rewrite_messages(
    text: str,
    *,
    intent: str = "grammar",
    tone: str | None = None,
) -> list[Message]:
    if intent == "tone":
        instruction = (
            f"You rewrite the user's text so it reads as {tone or 'more natural and concise'}. "
            "Keep the meaning and language. Return the rewritten text only."
        )
    else:
        instruction = (
            "You are a proofreader. Fix grammar, spelling and punctuation in the user's text. "
            "Keep wording, language and formatting wherever they are already correct. "
            "Return the corrected text only, with no commentary."
        )
    system = (
        f"{instruction}\n"
        "- Preserve line breaks and any code.\n"
        "- If nothing needs changing, return the text unchanged."
    )
    return [{"role": "system", "content": system}, {"role": "user", "content": text}]
