#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Antoine VALENTIN
"""Produit les scénarios communs aux deux moteurs (conformance/scenarios/*.tsv).

Déterministe : graines fixes, aucune horloge. Relancer le script ne doit rien changer.

Format, une opération par ligne, champs séparés par des tabulations, « - » = absent :
  S  retard  horodatage  latitude  longitude  précision  vitesse  statut
  N  heure   statut                       (tick sans échantillon)
  C  commande
  K  pas de calibration, en millièmes
`retard` et `heure` situent l'arrivée sur l'horloge murale ; Android les ignore.
« #stride n » : la trace de référence n'est écrite qu'un événement sur n, la colonne
`trail` couvrant tous les autres.
"""
import json
import math
import random
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
T0 = 1_790_000_000_000
BASE = (44.86, -0.56)
METERS_PER_DEGREE = 6_371_000.0 * math.pi / 180.0


class Scenario:
    """Trajectoire locale en mètres (est, nord) autour de BASE."""

    def __init__(self, name, purpose, stride=1, base=BASE):
        self.name, self.purpose, self.stride, self.base = name, purpose, stride, base
        self.lines = []
        self.now = T0

    def position(self, east, north):
        latitude = self.base[0] + north / METERS_PER_DEGREE
        longitude = self.base[1] + east / (METERS_PER_DEGREE * math.cos(math.radians(self.base[0])))
        return latitude, longitude

    def raw(self, latitude, longitude, acc, speed, ts="now", lag=120, status="Fixed"):
        stamp = self.now if ts == "now" else ts
        cell = lambda v: "-" if v is None else repr(v)
        self.lines.append("\t".join([
            "S", str(lag), "-" if stamp is None else str(stamp),
            repr(latitude), repr(longitude), cell(acc), cell(speed), status]))

    def fix(self, east, north, acc=5.0, speed=0.0, **kw):
        latitude, longitude = self.position(east, north)
        self.raw(round(latitude, 9), round(longitude, 9), acc, speed, **kw)

    def none(self, status="Searching"):
        self.lines.append(f"N\t{self.now + 120}\t{status}")

    def command(self, *names):
        self.lines += [f"C\t{name}" for name in names]

    def calibrate(self, step):
        self.lines.append(f"K\t{step}")

    def wait(self, millis=1000):
        self.now += millis

    def drive(self, start, seconds, speed, heading=0.0, acc=5.0, period=1000, reported="true"):
        """Ligne droite à vitesse constante ; renvoie la position d'arrivée."""
        east, north = start
        for _ in range(round(seconds * 1000 / period)):
            step = speed * period / 1000.0
            east += step * math.sin(heading)
            north += step * math.cos(heading)
            self.fix(east, north, acc, speed if reported == "true" else reported)
            self.wait(period)
        return east, north

    def write(self):
        header = [f"# {self.purpose}"]
        if self.stride > 1:
            header.append(f"#stride\t{self.stride}")
        path = ROOT / "scenarios" / f"{self.name}.tsv"
        path.write_text("\n".join(header + self.lines) + "\n", encoding="utf-8")


def corpus_ticks(name):
    for line in (ROOT / "corpus" / f"{name}.jsonl").read_text(encoding="utf-8").splitlines():
        record = json.loads(line)
        if record["type"] == "tick":
            yield record


def replay(scenario, ticks):
    for tick in ticks:
        scenario.now = tick["tick_elapsed_ms"]
        if tick["lat"] is None:
            scenario.lines.append(f"N\t{tick['tick_elapsed_ms']}\t{tick['gps_status']}")
        else:
            scenario.raw(tick["lat"], tick["lon"], tick["accuracy_m"], tick["speed_mps"],
                         ts=tick["sample_ts_ms"], lag=tick["tick_elapsed_ms"] - tick["sample_ts_ms"],
                         status=tick["gps_status"])


def corpus():
    for path in sorted((ROOT / "corpus").glob("*.jsonl")):
        scenario = Scenario(f"corpus_{path.stem}", f"Rejeu à froid du log {path.name}")
        scenario.command("SESSION")
        ticks = list(corpus_ticks(path.stem))
        replay(scenario, [t for t in ticks if t["session_state"] == "Running"])
        if ticks[-1]["session_state"] == "Stopped":
            scenario.command("STOP")
            replay(scenario, [t for t in ticks if t["session_state"] == "Stopped"])
        yield scenario
    scenario = Scenario("corpus_20260616_seg1_pause_seg2",
                        "Sortie réelle du 2026-06-16 telle que vécue : seg1, pause, seg2")
    scenario.command("SESSION")
    replay(scenario, corpus_ticks("real_urbain_voiture_20260616_ref_7_8km_seg1"))
    scenario.command("SESSION", "SESSION")
    replay(scenario, corpus_ticks("real_urbain_voiture_20260616_ref_7_8km_seg2"))
    yield scenario


