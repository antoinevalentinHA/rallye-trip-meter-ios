#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Antoine VALENTIN
"""Dit ce que l'application iOS doit laisser atteindre le filtre, d'après le contrat.

Seconde écriture de docs/contrats/acquisition_ios.md, indépendante du code Swift : elle
ne lit ni ses sources ni ses journaux. Pour chaque scénario, elle écrit une ligne par
événement dans conformance/application/ :
  sort de la position (ou « - »)   rupture de référence appliquée avant (ou « - »)
Un scénario dont une position n'est pas datée est ignoré : Core Location date toujours les
siennes. Le harnais Kotlin fait ensuite calculer par le moteur Android d'origine l'état attendu de
l'application, dans conformance/golden-application/. Relancer ne doit rien changer.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FRESH, POOR, GAP, LOST, INTERVAL = 5_000, 30.0, 10_000, 10_000, 900
LEARNING, STEADINESS, SPACING, CLOCK_TOLERANCE = 3_000, 500, 5_000, 1_000


class Application:
    def __init__(self, first_arrival):
        # Une seconde s'écoule entre START et la première position.
        self.wall, self.uptime = first_arrival - 1_000, 0
        self.session = "Stopped"
        self.forget()

    def forget(self):
        """À l'arrêt, plus rien n'est acquis ni retenu."""
        self.admitted = self.admitted_at = self.measured_date = None
        self.loss_known = False
        self.offset, self.stale_flow = 0, []
        self.measuring_since = None

    # Temps

    def until(self, arrival):
        """Laisse passer le temps ; l'application vérifie la réception chaque seconde."""
        lost = False
        while arrival - self.wall > 1_000:
            self.pass_time(1_000)
            lost |= self.session != "Stopped" and self.loses_signal()
        self.pass_time(max(0, arrival - self.wall))
        return "GPS_LOST" if lost else "-"

    def pass_time(self, millis):
        self.wall += millis
        self.uptime += millis

    def loses_signal(self):
        if self.admitted_at is None or self.loss_known or self.uptime - self.admitted_at <= LOST:
            return False
        self.loss_known = True
        return True

    # Commandes

    def command(self, name):
        if name == "NEW_RUN":
            return "NEW_RUN"
        if name == "STOP":
            self.session = "Stopped"
            self.forget()
        elif name == "SESSION":
            before = self.session
            self.session = "Paused" if before == "Running" else "Running"
            if self.session == "Running":
                self.measuring_since, self.measured_date = self.uptime, None
                return "SESSION_START" if before == "Stopped" else "RESUME"
        return "-"

    # Positions

    def source_time(self, date):
        """Heure des positions, `None` si celle-ci est périmée."""
        if date <= 0:
            return None
        if abs(self.wall + self.offset - date) <= FRESH:
            self.stale_flow = []
            return self.wall + self.offset
        # Un flux régulier, daté avec un décalage constant, est vivant malgré ses dates.
        self.stale_flow.append((date, self.uptime))
        first_date, first_uptime = self.stale_flow[0]
        regular = len(self.stale_flow) == 1 or (
            date > self.stale_flow[-2][0]
            and self.uptime - self.stale_flow[-2][1] <= SPACING
            and abs((date - first_date) - (self.uptime - first_uptime)) <= STEADINESS)
        if not regular:
            self.stale_flow = [(date, self.uptime)]
        elif self.uptime - first_uptime >= LEARNING:
            self.offset, self.stale_flow = date - self.wall, []
            return date
        return None

    def judge(self, position):
        date, latitude, longitude, accuracy, speed = position
        if accuracy is None or not (-90 <= latitude <= 90 and -180 <= longitude <= 180):
            return "INVALID_COORDINATES", "-"
        now = self.source_time(date)
        if now is None or now - date > self.uptime - self.measuring_since:
            return "STALE_LOCATION", "-"
        if position == self.admitted:
            return "DUPLICATE", "-"
        if accuracy > POOR:
            return "ACCURACY_TOO_POOR", "-"
        rupture = "-"
        if self.admitted:
            last = self.admitted[0]
            if date <= last:
                if last <= now + CLOCK_TOLERANCE:
                    return "NON_MONOTONIC_TIMESTAMP", "-"
                rupture = "CLOCK_CHANGE"
            elif date - last > GAP:
                rupture = "TIME_GAP"
        too_close = rupture == "-" and self.measured_date is not None and date - self.measured_date < INTERVAL
        if self.loses_signal() and rupture == "-":
            rupture = "GPS_LOST"
        self.admitted, self.admitted_at, self.loss_known = position, self.uptime, False
        if too_close:
            return "BETWEEN_SAMPLES", rupture
        self.measured_date = date
        return "MEASURED", rupture


def expected(lines):
    events = [line.split("\t") for line in lines if line and not line.startswith("#")]
    if any(f[0] == "S" and f[2] == "-" for f in events):
        return None
    number = lambda text: None if text == "-" else float(text)
    arrival = lambda f: int(f[2]) + int(f[1]) if f[0] == "S" else int(f[1])
    application = Application(next(arrival(f) for f in events if f[0] in "SN"))
    rows = []
    for f in events:
        outcome, rupture = "-", "-"
        if f[0] == "C":
            rupture = application.command(f[1])
        elif f[0] in "SN":
            rupture = application.until(arrival(f))
            if f[0] == "S" and application.session != "Stopped":
                position = (int(f[2]), float(f[3]), float(f[4]), number(f[5]), number(f[6]))
                verdict, own_rupture = application.judge(position)
                rupture = own_rupture if own_rupture != "-" else rupture
                # En pause, la position ne sert qu'au statut GPS.
                outcome = verdict if application.session == "Running" else "-"
        rows.append(f"{outcome}\t{rupture}\n")
    return rows


def main():
    directory = ROOT / "application"
    directory.mkdir(exist_ok=True)
    for stale in directory.glob("*.tsv"):
        stale.unlink()
    for scenario in sorted((ROOT / "scenarios").glob("*.tsv")):
        rows = expected(scenario.read_text(encoding="utf-8").split("\n"))
        if rows:
            (directory / scenario.name).write_text("".join(rows), encoding="utf-8")
    print(f"{len(list(directory.glob('*.tsv')))} scénarios jugés")


if __name__ == "__main__":
    main()
