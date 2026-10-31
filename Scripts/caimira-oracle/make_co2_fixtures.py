#!/usr/bin/env python3
"""
The CO2 fit oracle: runs the real caimira package's CO2DataModel on made up CO2 curves and writes what
it finds as JSON fixtures for the Swift port's tests. Run from the repository root:

    /Users/eli/Downloads/roomMapper-tools/caimira-venv/bin/python -I Scripts/caimira-oracle/make_co2_fixtures.py

Every curve here is synthetic: a known exhalation rate and known air changes, with a little seeded noise.
No measured room is in here (the owner's rooms are a test set only).
"""
import importlib.metadata
import json
import os

import numpy as np

from caimira.calculator.models import models
from caimira.calculator.store.data_registry import DataRegistry

REGISTRY = DataRegistry()
OUT_DIR = os.path.join("Packages", "IndoorAirMapperCore", "Tests", "IndoorAirMapperCoreTests", "Fixtures", "caimira-co2")

CASES = [
    # name, volume, occupancy times, people, ventilation times, air changes, exhalation, minutes between readings, noise
    ("office-one-rate", 75.0, [0.0, 4.0, 8.0], [2, 0], [0.0, 8.0], [1.0], 0.54, 1, 0.0),
    ("office-one-rate-noisy", 75.0, [0.0, 4.0, 8.0], [2, 0], [0.0, 8.0], [1.0], 0.54, 1, 15.0),
    ("office-ten-minute-reads", 75.0, [0.0, 4.0, 8.0], [2, 0], [0.0, 8.0], [1.0], 0.54, 10, 15.0),
    ("classroom-window-opens", 160.0, [0.0, 3.0, 6.0], [20, 0], [0.0, 3.0, 6.0], [0.5, 4.0], 0.54, 1, 15.0),
    ("small-room-low-air", 30.0, [0.0, 2.0, 6.0], [1, 0], [0.0, 6.0], [0.3], 0.54, 1, 10.0),
    ("gym-high-air", 300.0, [0.0, 1.0, 3.0], [15, 0], [0.0, 3.0], [6.0], 1.38, 1, 25.0),
    ("people-change", 90.0, [0.0, 1.0, 3.0, 5.0, 7.0], [4, 8, 2, 0], [0.0, 7.0], [2.0], 0.72, 1, 15.0),
    ("three-air-rates", 120.0, [0.0, 6.0, 9.0], [6, 0], [0.0, 3.0, 6.0, 9.0], [0.5, 3.0, 1.0], 0.54, 2, 15.0),
]


def curve(data, times, exhalation, air_changes):
    model = data.CO2_concentration_model(exhalation_rate=exhalation, ventilation_values=tuple(air_changes))
    return [float(c) for c in data.CO2_concentrations_from_params(model)]


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    for index, (name, volume, occ_times, people, vent_times, air, exhalation, minutes, noise) in enumerate(CASES):
        end = occ_times[-1]
        times = [round(m / 60.0, 6) for m in range(0, int(end * 60) + 1, minutes)]
        room = models.Room(volume=volume, capacity=None)
        occupancy = models.IntPiecewiseConstant(tuple(occ_times), tuple(people))
        probe = models.CO2DataModel(data_registry=REGISTRY, room=room, occupancy=occupancy,
                                    ventilation_transition_times=tuple(vent_times), times=times,
                                    CO2_concentrations=[0.0] * len(times))
        clean = curve(probe, times, exhalation, air)
        rng = np.random.default_rng(20261031 + index)
        measured = [c + float(rng.normal(0, noise)) if noise else c for c in clean]
        data = models.CO2DataModel(data_registry=REGISTRY, room=room, occupancy=occupancy,
                                   ventilation_transition_times=tuple(vent_times), times=times,
                                   CO2_concentrations=measured)
        fit = data.CO2_fit_params()
        predicted = [float(p) for p in fit["predictive_CO2"]]
        fixture = {
            "name": name,
            "caimiraVersion": importlib.metadata.version("caimira"),
            "volume": volume,
            "occupancyTimes": occ_times,
            "people": people,
            "ventilationTimes": vent_times,
            "times": times,
            "measured": measured,
            "truth": {"exhalationRate": exhalation, "airChanges": air, "clean": clean},
            "fit": {
                "exhalationRate": float(fit["exhalation_rate"]),
                "airChanges": [float(v) for v in fit["ventilation_values"]],
                "litersPerSecond": [float(v) for v in fit["ventilation_ls_values"]],
                "predicted": predicted,
                "misfit": float(np.sqrt(np.sum((np.array(measured) - np.array(predicted)) ** 2))),
            },
        }
        with open(os.path.join(OUT_DIR, name + ".json"), "w") as out:
            json.dump(fixture, out, indent=1)
        print(name, "exh", round(fixture["fit"]["exhalationRate"], 3), "ach", [round(a, 3) for a in fixture["fit"]["airChanges"]], "truth", exhalation, air)


main()
