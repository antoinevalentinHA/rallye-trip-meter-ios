#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Antoine VALENTIN
"""Dit ce que l'application iOS doit laisser atteindre le filtre, d'après le contrat.

Seconde écriture de docs/contrats/acquisition_ios.md, §4 et §5. Elle ne lit ni le code
Swift ni ses journaux : elle révèle une erreur de programmation, pas une erreur du
contrat, que seuls les essais contre la distance vraie peuvent trouver. Pour chaque scénario, elle écrit une ligne par
événement :
  sort de la position (ou « - »)   rupture de référence appliquée avant (ou « - »)
Un scénario dont une position n'est pas datée est ignoré : Core Location date toujours les
siennes. Le harnais Kotlin fait ensuite calculer par le moteur Android d'origine l'état
attendu de l'application.

    oracle_application.py <scénarios> <sortie>      (voir verifier_reference.sh)
"""
import sys
from pathlib import Path

FRESH, POOR, GAP, LOST, INTERVAL = 5_000, 30.0, 10_000, 10_000, 900
SLOW_DELIVERY, TRUSTED_OFFSET = 2_000, 200
REFRESH, LEARNING, STEADINESS, SPACING, CLOCK_TOLERANCE = 5_000, 3_000, 1_500, 5_000, 1_000


class Application:
    def __init__(self, first_arrival):
        # Une seconde s'écoule entre START et la première position.
        self.wall, self.uptime = first_arrival - 1_000, 0
        self.session, self.offset = "Stopped", 0
        self.recent, self.stale_flow = [], []
        self.admitted = self.admitted_at = self.measured_date = self.measuring_since = None
        self.loss_known = False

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
            if self.session == "Running":
                self.measuring_since, self.measured_date = self.uptime, None
            return "NEW_RUN"
        if name == "STOP":
            self.session = "Stopped"
            self.admitted_at = None  # plus de surveillance du signal
        elif name == "SESSION":
            before = self.session
            self.session = "Paused" if before == "Running" else "Running"
            if self.session == "Running":
                self.measuring_since, self.measured_date = self.uptime, None
                return "SESSION_START" if before == "Stopped" else "RESUME"
        return "-"

    # Positions

    def source_time(self, date):
        """Heure des positions, `None` si celle-ci est périmée ou vient du futur."""
        if date <= 0:
            return None
        ahead = date - self.wall
        if abs(ahead - self.offset) <= FRESH:
            self.stale_flow = []
            self.recent.append((self.uptime, ahead))
            self.offset = max(self.offset, ahead)
            if self.uptime - self.recent[0][0] >= REFRESH:
                fastest = max(gap for _, gap in self.recent)
                if self.offset - fastest > SLOW_DELIVERY:
                    self.offset = fastest
                self.recent = [(self.uptime, ahead)]
            return self.wall + self.offset
        # Un flux régulier, daté avec un décalage constant, est vivant malgré ses dates.
        flow = self.stale_flow
        if flow and (self.uptime - flow[-1][0] > SPACING or abs(ahead - flow[0][1]) > STEADINESS):
            flow.clear()
        flow.append((self.uptime, ahead))
        if self.uptime - flow[0][0] < LEARNING:
            return None
        self.offset = max(gap for _, gap in flow)
        self.recent, self.stale_flow = [], []
        return self.wall + self.offset

    def was_measuring(self, date, now):
        """Une position a pu mettre 2 s à arriver, si l'heure de l'iPhone est corrigée."""
        doubt = SLOW_DELIVERY if abs(self.offset) > TRUSTED_OFFSET else 0
        return now - date + doubt <= self.uptime - self.measuring_since

    def judge(self, position):
        date, latitude, longitude, accuracy, speed = position
        if accuracy is None or not (-90 <= latitude <= 90 and -180 <= longitude <= 180):
            return "INVALID_COORDINATES", "-"
        now = self.source_time(date)
        if now is None or not self.was_measuring(date, now):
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
        if self.measured_date is not None and not self.was_measuring(self.measured_date, now):
            rupture = "STALE_REFERENCE"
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
        elif f[0] == "H":
            application.wall += int(f[1])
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
    scenarios, directory = map(Path, sys.argv[1:3])
    for scenario in sorted(scenarios.glob("*.tsv")):
        rows = expected(scenario.read_text(encoding="utf-8").split("\n"))
        if rows:
            (directory / scenario.name).write_text("".join(rows), encoding="utf-8")
    print(f"{len(list(directory.glob('*.tsv')))} scénarios jugés")


if __name__ == "__main__":
    main()
