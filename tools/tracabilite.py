#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Antoine VALENTIN
"""Vérifie que chaque exigence normative a une ligne dans la matrice, et une preuve réelle.

    tools/tracabilite.py                       contrôle la matrice
    tools/tracabilite.py --extraire <dépôt>    relit les exigences dans les contrats Android
    tools/tracabilite.py --comparer <dépôt>    échoue si exigences.tsv n'y correspond plus

Règles : une ligne et une seule par exigence ; un statut connu ; « Démontré » suppose un
test automatique dont le titre porte l'identifiant ou est cité entre guillemets ; un test
cité doit exister ; « Adapté », « Partiel », « Structure », « Terrain » et « Non livré »
s'expliquent ; toute divergence D-xx citée dans le dépôt figure au registre.
"""
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REQUIREMENTS = ROOT / "docs/references/exigences.tsv"
MATRIX = ROOT / "docs/conformite/matrice.md"
REGISTER = ROOT / "docs/conformite/divergences.md"
STATUSES = {"Démontré", "Simulateur", "Structure", "Adapté", "Partiel", "Non livré", "Terrain"}
FILES = {
    "locationengine_v0_1": r"^(LE-\d+b?) — (.+)$",
    "distanceengine_v0_1_2": r"^(DE-\d+) — (.+)$",
    "tripstate_v0_1_2": r"^(I-\d+b?) — (.+)$",
    "tripcontroller_v0_1_2": r"^(TC-\d+) — (.+)$",
    "tripdisplay_v0_1_2": r"^(TD-\d+) — (.+)$",
    "gps_accumulation_filter_v0_1": r"(?s)^- \*\*(I-[A-ZÉÊÀ][A-ZÉÊÀ-]+)[^*]*\*\* — (.+?)(?=\n- |\n\n)",
    "observabilite_jsonl_v0_1": r"^- \*\*([IC]\d) — ([^*]+)\*\*",
}


def extract(repository):
    reference = (ROOT / "conformance/android-reference/REFERENCE").read_text()
    commit = re.search(r"COMMIT=\"?([0-9a-f]{40})", reference).group(1)
    lines = []
    for name, pattern in FILES.items():
        text = subprocess.run(
            ["git", "-C", repository, "show", f"{commit}:docs/contrats/{name}.md"],
            check=True, capture_output=True, text=True).stdout
        for identifier, title in re.findall(pattern, text, re.M):
            prefix = "JSONL-" if name.startswith("observabilite") else ""
            lines.append(f"{prefix}{identifier}\t{name}\t{' '.join(title.split())}")
    return "\n".join(lines) + "\n"


def test_titles():
    sources = [*ROOT.glob("Packages/TripMeterCore/Tests/**/*.swift"), *ROOT.glob("App/Tests/*.swift")]
    return [t for f in sources for t in re.findall(r'@Test\("([^"]+)"', f.read_text())]


def interface_tests():
    return set(re.findall(r"func (test\w+)", (ROOT / "App/UITests/TripUITests.swift").read_text()))


def identifiers(title):
    """Identifiants portés par un titre, intervalles « A à B » compris."""
    pattern = r"\b((?:LE|DE|TC|TD|I)-\d\db?|I-[A-ZÉÊÀ][A-ZÉÊÀ-]+|[IC]\d)\b"
    found = set(re.findall(pattern, title))
    for first, last in re.findall(r"\b((?:[A-Z]+-)?[IC]?\d+) à ((?:[A-Z]+-)?[IC]?\d+)\b", title):
        head, low = re.match(r"(\D*)(\d+)", first).groups()
        high = re.match(r"\D*(\d+)", last).group(1)
        found |= {f"{head}{n:0{len(low)}d}" for n in range(int(low), int(high) + 1)}
    return {f"JSONL-{i}" if re.fullmatch(r"[IC]\d", i) else i for i in found}


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--extraire":
        REQUIREMENTS.write_text(extract(sys.argv[2]))
        return
    if len(sys.argv) == 3 and sys.argv[1] == "--comparer":
        if extract(sys.argv[2]) != REQUIREMENTS.read_text():
            sys.exit("exigences.tsv ne correspond plus aux contrats du commit de référence")
        print("Exigences identiques aux contrats du commit de référence")
        return

    required = {line.split("\t")[0] for line in REQUIREMENTS.read_text().splitlines()}
    for contract in (ROOT / "docs/contrats").glob("*.md"):
        required |= set(re.findall(r"^\*\*([AV]-\d+)\.\*\*", contract.read_text(), re.M))
    titles, interface = test_titles(), interface_tests()
    covered = set().union(*map(identifiers, titles))
    register = set(re.findall(r"^\| (D-\d\d) \|", REGISTER.read_text(), re.M))
    errors, seen, counts = [], set(), {}

    for line in MATRIX.read_text().splitlines():
        cells = [cell.strip() for cell in line.strip("|").split("|")]
        if not line.startswith("|") or len(cells) != 3 or cells[0] in ("Exigence", "---"):
            continue
        names, status, proof = cells
        cited = re.findall(r"« ([^»]+) »", proof)
        for quote in cited:
            if not any(quote in title for title in titles):
                errors.append(f"{names} : aucun test « {quote} »")
        for name in re.findall(r"`(test\w+)`", proof):
            if name not in interface:
                errors.append(f"{names} : test d'interface {name} inconnu")
        if status not in STATUSES:
            errors.append(f"{names} : statut « {status} » inconnu")
        if status == "Simulateur" and not re.search(r"`test\w+`", proof):
            errors.append(f"{names} : aucun test d'interface cité")
        if status not in ("Démontré", "Simulateur") and not proof:
            errors.append(f"{names} : statut « {status} » sans explication")
        if not re.match(r"(?:LE|DE|TC|TD|I|JSONL|A|V)-", names):
            borrowed = identifiers(proof)
            if status == "Démontré" and not cited and not (borrowed and borrowed <= covered):
                errors.append(f"{names} : dit démontré, sans test")
            continue
        for name in names.split(", "):
            if name in seen:
                errors.append(f"{name} : plusieurs lignes")
            seen.add(name)
            counts[status] = counts.get(status, 0) + 1
            if status == "Démontré" and name not in covered and not cited:
                errors.append(f"{name} : dit démontré, sans test qui le porte")
    files = [*ROOT.glob("*.md"), *ROOT.glob("docs/**/*.md"), *ROOT.glob("App/**/*.swift"), *ROOT.glob("conformance/**/*.md"),
             *ROOT.glob("Packages/TripMeterCore/[ST]*/**/*.swift")]
    for file in files:
        for divergence in set(re.findall(r"\bD-\d\d\b", file.read_text())) - register:
            errors.append(f"{file.relative_to(ROOT)} : {divergence} absente du registre")
    errors += [f"{name} : absent de la matrice" for name in sorted(required - seen)]
    errors += [f"{name} : inconnu des contrats" for name in sorted(seen - required)]
    if errors:
        sys.exit("\n".join(errors))
    print(f"{len(seen)} exigences tracées : " + ", ".join(f"{n} {s.lower()}" for s, n in sorted(counts.items())))


if __name__ == "__main__":
    main()
