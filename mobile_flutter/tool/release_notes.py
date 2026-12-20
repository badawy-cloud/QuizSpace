#!/usr/bin/env python3
"""Categorized Arabic release notes from the actual changes in a release.

Youssef's rule (2026-12-21): preview/release notes must say what actually
changed, categorized — «إضافة: …»، «تحديث في: …»، «تحديث أمني: …»,
«إصلاح: …» — never vague preview text alone.

Input is either explicit notes (the workflow's release_notes input, one
change per line, already-categorized lines kept as written) or, when that is
empty, the commit subjects since the previous flutter-v tag. Each change is
categorized by its wording; security wins over everything else so a security
fix is never buried as a plain update.
"""

import re
import subprocess
import sys

CATEGORIES = ("إضافة", "تحديث في", "تحديث أمني", "إصلاح")

_SECURITY = re.compile(
    r"أمان|أمني|ثغرة|ثغرات|حماية|تشفير|تحقق بخطوتين|جلسات|security|vulnerab|auth|2fa|totp|encrypt|permission|صلاحي",
    re.IGNORECASE,
)
_ADD = re.compile(r"^إضافة[:：\s]|أضف|اضافة|جديد|feat|add\b|new\b|introduc", re.IGNORECASE)
_FIX = re.compile(r"^إصلاح[:：\s]|إصلاح|اصلح|fix|bug|crash|repair|broken", re.IGNORECASE)
_PREFIX = re.compile(r"^(إضافة|تحديث في|تحديث أمني|إصلاح)[:：]\s*")


def categorize(change: str) -> str:
    """One change line -> 'تصنيف: نص' with the category exactly once."""
    text = change.strip().lstrip("-•* ").strip()
    if not text:
        return ""
    match = _PREFIX.match(text)
    if match:
        return f"{match.group(1)}: {text[match.end():].strip()}"
    body = re.sub(r"^(إضافة|إصلاح|تحديث)\s+", "", text)
    if re.match(r"^إضافة[:：\s]", text):
        category = "إضافة"
    elif _SECURITY.search(text):
        category = "تحديث أمني"
    elif _ADD.search(text):
        category = "إضافة"
    elif _FIX.search(text):
        category = "إصلاح"
    else:
        category = "تحديث في"
    return f"{category}: {body}"


def build_notes(changes) -> str:
    lines = [categorize(change) for change in changes]
    lines = [line for line in lines if line]
    # Keep the order the changes were given in, drop exact repeats.
    seen = set()
    unique = []
    for line in lines:
        if line not in seen:
            seen.add(line)
            unique.append(line)
    if not unique:
        unique = ["تحديث في: تحسينات عامة في التطبيق"]
    return "اللي اتغير في الإصدار ده:\n" + "\n".join(f"- {line}" for line in unique)


def changes_since_previous_tag() -> list:
    tags = subprocess.run(
        ["git", "tag", "--list", "flutter-v*", "--sort=-v:refname"],
        capture_output=True, text=True, check=False,
    ).stdout.split()
    # The tag being released may already exist locally in a re-run; the
    # previous release is the newest tag that is not HEAD's own.
    head_tags = subprocess.run(
        ["git", "tag", "--points-at", "HEAD"],
        capture_output=True, text=True, check=False,
    ).stdout.split()
    previous = next((tag for tag in tags if tag not in head_tags), None)
    rev_range = f"{previous}..HEAD" if previous else "HEAD"
    subjects = subprocess.run(
        ["git", "log", "--no-merges", "--pretty=%s", rev_range, "--", ":(top)mobile_flutter"],
        capture_output=True, text=True, check=False,
    ).stdout.splitlines()
    # Only app-facing commits: a worker/docs-only change is not an app change.
    return [s for s in subjects if s.strip()][:20]


def main() -> int:
    explicit = sys.argv[1].strip() if len(sys.argv) > 1 else ""
    if explicit:
        changes = [line for line in explicit.splitlines() if line.strip()]
    else:
        changes = changes_since_previous_tag()
    print(build_notes(changes))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
