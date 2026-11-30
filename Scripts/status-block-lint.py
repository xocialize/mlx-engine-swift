#!/usr/bin/env python3
"""Assert the README status block against source and git.

The status block is the first thing a consumer reads, and it goes stale whenever ANY session
lands a capability, a registry row, or a tag — the numbers live in the prose, the truth lives in
the code, and nothing connects them. This is that connection.

Four assertions, all derived rather than remembered:

  1. the capability count matches `Capability`'s cases
  2. the contract version matches `ContractVersion.current`
  3. the quoted tag is the newest tag reachable from HEAD
  4. the published / tracked package counts match a count of docs/model-registry.md

(3) is the one that pays for the script: a status block quoting a tag that is not the newest
reachable is either a release whose docs were never refreshed, or a version bump that never got
tagged. Both have happened; the second was caught a day later by a consuming app rather than at
the commit that introduced it.

(4) was left unchecked until 2026-11-29, on the reasoning that the registry carries in-flight rows
from other sessions. Unchecked, the two numbers were bumped by hand and came apart (AB-T-0723):
"tracked" began as the number of table ROWS (it equals the row count at every commit through
2026-10-07), "published" was recounted by distinct package name on 2026-11-13 while "tracked" was
only incremented, and from then on both went up by one per new package, so the README said 92
tracked where the tables held 88 names in 102 rows. The count below is defined so that an
unfinished row is counted rather than wrong: a WIP or research row is a tracked package by
definition, and it becomes a published one when its Avail cell turns to the check mark.

  tracked   = distinct package names in the capability tables (every table whose header starts
              with `Capability`; the Shared foundation table is not one). A package with several
              rows, or rows in two sections, counts once. A row whose Package cell starts with
              "(" is a placeholder for a package that has no name yet and is not counted.
  published = the tracked names with at least one row whose Avail cell starts with the check
              mark, less any name with a row marked DROPPED in its Home cell (a dropped package
              keeps its row and its tag as history, and is not served).

A session that adds a row for a NEW package name must therefore bump the README in the same
change. The failure message gives the numbers to write.

This is a docs gate, not a runtime gate — nothing misbehaves at runtime if the prose drifts. It
runs on a plain checkout with no Swift toolchain, so it stays cheap enough to be worth keeping.

FAILS CLOSED. Every parse step raises if it cannot find what it expects: a lint that silently
finds nothing and reports success is worse than no lint, because it also removes the suspicion
that would have prompted a manual check.
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
README = ROOT / "README.md"
CAPABILITY = ROOT / "Sources/MLXToolKit/Capability.swift"
CONTRACT = ROOT / "Sources/MLXToolKit/ContractVersion.swift"
RELEASE = ROOT / "Sources/MLXToolKit/EngineRelease.swift"
REGISTRY = ROOT / "docs/model-registry.md"


class LintError(Exception):
    """A drift, or a parse that failed — both are failures, neither is a pass."""


def strip_comments(swift: str) -> str:
    swift = re.sub(r"/\*.*?\*/", "", swift, flags=re.S)
    return re.sub(r"//[^\n]*", "", swift)


def enum_body(swift: str, decl: str) -> str:
    """The brace-matched body of `decl`, so sibling enums in the same file are not counted."""
    start = swift.find(decl)
    if start == -1:
        raise LintError(f"could not find `{decl}` — did the declaration move or get renamed?")
    open_brace = swift.find("{", start)
    if open_brace == -1:
        raise LintError(f"found `{decl}` but no opening brace after it")
    depth = 0
    for i in range(open_brace, len(swift)):
        if swift[i] == "{":
            depth += 1
        elif swift[i] == "}":
            depth -= 1
            if depth == 0:
                return swift[open_brace + 1 : i]
    raise LintError(f"unbalanced braces while reading `{decl}`")


def capability_count() -> int:
    body = enum_body(strip_comments(CAPABILITY.read_text()), "public enum Capability")
    # `case a, b` is legal and would otherwise count as one.
    names = [n.strip() for line in re.findall(r"^\s*case\s+(.+)$", body, flags=re.M)
             for n in line.split(",") if n.strip()]
    if not names:
        raise LintError("parsed the Capability enum but found no cases — the parser is wrong, "
                        "not the enum")
    return len(names)


def contract_version() -> str:
    text = CONTRACT.read_text()
    m = re.search(
        r"static\s+let\s+current\s*=\s*SemanticVersion\(\s*major:\s*(\d+),\s*"
        r"minor:\s*(\d+),\s*patch:\s*(\d+)\s*\)", text)
    if not m:
        raise LintError("could not read `ContractVersion.current` — did its initializer change "
                        "shape?")
    return ".".join(m.groups())


def release_constant() -> str:
    m = re.search(r"static\s+let\s+version\s*=\s*\"([0-9]+\.[0-9]+\.[0-9]+)\"", RELEASE.read_text())
    if not m:
        raise LintError("could not read `MLXEngineRelease.version` — did EngineRelease.swift move or "
                        "change shape?")
    return m.group(1)


def registry_counts(text: str | None = None) -> tuple[int, int]:
    """(published, tracked) by the definition in the module docstring."""
    if text is None:
        text = REGISTRY.read_text()
    columns: dict[str, int] | None = None
    names: dict[str, list[tuple[str, str]]] = {}
    tables = 0
    for number, line in enumerate(text.splitlines(), 1):
        if not line.startswith("|"):
            # A heading ends the table. A blank line does not have to: one row's trailing HTML
            # comment runs over several lines, and the rows after it still belong to the table.
            if line.startswith("#"):
                columns = None
            continue
        # Only the leading cells are read. A row's trailing HTML comment may contain anything.
        cells = [c.strip() for c in line.split("|")[1:]]
        if cells and cells[0] == "Capability":
            try:
                columns = {key: cells.index(key) for key in ("Package", "Home", "Avail")}
            except ValueError as exc:
                raise LintError(f"docs/model-registry.md:{number}: a capability table's header "
                                "has no Package, Home or Avail column") from exc
            tables += 1
            continue
        if cells and cells[0] == "Package":   # the Shared foundation table
            columns = None
            continue
        if columns is None or (cells and set(cells[0]) <= set("-: ")):
            continue
        if len(cells) <= max(columns.values()):
            raise LintError(f"docs/model-registry.md:{number}: a table row has fewer cells than "
                            "its header")
        package = cells[columns["Package"]]
        if package.startswith("("):
            continue
        m = re.match(r"\*{0,2}([A-Za-z0-9][A-Za-z0-9._-]*)", package)
        if not m:
            raise LintError(f"docs/model-registry.md:{number}: could not read a package name "
                            f"from `{package[:60]}`")
        names.setdefault(m.group(1), []).append(
            (cells[columns["Home"]], cells[columns["Avail"]]))
    if tables < 4 or not names:
        raise LintError(f"found {tables} capability tables and {len(names)} package names in "
                        "docs/model-registry.md: the parser is wrong, not the registry")
    published = [name for name, rows in names.items()
                 if any(avail.startswith("\u2705") for _, avail in rows)
                 and not any("DROPPED" in home for home, _ in rows)]
    return len(published), len(names)


def status_block() -> str:
    """Only the status blockquote.

    Scoping matters: the README discusses historical contract versions further down ("Through
    v0.36.0 (contract 1.27.0) …"). Asserting against the whole file would flag that correct
    history as drift and make the gate useless.
    """
    lines = README.read_text().splitlines()
    for i, line in enumerate(lines):
        if line.startswith(">") and "## Status" in line:
            break
    else:
        raise LintError("no `> ## Status` blockquote in README.md")
    block = []
    for line in lines[i:]:
        if not line.startswith(">"):
            break
        block.append(line.lstrip(">").strip())
    # Collapsed to a single line on purpose: this prose gets rewrapped constantly, and a claim
    # that happens to straddle a line break must not read as a missing claim.
    return " ".join(block)


def newest_reachable_tag() -> str:
    try:
        out = subprocess.run(["git", "describe", "--tags", "--abbrev=0", "HEAD"],
                             cwd=ROOT, capture_output=True, text=True, check=True)
    except subprocess.CalledProcessError as exc:
        raise LintError(
            "`git describe --tags` failed. In CI this usually means a shallow checkout with no "
            "tags — set `fetch-depth: 0` on actions/checkout.\n"
            f"  git said: {exc.stderr.strip()}") from exc
    return out.stdout.strip()


def main() -> int:
    failures: list[str] = []
    try:
        block = status_block()

        m = re.search(r"\*\*all (\d+) of the contract['\u2019]s capabilities\*\*", block)
        if not m:
            raise LintError("status block no longer says \"**all N of the contract's "
                            "capabilities**\" — update this script alongside the wording")
        claimed_caps, actual_caps = int(m.group(1)), capability_count()
        if claimed_caps != actual_caps:
            failures.append(
                f"capability count: README says {claimed_caps}, Capability.swift has "
                f"{actual_caps}")

        m = re.search(r"capability contract \*\*([0-9]+\.[0-9]+\.[0-9]+)\*\*", block)
        if not m:
            raise LintError("status block no longer says \"capability contract **X.Y.Z**\" — "
                            "update this script alongside the wording")
        claimed_contract, actual_contract = m.group(1), contract_version()
        if claimed_contract != actual_contract:
            failures.append(
                f"contract version: README says {claimed_contract}, ContractVersion.current is "
                f"{actual_contract}")

        m = re.search(r"tagged \*\*(v[0-9]+\.[0-9]+\.[0-9]+)\*\*", block)
        if not m:
            raise LintError("status block no longer says \"tagged **vX.Y.Z**\" — update this "
                            "script alongside the wording")
        claimed_tag, actual_tag = m.group(1), newest_reachable_tag()
        if claimed_tag != actual_tag:
            failures.append(
                f"tag: README says {claimed_tag}, newest tag reachable from HEAD is "
                f"{actual_tag}.\n"
                f"      If {claimed_tag} is the intended release, it was never tagged or never "
                f"pushed.\n"
                f"      If {actual_tag} is, the status block was not refreshed with it.")

        m = re.search(r"\*\*(\d+) published model packages\*\* \((\d+) tracked", block)
        if not m:
            raise LintError("status block no longer says \"**N published model packages** (M "
                            "tracked\" — update this script alongside the wording")
        claimed_counts = (int(m.group(1)), int(m.group(2)))
        actual_counts = registry_counts()
        if claimed_counts != actual_counts:
            failures.append(
                f"package counts: README says {claimed_counts[0]} published ({claimed_counts[1]} "
                f"tracked), docs/model-registry.md counts {actual_counts[0]} published "
                f"({actual_counts[1]} tracked).\n"
                f"      Counted by distinct package name; see this script's docstring.")

        constant = release_constant()
        if claimed_tag != "v" + constant:
            failures.append(
                f"release constant: README says {claimed_tag}, MLXEngineRelease.version is "
                f"{constant} (bump Sources/MLXToolKit/EngineRelease.swift with the tag)")
    except LintError as exc:
        print(f"status-block-lint: FAILED TO CHECK — {exc}", file=sys.stderr)
        return 2

    if failures:
        print("status-block-lint: README status block is out of date\n", file=sys.stderr)
        for f in failures:
            print(f"  ✗ {f}", file=sys.stderr)
        print("\nFix README.md's status block (or the source, if the block is right).",
              file=sys.stderr)
        return 1

    print(f"status-block-lint: ok — {actual_caps} capabilities, contract {actual_contract}, "
          f"tag {actual_tag}, {actual_counts[0]} published / {actual_counts[1]} tracked packages")
    return 0


if __name__ == "__main__":
    sys.exit(main())