def jitter(scenario, ticks, sigma, speed, seed, period=1000):
    rng = random.Random(seed)
    for _ in range(ticks):
        value = speed(rng) if callable(speed) else speed
        scenario.fix(rng.gauss(0, sigma), rng.gauss(0, sigma), round(rng.uniform(5, 15), 3), value)
        scenario.wait(period)


def wander(scenario, ticks, sigma, speed, seed, memory=0.9):
    """Marche aléatoire bornée : erreur corrélée, d'écart type `sigma`."""
    rng = random.Random(seed)
    east, north = rng.gauss(0, sigma), rng.gauss(0, sigma)
    step = sigma * math.sqrt(1 - memory ** 2)
    for _ in range(ticks):
        scenario.fix(east, north, round(rng.uniform(5, 15), 3), speed(rng))
        scenario.wait()
        east, north = memory * east + rng.gauss(0, step), memory * north + rng.gauss(0, step)


def battery():
    """T1 à T10 et M4 de la spécification Android du 2026-06-15."""
    for sigma in (3, 8):
        s = Scenario(f"t01_jitter_sigma{sigma}", f"T1 - 600 s à l'arrêt, bruit de {sigma} m, vitesse 0")
        s.command("SESSION")
        jitter(s, 600, sigma, 0.0, 100 + sigma)
        yield s
    s = Scenario("t01_jitter_sans_vitesse", "T1 - variante du corpus synthétique : vitesse absente")
    s.command("SESSION")
    jitter(s, 600, 3, None, 110)
    yield s
    for sigma in (3, 8):
        s = Scenario(f"t02_vitesses_parasites_sigma{sigma}",
                     f"T2 - arrêt, bruit de {sigma} m, vitesses parasites de 0,5 à 1,5 m/s")
        s.command("SESSION")
        jitter(s, 600, sigma, lambda rng: round(rng.uniform(0.5, 1.5), 3), 200 + sigma)
        yield s
    s = Scenario("t02_vitesses_parasites_derive8",
                 "T2 - arrêt, dérive corrélée de 8 m, vitesses parasites de 0,5 à 1,5 m/s")
    s.command("SESSION")
    wander(s, 600, 8, lambda rng: round(rng.uniform(0.5, 1.5), 3), 220)
    yield s

    s = Scenario("t03_excursion_retour", "T3 - excursion de 10 m puis retour")
    s.command("SESSION")
    for _ in range(30):
        s.fix(0, 0); s.wait()
    for north in list(range(1, 11)) + list(range(9, -1, -1)):
        s.fix(0, north, speed=1.0); s.wait()
    for _ in range(30):
        s.fix(0, 0); s.wait()
    yield s

    s = Scenario("t04_marche_1mps", "T4 - marche rectiligne à 1 m/s pendant 300 s")
    s.command("SESSION")
    s.fix(0, 0); s.wait()
    s.drive((0, 0), 300, 1.0, acc=8.0)
    yield s
    s = Scenario("t04_marche_1_5mps", "T4 - variante au-dessus du plancher de mouvement : 1,5 m/s")
    s.command("SESSION")
    s.fix(0, 0); s.wait()
    s.drive((0, 0), 300, 1.5, acc=8.0)
    yield s

    s = Scenario("t05_stop_and_go", "T5 - 10 cycles : 30 s d'arrêt, 20 s à 3 m/s")
    s.command("SESSION")
    here = (0.0, 0.0)
    rng = random.Random(500)
    for _ in range(10):
        for _ in range(30):
            s.fix(here[0] + rng.gauss(0, 0.3), here[1] + rng.gauss(0, 0.3)); s.wait()
        here = s.drive(here, 20, 3.0)
    yield s

    for suffix, speed, detail in (("", 0.0, "vitesse 0"), ("_vitesse", 0.6, "vitesse parasite de 0,6 m/s")):
        s = Scenario(f"t06_premier_fix_degrade{suffix}", f"T6 - premier fix à 40 m d'erreur, précision 50 m, {detail}")
        s.command("SESSION")
        for error, acc in ((40, 50.0), (32, 38.0), (20, 24.0), (9, 12.0), (3, 6.0)):
            s.fix(error, 0, acc, speed); s.wait()
        for _ in range(60):
            s.fix(0, 0, 5.0, speed); s.wait()
        yield s

    for name, gap, distance, purpose in (
            ("t07a_trou_120s", 120_000, 500, "T7a - trou de 120 s puis fix à 500 m"),
            ("t07b_trou_3s", 3_000, 60, "T7b - trou de 3 s, déplacement plausible")):
        s = Scenario(name, purpose)
        s.command("SESSION")
        s.fix(0, 0); s.wait()
        here = s.drive((0, 0), 60, 20.0)
        s.wait(gap - 1000)
        s.drive((here[0], here[1] + distance - 20), 60, 20.0)
        yield s

    for state in ("mouvement", "arret"):
        s = Scenario(f"t08_perimes_dupliques_{state}", f"T8 - horodatages périmés et dupliqués, {state}")
        s.command("SESSION")
        s.fix(0, 0); s.wait()
        here = s.drive((0, 0), 30, 15.0) if state == "mouvement" else (0.0, 0.0)
        speed = 15.0 if state == "mouvement" else 0.0
        for offset in (1000, 1000, 2000, 5000):
            # Position périmée : là où se trouvait le véhicule à cette date.
            s.fix(here[0], here[1] - speed * offset / 1000, speed=speed, ts=s.now - offset, lag=offset + 120); s.wait(200)
        s.fix(here[0], here[1] + speed, speed=speed, ts=s.now); s.lines.append(s.lines[-1]); s.wait()
        s.drive((here[0], here[1] + speed), 20, speed) if speed else [s.fix(0, 0) or s.wait() for _ in range(20)]
        yield s

    s = Scenario("t09_outliers", "T9 - point aberrant en mouvement puis à l'arrêt")
    s.command("SESSION")
    s.fix(0, 0); s.wait()
    here = s.drive((0, 0), 40, 15.0)
    s.fix(here[0] + 3000, here[1], speed=15.0); s.wait()
    here = s.drive(here, 20, 15.0)
    for _ in range(20):
        s.fix(*here); s.wait()
    s.fix(here[0] + 3000, here[1]); s.wait()
    for _ in range(20):
        s.fix(*here); s.wait()
    yield s

    for label, period in (("05hz", 2000), ("2hz", 500)):
        s = Scenario(f"t10_jitter_{label}", f"T10 - T1 à {1000 / period:g} Hz")
        s.command("SESSION")
        jitter(s, 600_000 // period, 3, 0.0, 103, period)
        yield s
        s = Scenario(f"t10_marche_{label}", f"T10 - T4 (1,5 m/s) à {1000 / period:g} Hz")
        s.command("SESSION")
        s.fix(0, 0); s.wait(period)
        s.drive((0, 0), 300, 1.5, acc=8.0, period=period)
        yield s

    s = Scenario("m4_pause_en_mouvement", "M4 - pause en roulant, 20 s de trajet, reprise")
    s.command("SESSION")
    s.fix(0, 0); s.wait()
    here = s.drive((0, 0), 60, 15.0)
    s.command("SESSION")
    here = s.drive(here, 20, 15.0)
    s.command("SESSION")
    s.drive(here, 60, 15.0)
    yield s
    s = Scenario("m4_pause_sans_tick", "M4 - comme Android : aucun tick pendant la pause")
    s.command("SESSION")
    s.fix(0, 0); s.wait()
    here = s.drive((0, 0), 60, 15.0)
    s.command("SESSION")
    s.wait(8_000)
    s.command("SESSION")
    s.drive((here[0], here[1] + 120), 60, 15.0)
    yield s
    s = Scenario("m4_arret_puis_nouvelle_session", "M4 - STOP, déplacement de 150 m, START")
    s.command("SESSION")
    s.fix(0, 0); s.wait()
    here = s.drive((0, 0), 60, 15.0)
    s.command("STOP")
    s.wait(9_000)
    s.command("SESSION")
    s.drive((here[0], here[1] + 150), 60, 15.0)
    yield s


def behaviours():
    s = Scenario("corrections_et_remises_a_zero", "Corrections manuelles, bornage à zéro, resets, en roulant")
    s.command("PLUS_10", "MINUS_100", "SESSION")
    s.fix(0, 0); s.wait()
    here = s.drive((0, 0), 20, 25.0)
    for command in ("PLUS_100", "PLUS_10", "MINUS_10", "MINUS_100", "MINUS_100", "RESET_PARTIAL",
                    "MINUS_10", "PLUS_100", "PLUS_100", "RESET_TOTAL", "MINUS_100", "NEW_RUN", "PLUS_10"):
        s.command(command)
        here = s.drive(here, 7, 25.0, heading=0.4)
    s.command("SESSION", "PLUS_100", "RESET_PARTIAL", "RESET_TOTAL", "NEW_RUN", "STOP", "PLUS_100", "MINUS_10")
    yield s

    s = Scenario("calibration", "Le coefficient change l'affichage, jamais la mesure")
    s.command("SESSION")
    s.fix(0, 0); s.wait()
    here = (0.0, 0.0)
    for step in (1, 10, 10, -1, -10, -10, -10, 50, 100, -200, -50, 100):
        s.calibrate(step)
        here = s.drive(here, 15, 27.7, heading=1.0)
    yield s

    s = Scenario("champs_absents", "Précision, vitesse ou horodatage absents")
    s.command("SESSION")
    rng = random.Random(600)
    north = 0.0
    for index in range(400):
        north += 12.0 if index % 80 > 30 else rng.gauss(0, 2)
        s.fix(rng.gauss(0, 2), north,
              acc=None if index % 7 == 0 else round(rng.uniform(3, 40), 2),
              speed=None if index % 3 else 12.0,
              ts=None if index % 11 == 0 else "now")
        s.wait()
    yield s

    s = Scenario("seuils", "Valeurs encadrant les seuils de vitesse, de bruit et de plausibilité")
    s.command("SESSION")
    s.fix(0, 0); s.wait()
    here = s.drive((0, 0), 12, 10.0)
    for speed in (0.5, 0.49999999, 0.50000001):
        for step in (0.999, 1.001, 1.399, 1.401, 1.999, 2.001, 55.55, 55.56):
            here = (here[0], here[1] + step)
            s.fix(*here, speed=speed); s.wait()
    for step in (14.99, 15.01):
        for _ in range(12):
            s.fix(*here); s.wait()
        for _ in range(9):
            s.fix(here[0], here[1] + step, speed=1.0); s.wait()
        here = (here[0], here[1] + step)
    yield s

    for name, base in (("antimeridien", (12.0, 179.9995)), ("pole", (89.9995, 10.0)), ("equateur", (0.0, 0.0))):
        s = Scenario(f"geographie_{name}", f"Géométrie dégénérée : {name}", base=base)
        s.command("SESSION")
        s.fix(0, 0); s.wait()
        east = 0.0
        for _ in range(60):
            east += 20.0
            latitude, longitude = s.position(east, 0)
            s.raw(latitude, (longitude + 180.0) % 360.0 - 180.0, 5.0, 20.0); s.wait()
        yield s

    s = Scenario("signal_intermittent", "Ticks sans échantillon et relectures du même fix")
    s.command("SESSION")
    s.none("Unavailable"); s.wait(); s.none(); s.wait()
    s.fix(0, 0); s.lines.append(s.lines[-1]); s.wait()
    here = (0.0, 0.0)
    for index in range(30):
        here = s.drive(here, 5, 20.0)
        s.lines.append(s.lines[-1])
        if index % 3 == 0:
            s.none(); s.wait()
    yield s


def application():
    """Règles propres à l'application iOS, que les autres scénarios n'exercent pas."""
    s = Scenario("horloge_decalee", "Positions datées 60 s avant l'heure du téléphone")
    s.command("SESSION")
    here = (0.0, 0.0)
    for _ in range(120):
        here = (here[0], here[1] + 20)
        s.fix(*here, speed=20.0, lag=60_120); s.wait()
    yield s

    s = Scenario("depart_lance_avec_cache", "START en roulant, dernière position connue rejouée")
    for _ in range(3):
        s.command("SESSION")
        s.fix(0, -61.25, speed=25.0, ts=s.now - 2450, lag=2570); s.wait(500)
        here = s.drive((0, 0), 30, 25.0)
        s.command("STOP")
    yield s

    s = Scenario("remise_a_zero_au_depart", "Compteurs remis à zéro avant la confirmation du départ")
    s.command("SESSION")
    here = (0.0, 0.0)
    for reset in ("RESET_PARTIAL", "RESET_TOTAL", "RESET_PARTIAL"):
        for _ in range(30):
            s.fix(*here); s.wait()
        here = s.drive(here, 6, 12.5)
        s.command(reset, "PLUS_10")
        here = s.drive(here, 30, 12.5)
    yield s


def fuzz():
    """Entrées arbitraires : aucune supposition sur ce qui est « réaliste »."""
    commands = ["MINUS_100", "MINUS_10", "PLUS_10", "PLUS_100", "RESET_PARTIAL", "SESSION", "SESSION",
                "STOP", "RESET_TOTAL", "NEW_RUN"]
    for seed in range(1, 13):
        rng = random.Random(9000 + seed)
        s = Scenario(f"fuzz_{seed:02d}", f"Aléatoire, graine {9000 + seed}")
        s.command("SESSION")
        running = True
        east = north = 0.0
        speed = 0.0
        heading = 0.0
        for _ in range(700):
            draw = rng.random()
            if draw < 0.03:
                command = rng.choice(commands)
                s.command(command)
                running = not running if command == "SESSION" else running and command != "STOP"
                continue
            if not running and draw > 0.9:
                s.command("SESSION")
                running = True
                continue
            if draw < 0.04:
                s.calibrate(rng.choice([1, 10, -1, -10, 37, -61])); continue
            if draw < 0.06:
                s.none(rng.choice(["Searching", "Unavailable"])); s.wait(); continue
            if draw < 0.09 and s.lines[-1].startswith("S"):
                s.lines.append(s.lines[-1]); continue
            if rng.random() < 0.04:
                speed = rng.choice([0.0, 0.0, 0.4, 1.0, 1.4, 3.0, 9.0, 25.0, 55.0, 60.0])
            heading += rng.gauss(0, 0.15)
            period = rng.choice([1000] * 12 + [500, 2000, 4000, 15000])
            east += speed * period / 1000 * math.sin(heading)
            north += speed * period / 1000 * math.cos(heading)
            noise = rng.choice([0.2, 0.2, 1.0, 5.0])
            outlier = 4000.0 if rng.random() < 0.01 else 0.0
            stamp = s.now
            lag = 120
            if rng.random() < 0.02:
                shift = rng.choice([500, 1000, 7000, 30000])
                stamp, lag = s.now - shift, 120 + shift
            s.fix(east + rng.gauss(0, noise) + outlier, north + rng.gauss(0, noise),
                  acc=round(rng.choice([3.0, 5.0, 12.0, 25.0, 45.0, 1500.0]) * rng.uniform(0.8, 1.2), 3),
                  speed=None if rng.random() < 0.1 else round(max(0.0, speed + rng.gauss(0, 0.3)), 4),
                  ts=stamp, lag=lag)
            s.wait(period)
        yield s


def endurance():
    s = Scenario("endurance_3h", "Trois heures : liaisons, arrêts, épreuves, corrections", stride=100)
    rng = random.Random(777)
    s.command("SESSION")
    here = (0.0, 0.0)
    heading = 0.0
    while s.now - T0 < 3 * 3600 * 1000:
        for _ in range(rng.randint(10, 60)):
            s.fix(here[0] + rng.gauss(0, 0.8), here[1] + rng.gauss(0, 0.8), 6.0, round(rng.uniform(0, 0.3), 3))
            s.wait()
        for _ in range(rng.randint(3, 10)):
            heading += rng.gauss(0, 0.8)
            here = s.drive(here, rng.randint(10, 40), round(rng.uniform(4, 35), 2), heading, acc=4.0)
        s.command(rng.choice(["RESET_PARTIAL", "PLUS_10", "MINUS_10", "PLUS_100"]))
    yield s


def numbers():
    """Doubles soumis aux écritures décimales, en bits hexadécimaux.

    Les nombres sous-normaux (< 2,3e-308) sont exclus : voir le registre des divergences.
    """
    import struct
    rng = random.Random(4242)
    values = [0.0, 0.125, 0.5, 1.005, 4.5, 12844.0, 12845.0, 12855.0, 999.995, 994.999999, 9999999.0,
              1e7, 1.5e7, 0.001, 0.0009999, 1e-5, 2.2250738585072014e-308, 123456.789, 65.25024315676384, 0.13888888888888]
    values += [rng.uniform(0, 1) * 10 ** rng.randint(-6, 6) for _ in range(1500)]
    values += [rng.randint(0, 400_000) / 1.0 for _ in range(500)]
    values += [rng.randint(0, 80_000) * 5 / 1.0 for _ in range(500)]
    values += [round(rng.uniform(-180, 180), rng.randint(5, 14)) for _ in range(500)]
    rows = [struct.pack(">d", value).hex() for value in values]
    (ROOT / "scenarios" / "numbers.txt").write_text("\n".join(rows) + "\n", encoding="utf-8")


def main():
    directory = ROOT / "scenarios"
    directory.mkdir(exist_ok=True)
    for stale in directory.glob("*.tsv"):
        stale.unlink()
    count = events = 0
    for family in (corpus, battery, behaviours, application, fuzz, endurance):
        for scenario in family():
            scenario.write()
            count += 1
            events += len(scenario.lines)
    numbers()
    print(f"{count} scénarios, {events} événements")


if __name__ == "__main__":
    main()
