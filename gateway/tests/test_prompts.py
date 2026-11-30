from __future__ import annotations

from app.core import prompts


def test_translate_names_the_target_language_and_the_text() -> None:
    messages = prompts.translate_messages("bonjour", target="zh-Hans")
    system, user = messages[0]["content"], messages[1]["content"]
    assert "Simplified Chinese" in system
    assert "Detect the source language" in system
    assert "Output the translation only" in system
    assert user == "bonjour"


def test_translate_honours_explicit_source_and_tone() -> None:
    system = prompts.translate_messages("hi", target="en", source="fr", tone="formal")[0]["content"]
    assert "source language is French" in system
    assert "leaning formal" in system


def test_unknown_language_code_passes_through() -> None:
    assert prompts.lang_name("qu") == "qu"
    assert prompts.lang_name(None) == "Simplified Chinese"


def test_explain_depth_changes_the_budget() -> None:
    brief = prompts.explain_messages("x", lang="zh-Hans", depth="brief")[0]["content"]
    deep = prompts.explain_messages("x", lang="zh-Hans", depth="deep")[0]["content"]
    assert "Two or three sentences" in brief
    assert "Under 150 words" in deep
    assert "Simplified Chinese" in brief


def test_rewrite_intents_differ() -> None:
    grammar = prompts.rewrite_messages("teh", intent="grammar")[0]["content"]
    tone = prompts.rewrite_messages("ok", intent="tone", tone="gentle")[0]["content"]
    assert "proofreader" in grammar
    assert "gentle" in tone


def test_every_prompt_forbids_preamble() -> None:
    assert "No preface" in prompts.translate_messages("a", target="en")[0]["content"]
    assert "No preamble" in prompts.explain_messages("a", lang="en")[0]["content"]
    assert "no commentary" in prompts.rewrite_messages("a")[0]["content"]
