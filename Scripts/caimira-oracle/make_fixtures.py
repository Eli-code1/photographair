#!/usr/bin/env python3
"""
The CAiMIRA oracle: computes reference numbers with the real caimira package and writes them as JSON
fixtures for the Swift port's tests (Packages/IndoorAirMapperCore/Tests/IndoorAirMapperCoreTests/Fixtures/caimira).

Run from the repository root, with the package's own interpreter and no outside code on the path:

    /Users/eli/Downloads/roomMapper-tools/caimira-venv/bin/python -I Scripts/caimira-oracle/make_fixtures.py

Options: --probe prints the Monte Carlo spread at the test sample size and writes nothing.
Nothing of CAiMIRA is copied here: the fixtures hold the inputs of each case and the numbers CAiMIRA
gives for them. Every case has a deterministic twin (CAiMIRA's fixed presets, Virus.types and friends)
and a Monte Carlo run (CAiMIRA's distributions), built from the same inputs.
"""
import argparse
import importlib.metadata
import json
import os
import sys

import numpy as np

from caimira.calculator.models import models
from caimira.calculator.models.monte_carlo import models as mc
from caimira.calculator.models.monte_carlo.data import (
    activity_distributions, virus_distributions, mask_distributions)
from caimira.calculator.store.data_registry import DataRegistry
from caimira.calculator.validators.defaults import DEFAULTS, NO_DEFAULT
from caimira.calculator.validators.virus import virus_validator

REGISTRY = DataRegistry()
VERSION = importlib.metadata.version("caimira")
OUT_DIR = os.path.join("Packages", "IndoorAirMapperCore", "Tests", "IndoorAirMapperCoreTests", "Fixtures", "caimira")

# The reference Monte Carlo run, the smaller seeded run the Swift tests make, and the handful of recorded
# samples whose arithmetic the Swift port must reproduce exactly.
REFERENCE_SAMPLES = 1_000_000
TEST_SAMPLES = 5_000
RECORDED_SAMPLES = 100
SPREAD_SEEDS = 16
SEED = 20261019
# How far a seeded Swift run may sit from the reference mean: at least CAiMIRA's own 5 percent
# (tests/test_monte_carlo_full_models.py), or four standard deviations of the mean at the test sample
# size plus four of the reference, whichever is wider.
SIGMAS = 4.0


# ---------------------------------------------------------------- building models from a case description

def piecewise(desc):
    return models.PiecewiseConstant(tuple(float(t) for t in desc["transitionTimes"]),
                                    tuple(float(v) for v in desc["values"]))


def piecewise_desc(pc):
    return {"transitionTimes": [float(t) for t in pc.transition_times],
            "values": [float(v) for v in pc.values]}


def interval(desc):
    if "periodic" in desc:
        p = desc["periodic"]
        return models.PeriodicInterval(period=p["period"], duration=p["duration"], start=p.get("start", 0.0))
    return models.SpecificInterval(tuple((float(a), float(b)) for a, b in desc["specific"]))


def interval_desc(iv):
    if isinstance(iv, models.PeriodicInterval):
        return {"periodic": {"period": float(iv.period), "duration": float(iv.duration), "start": float(iv.start)}}
    return {"specific": [[float(a), float(b)] for a, b in iv.boundaries()]}


def room(desc):
    return models.Room(volume=desc["volume"], inside_temp=piecewise(desc["insideTemp"]), humidity=desc["humidity"])


def ventilation_component(desc):
    kind = desc["kind"]
    if kind == "airChange":
        return models.AirChange(active=interval(desc["active"]), air_exch=desc["airExchange"])
    if kind == "hvacMechanical":
        return models.HVACMechanical(active=interval(desc["active"]), q_air_mech=desc["flow"])
    if kind == "hepaFilter":
        return models.HEPAFilter(active=interval(desc["active"]), q_air_mech=desc["flow"])
    if kind == "slidingWindow":
        return models.SlidingWindow(data_registry=REGISTRY, active=interval(desc["active"]),
                                    outside_temp=piecewise(desc["outsideTemp"]),
                                    window_height=desc["windowHeight"], opening_length=desc["openingLength"],
                                    number_of_windows=desc.get("numberOfWindows", 1))
    if kind == "hingedWindow":
        return models.HingedWindow(active=interval(desc["active"]), outside_temp=piecewise(desc["outsideTemp"]),
                                   window_height=desc["windowHeight"], opening_length=desc["openingLength"],
                                   window_width=desc["windowWidth"], number_of_windows=desc.get("numberOfWindows", 1))
    if kind == "custom":
        return models.CustomVentilation(ventilation_value=piecewise(desc["value"]))
    raise ValueError(kind)


def ventilation(descs):
    parts = tuple(ventilation_component(d) for d in descs)
    return parts[0] if len(parts) == 1 else models.MultipleVentilation(parts)


def ventilation_desc(vent):
    if isinstance(vent, models.MultipleVentilation):
        return [ventilation_desc(v)[0] for v in vent.ventilations]
    if isinstance(vent, models.AirChange):
        return [{"kind": "airChange", "active": interval_desc(vent.active), "airExchange": float(vent.air_exch)}]
    if isinstance(vent, models.HVACMechanical):
        return [{"kind": "hvacMechanical", "active": interval_desc(vent.active), "flow": float(vent.q_air_mech)}]
    if isinstance(vent, models.HEPAFilter):
        return [{"kind": "hepaFilter", "active": interval_desc(vent.active), "flow": float(vent.q_air_mech)}]
    if isinstance(vent, models.SlidingWindow):
        return [{"kind": "slidingWindow", "active": interval_desc(vent.active),
                 "outsideTemp": piecewise_desc(vent.outside_temp), "windowHeight": float(vent.window_height),
                 "openingLength": float(vent.opening_length), "numberOfWindows": int(vent.number_of_windows)}]
    if isinstance(vent, models.HingedWindow):
        return [{"kind": "hingedWindow", "active": interval_desc(vent.active),
                 "outsideTemp": piecewise_desc(vent.outside_temp), "windowHeight": float(vent.window_height),
                 "openingLength": float(vent.opening_length), "windowWidth": float(vent.window_width),
                 "numberOfWindows": int(vent.number_of_windows)}]
    raise ValueError(type(vent))


def number_and_presence(desc):
    number = desc["number"]
    if isinstance(number, dict):
        return (models.IntPiecewiseConstant(tuple(float(t) for t in number["transitionTimes"]),
                                            tuple(int(v) for v in number["values"])), None)
    return int(number), interval(desc["presence"])


def deterministic_expiration(infected):
    """
    The twin's expiration: the named preset. CAiMIRA's ExposureModel refuses a MultipleExpiration (its check
    reads expiration.diameter, which a blend has not got), so a blended case names a preset for its twin.
    """
    desc = infected["expiration"]
    if isinstance(desc, str):
        return models.Expiration.types[desc]
    return models.Expiration.types[infected["deterministicExpiration"]]


def deterministic_exposure_model(case):
    number, presence = number_and_presence(case["infected"])
    infected = models.InfectedPopulation(
        data_registry=REGISTRY, number=number, presence=presence,
        virus=models.Virus.types[case["infected"]["virus"]],
        mask=models.Mask.types[case["infected"]["mask"]],
        activity=models.Activity.types[case["infected"]["activity"]],
        expiration=deterministic_expiration(case["infected"]),
        host_immunity=case["infected"]["hostImmunity"])
    concentration = models.ConcentrationModel(
        data_registry=REGISTRY, room=room(case["room"]), ventilation=ventilation(case["ventilation"]),
        infected=infected, evaporation_factor=case["evaporationFactor"], short_range=())
    exposed = models.Population(
        number=int(case["exposed"]["number"]), presence=interval(case["exposed"]["presence"]),
        activity=models.Activity.types[case["exposed"]["activity"]],
        mask=models.Mask.types[case["exposed"]["mask"]], host_immunity=case["exposed"]["hostImmunity"])
    return models.ExposureModel(data_registry=REGISTRY, concentration_model=(concentration,), exposed=exposed,
                                geographical_data=cases(case))


def cases(case):
    g = case.get("cases")
    if not g:
        return models.Cases()
    return models.Cases(geographic_population=g["geographicPopulation"], geographic_cases=g["geographicCases"],
                        ascertainment_bias=g["ascertainmentBias"])


def mc_mask(name):
    return models.Mask.types["No mask"] if name == "No mask" else mask_distributions(REGISTRY)[name]


def monte_carlo_exposure_model(case):
    number, presence = number_and_presence(case["infected"])
    infected = mc.InfectedPopulation(
        data_registry=REGISTRY, number=number, presence=presence,
        virus=virus_distributions(REGISTRY)[case["infected"]["virus"]],
        mask=mc_mask(case["infected"]["mask"]),
        activity=activity_distributions(REGISTRY)[case["infected"]["activity"]],
        expiration=virus_validator.build_expiration(REGISTRY, case["infected"]["expiration"]),
        host_immunity=case["infected"]["hostImmunity"])
    concentration = mc.ConcentrationModel(
        data_registry=REGISTRY, room=room(case["room"]), ventilation=ventilation(case["ventilation"]),
        infected=infected, evaporation_factor=case["evaporationFactor"], short_range=())
    exposed = mc.Population(
        number=int(case["exposed"]["number"]), presence=interval(case["exposed"]["presence"]),
        activity=activity_distributions(REGISTRY)[case["exposed"]["activity"]],
        mask=mc_mask(case["exposed"]["mask"]), host_immunity=case["exposed"]["hostImmunity"])
    return mc.ExposureModel(data_registry=REGISTRY, concentration_model=(concentration,), exposed=exposed,
                            geographical_data=cases(case))


# ---------------------------------------------------------------- evaluating a built model

def as_list(x):
    return [float(v) for v in np.atleast_1d(np.asarray(x, dtype=float))]


def mean(x):
    return float(np.mean(x))


def probability_from_dose(model, dose):
    virus = model.virus
    infectious_dose = (1 / np.log(2)) * virus.infectious_dose
    return (1 - np.exp(-((dose * (1 - model.exposed.host_immunity)) /
                         (infectious_dose * virus.transmissibility_factor)))) * 100


def evaluate(model, times, reduce):
    """reduce is float() for the deterministic twin and the sample mean for Monte Carlo."""
    c_model = model.concentration_model[0]
    doses = [model.long_range_deposited_exposure_between_bounds(0., float(t)) for t in times]
    return {
        "stateChangeTimes": [float(t) for t in c_model.state_change_times()],
        "airExchange": [float(c_model.ventilation.air_exchange(c_model.room, float(t))) for t in times],
        "removalRate": [reduce(c_model.removal_rate(float(t))) for t in times],
        "concentration": [reduce(model.long_range_concentration(float(t))) for t in times],
        "cumulativeDose": [reduce(d) for d in doses],
        "probability": [reduce(probability_from_dose(model, d)) for d in doses],
        "emissionRatePerPerson": reduce(c_model.infected.emission_rate_per_person_when_present()),
        "depositedExposure": reduce(model.deposited_exposure()),
        "infectionProbability": reduce(model.individual_infection_probability()),
        "expectedNewCases": reduce(model.expected_new_cases()),
        "reproductionNumber": attempt(lambda: reduce(model.reproduction_number())),
        "totalProbabilityRule": attempt(lambda: reduce(model.total_probability_rule())),
    }


def attempt(compute):
    """
    None where CAiMIRA 4.19.0 cannot answer: total_probability_rule is not implemented for a piecewise
    infected occupancy, and reproduction_number fails for it (its nested replace sets the number before
    the presence, and the population refuses a number with no presence).
    """
    try:
        return compute()
    except (NotImplementedError, TypeError):
        return None


SCALARS = ["emissionRatePerPerson", "depositedExposure", "infectionProbability", "expectedNewCases",
           "reproductionNumber", "totalProbabilityRule"]
SERIES = ["concentration", "cumulativeDose", "probability", "removalRate"]


def monte_carlo_run(case, size, seed):
    np.random.seed(seed)
    model = monte_carlo_exposure_model(case).build_model(size)
    return evaluate(model, case["times"], mean)


def vector(x):
    """A sampled parameter as a list, or the one number when it was not sampled, or None."""
    if x is None:
        return None
    if np.isscalar(x):
        return float(x)
    return as_list(x)


def recorded_samples_run(case, size, seed):
    """
    Builds the Monte Carlo model once with a few samples and records both the sampled parameter values
    and what CAiMIRA computes from them, so the Swift port can be checked on the same numbers.
    """
    np.random.seed(seed)
    model = monte_carlo_exposure_model(case).build_model(size)
    infected = model.concentration_model[0].infected
    exposed = model.exposed
    outputs = evaluate(model, case["times"], mean)
    outputs["infectionProbabilityPerSample"] = as_list(model.individual_infection_probability())
    outputs["depositedExposurePerSample"] = as_list(model.deposited_exposure())
    return {
        "sampleSize": size,
        "seed": seed,
        "samples": {
            "infected": {
                "viralLoadInSputum": vector(infected.virus.viral_load_in_sputum),
                "infectiousDose": vector(infected.virus.infectious_dose),
                "viableToRNARatio": vector(infected.virus.viable_to_RNA_ratio),
                "inhalationRate": vector(infected.activity.inhalation_rate),
                "exhalationRate": vector(infected.activity.exhalation_rate),
                "maskInhale": vector(infected.mask.η_inhale),
                "maskExhale": vector(infected.mask.η_exhale),
                "diameter": vector(infected.expiration.diameter),
                "cn": float(infected.expiration.cn),
            },
            "exposed": {
                "inhalationRate": vector(exposed.activity.inhalation_rate),
                "exhalationRate": vector(exposed.activity.exhalation_rate),
                "maskInhale": vector(exposed.mask.η_inhale),
                "maskExhale": vector(exposed.mask.η_exhale),
            },
        },
        **outputs,
    }


def relative_spread(runs, key):
    """The largest relative standard deviation over seeds, of a scalar or of each point of a series."""
    if any(r[key] is None for r in runs):
        return 0.0
    values = np.array([r[key] for r in runs], dtype=float)
    if values.ndim == 1:
        values = values[:, None]
    spread = 0.0
    for column in values.T:
        m = column.mean()
        if m <= 0:
            continue
        spread = max(spread, float(column.std(ddof=1) / m))
    return spread


# ---------------------------------------------------------------- the cases

def always():
    return {"specific": [[0.0, 24.0]]}


def hours(*pairs):
    return {"specific": [[float(a), float(b)] for a, b in pairs]}


def constant_temp(kelvin):
    return {"transitionTimes": [0.0, 24.0], "values": [float(kelvin)]}


def form_case(name, description, raw):
    """A case from CAiMIRA's own form: the inputs are read back from the model the form builds."""
    form = virus_validator.VirusFormData.from_dict(raw, REGISTRY)
    room_model = form.initialize_room()
    activity = str(REGISTRY.population_scenario_activity[form.activity_type]["activity"])
    expiration = dict(REGISTRY.population_scenario_activity[form.activity_type]["expiration"])
    mask = form.mask_type if form.mask_wearing_option == "mask_on" else "No mask"
    case = {
        "name": name,
        "description": description,
        "room": {"volume": float(room_model.volume), "humidity": float(room_model.humidity),
                 "insideTemp": piecewise_desc(room_model.inside_temp)},
        "ventilation": ventilation_desc(form.ventilation()),
        "infected": {"number": int(form.infected_people), "presence": interval_desc(form.infected_present_interval()),
                     "activity": activity, "expiration": expiration,
                     "deterministicExpiration": max(expiration, key=expiration.get), "mask": mask,
                     "virus": form.virus_type, "hostImmunity": 0.0},
        "exposed": {"number": int(form.total_people - form.infected_people),
                    "presence": interval_desc(form.exposed_present_interval()),
                    "activity": activity, "mask": mask, "hostImmunity": 0.0},
        "evaporationFactor": 0.3,
        "times": [8.0, 8.5, 9.0, 10.0, 11.0, 12.0, 12.5, 13.0, 13.5, 15.0, 17.5, 18.0],
        "form": {k: (v if not isinstance(v, float) or np.isfinite(v) else None) for k, v in raw.items()},
    }
    # Self check: the model the form builds and the one rebuilt from the description agree on the
    # deterministic parts (state changes and air exchange).
    np.random.seed(SEED)
    built = form.build_model(sample_size=10).exposure_models[0]
    np.random.seed(SEED)
    rebuilt = monte_carlo_exposure_model(case).build_model(10)
    assert built.concentration_model[0].state_change_times() == rebuilt.concentration_model[0].state_change_times()
    for t in case["times"]:
        a = built.concentration_model[0].ventilation.air_exchange(built.room, t)
        b = rebuilt.concentration_model[0].ventilation.air_exchange(rebuilt.room, t)
        assert np.allclose(a, b), (t, a, b)
    assert built.exposed.presence == rebuilt.exposed.presence
    assert built.concentration_model[0].infected.presence == rebuilt.concentration_model[0].infected.presence
    return case


def form_defaults_raw():
    raw = {k: v for k, v in DEFAULTS.items() if v is not NO_DEFAULT}
    raw.update({
        "calculator_version": VERSION,
        "inside_temp": 293.0,
        "location_latitude": 46.20833,
        "location_longitude": 6.14275,
        "location_name": "Geneva",
        "room_number": "1",
        "simulation_name": "Form defaults",
        "total_people": 10,
        "volume_type": "room_volume_explicit",
        "room_volume": 75.0,
    })
    return raw


def all_cases():
    cases_list = []
    cases_list.append(form_case(
        "form-defaults",
        "CAiMIRA's form with the values of validators/defaults.py. The fields without a default (version, "
        "location, room number, name, total people, volume type) take the values of the test baseline form, "
        "and the room volume is 75 m3 instead of the 0 placeholder. No ventilation besides the 0.25 ACH infiltration.",
        form_defaults_raw()))
    cases_list.append(form_case(
        "form-baseline",
        "CAiMIRA's own baseline form (virus_validator.baseline_raw_form_data): a 75 m3 office in Geneva in "
        "January with one sliding window open all day, ten people, lunch and four coffee breaks.",
        virus_validator.baseline_raw_form_data()))

    cases_list.append({
        "name": "small-office-no-ventilation",
        "description": "30 m3 office, no ventilation at all, two seated people speaking, Type I masks on both.",
        "room": {"volume": 30.0, "humidity": 0.5, "insideTemp": constant_temp(293.0)},
        "ventilation": [{"kind": "airChange", "active": always(), "airExchange": 0.0}],
        "infected": {"number": 1, "presence": hours((9, 12), (13, 17)), "activity": "Seated",
                     "expiration": "Speaking", "mask": "Type I", "virus": "SARS_CoV_2", "hostImmunity": 0.0},
        "exposed": {"number": 1, "presence": hours((8.5, 12.5), (13.5, 17.5)), "activity": "Seated",
                    "mask": "Type I", "hostImmunity": 0.0},
        "evaporationFactor": 0.3,
        "times": [8.0, 8.5, 9.0, 9.5, 10.0, 11.0, 12.0, 12.5, 13.0, 15.0, 17.0, 18.0],
    })
    cases_list.append({
        "name": "classroom-ach-1",
        "description": "160 m3 classroom at one air change per hour, a teacher speaking in light activity, "
                       "nineteen seated pupils, no masks, 30 percent humidity.",
        "room": {"volume": 160.0, "humidity": 0.3, "insideTemp": constant_temp(293.0)},
        "ventilation": [{"kind": "airChange", "active": always(), "airExchange": 1.0}],
        "infected": {"number": 1, "presence": hours((8, 10), (10.5, 12)), "activity": "Light activity",
                     "expiration": "Speaking", "mask": "No mask", "virus": "SARS_CoV_2_ALPHA", "hostImmunity": 0.0},
        "exposed": {"number": 19, "presence": hours((8, 10), (10.5, 12)), "activity": "Seated",
                    "mask": "No mask", "hostImmunity": 0.0},
        "evaporationFactor": 0.3,
        "times": [7.5, 8.0, 8.25, 9.0, 10.0, 10.25, 10.5, 11.0, 11.5, 12.0, 12.5, 14.0],
    })
    cases_list.append({
        "name": "meeting-ach-3",
        "description": "60 m3 meeting room at three air changes per hour while the ventilation runs (08 to 18), "
                       "a small meeting of four with cloth masks, one infected speaking a third of the time.",
        "room": {"volume": 60.0, "humidity": 0.5, "insideTemp": constant_temp(295.0)},
        "ventilation": [{"kind": "airChange", "active": hours((8, 18)), "airExchange": 3.0},
                        {"kind": "airChange", "active": always(), "airExchange": 0.25}],
        "infected": {"number": 1, "presence": hours((14, 16.5)), "activity": "Seated",
                     "expiration": {"Speaking": 1, "Breathing": 3}, "deterministicExpiration": "Breathing", "mask": "Cloth", "virus": "SARS_CoV_2_DELTA",
                     "hostImmunity": 0.0},
        "exposed": {"number": 3, "presence": hours((14, 16.5)), "activity": "Seated",
                    "mask": "Cloth", "hostImmunity": 0.0},
        "evaporationFactor": 0.3,
        "times": [13.5, 14.0, 14.25, 14.5, 15.0, 15.5, 16.0, 16.5, 17.0, 18.0, 18.5, 20.0],
    })
    cases_list.append({
        "name": "gym-ach-6",
        "description": "300 m3 gym at six air changes per hour, two infected in heavy exercise breathing, "
                       "28 exposed, a warm room at 298 K.",
        "room": {"volume": 300.0, "humidity": 0.5, "insideTemp": constant_temp(298.0)},
        "ventilation": [{"kind": "airChange", "active": always(), "airExchange": 6.0}],
        "infected": {"number": 2, "presence": hours((18, 19)), "activity": "Heavy exercise",
                     "expiration": "Breathing", "mask": "No mask", "virus": "SARS_CoV_2_ALPHA", "hostImmunity": 0.0},
        "exposed": {"number": 28, "presence": hours((18, 19)), "activity": "Heavy exercise",
                    "mask": "No mask", "hostImmunity": 0.0},
        "evaporationFactor": 0.3,
        "times": [17.5, 18.0, 18.05, 18.1, 18.2, 18.3, 18.5, 18.75, 19.0, 19.1, 19.5, 20.0],
    })
    cases_list.append({
        "name": "lab-mechanical-flow",
        "description": "120 m3 lab with mechanical ventilation supplying 500 m3/h from 07 to 19 plus infiltration, "
                       "light activity, half speaking half breathing, Type I masks, a vaccinated exposed group.",
        "room": {"volume": 120.0, "humidity": 0.3, "insideTemp": constant_temp(293.0)},
        "ventilation": [{"kind": "hvacMechanical", "active": hours((7, 19)), "flow": 500.0},
                        {"kind": "airChange", "active": always(), "airExchange": 0.25}],
        "infected": {"number": 1, "presence": hours((9, 12.5), (13.5, 18)), "activity": "Light activity",
                     "expiration": {"Speaking": 1, "Breathing": 1}, "deterministicExpiration": "Speaking", "mask": "Type I", "virus": "SARS_CoV_2",
                     "hostImmunity": 0.0},
        "exposed": {"number": 5, "presence": hours((9, 12.5), (13.5, 18)), "activity": "Light activity",
                    "mask": "Type I", "hostImmunity": 0.589293},
        "evaporationFactor": 0.3,
        "times": [8.0, 9.0, 9.5, 10.5, 12.0, 12.5, 13.0, 13.5, 15.0, 18.0, 19.0, 20.0],
    })
    cases_list.append({
        "name": "window-cold-day",
        "description": "75 m3 room with one 1.6 m sliding window opened 0.6 m during 09 to 10 and 13 to 14, "
                       "a cold outside that warms through the day, plus infiltration; standing and shouting.",
        "room": {"volume": 75.0, "humidity": 0.4, "insideTemp": constant_temp(293.0)},
        "ventilation": [{"kind": "slidingWindow", "active": hours((9, 10), (13, 14)),
                         "outsideTemp": {"transitionTimes": [0.0, 8.0, 14.0, 24.0], "values": [273.15, 278.15, 281.15]},
                         "windowHeight": 1.6, "openingLength": 0.6, "numberOfWindows": 1},
                        {"kind": "airChange", "active": always(), "airExchange": 0.25}],
        "infected": {"number": 1, "presence": hours((8.5, 12), (13, 16)), "activity": "Standing",
                     "expiration": "Shouting", "mask": "No mask", "virus": "SARS_CoV_2_GAMMA", "hostImmunity": 0.0},
        "exposed": {"number": 6, "presence": hours((8.5, 12), (13, 16)), "activity": "Standing",
                    "mask": "No mask", "hostImmunity": 0.0},
        "evaporationFactor": 0.3,
        "times": [8.0, 8.5, 9.0, 9.5, 10.0, 11.0, 12.0, 13.0, 13.5, 14.0, 15.0, 16.0],
    })
    cases_list.append({
        "name": "hinged-window-periodic",
        "description": "50 m3 room with two hinged windows 1.2 m high and 0.8 m wide opened 0.3 m for 15 minutes "
                       "every hour from 08:00, a mild outside, plus infiltration; seated and speaking.",
        "room": {"volume": 50.0, "humidity": 0.5, "insideTemp": constant_temp(294.0)},
        "ventilation": [{"kind": "hingedWindow", "active": {"periodic": {"period": 60.0, "duration": 15.0, "start": 8.0}},
                         "outsideTemp": constant_temp(285.15), "windowHeight": 1.2, "openingLength": 0.3,
                         "windowWidth": 0.8, "numberOfWindows": 2},
                        {"kind": "airChange", "active": always(), "airExchange": 0.25}],
        "infected": {"number": 1, "presence": hours((9, 12)), "activity": "Seated",
                     "expiration": "Speaking", "mask": "No mask", "virus": "SARS_CoV_2", "hostImmunity": 0.0},
        "exposed": {"number": 2, "presence": hours((9, 12)), "activity": "Seated",
                    "mask": "No mask", "hostImmunity": 0.0},
        "evaporationFactor": 0.3,
        "times": [8.5, 9.0, 9.1, 9.25, 9.5, 10.0, 10.25, 10.5, 11.0, 11.25, 12.0, 12.5],
    })
    cases_list.append({
        "name": "hepa-unit",
        "description": "50 m3 waiting room with a HEPA unit moving 250 m3/h and infiltration, Omicron, "
                       "a seated infected speaking, four exposed, half immune.",
        "room": {"volume": 50.0, "humidity": 0.5, "insideTemp": constant_temp(293.0)},
        "ventilation": [{"kind": "hepaFilter", "active": always(), "flow": 250.0},
                        {"kind": "airChange", "active": always(), "airExchange": 0.25}],
        "infected": {"number": 1, "presence": hours((10, 12)), "activity": "Seated",
                     "expiration": "Speaking", "mask": "No mask", "virus": "SARS_CoV_2_OMICRON", "hostImmunity": 0.0},
        "exposed": {"number": 4, "presence": hours((10, 12)), "activity": "Seated",
                    "mask": "No mask", "hostImmunity": 0.5},
        "evaporationFactor": 0.3,
        "cases": {"geographicPopulation": 100000, "geographicCases": 68, "ascertainmentBias": 5},
        "times": [9.5, 10.0, 10.1, 10.25, 10.5, 11.0, 11.5, 12.0, 12.1, 12.5, 13.0, 14.0],
    })
    cases_list.append({
        "name": "varying-temperature-and-occupancy",
        "description": "90 m3 room whose temperature rises at noon, dry air, two air changes per hour, two "
                       "infected in the morning and one in the afternoon (a piecewise occupancy), exposed all day.",
        "room": {"volume": 90.0, "humidity": 0.3,
                 "insideTemp": {"transitionTimes": [0.0, 12.0, 24.0], "values": [291.0, 296.0]}},
        "ventilation": [{"kind": "airChange", "active": always(), "airExchange": 2.0}],
        "infected": {"number": {"transitionTimes": [9.0, 12.0, 13.0, 17.0], "values": [2, 0, 1]},
                     "activity": "Standing", "expiration": "Breathing", "mask": "No mask", "virus": "SARS_CoV_2_BETA",
                     "hostImmunity": 0.0},
        "exposed": {"number": 7, "presence": hours((9, 17)), "activity": "Standing",
                    "mask": "No mask", "hostImmunity": 0.0},
        "evaporationFactor": 0.3,
        "times": [8.5, 9.0, 9.5, 10.0, 11.0, 12.0, 12.5, 13.0, 13.5, 15.0, 17.0, 18.0],
    })
    return cases_list


# ---------------------------------------------------------------- main

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--probe", action="store_true", help="print the Monte Carlo spread, write nothing")
    parser.add_argument("--only", help="one case name")
    parser.add_argument("--reference-samples", type=int, default=REFERENCE_SAMPLES)
    parser.add_argument("--test-samples", type=int, default=TEST_SAMPLES)
    parser.add_argument("--cases-file", help="a JSON list of extra cases in the same shape (the owner's rooms, kept out of the repository)")
    args = parser.parse_args()

    cases = all_cases()
    if args.cases_file:
        with open(args.cases_file) as handle:
            cases += json.load(handle)
    for case in cases:
        if args.only and case["name"] != args.only:
            continue
        deterministic = evaluate(deterministic_exposure_model(case), case["times"], float)
        runs = [monte_carlo_run(case, args.test_samples, SEED + 1 + k) for k in range(SPREAD_SEEDS)]
        spread = {key: relative_spread(runs, key) for key in SCALARS + SERIES}
        print(f"{case['name']}: P(I) {deterministic['infectionProbability']:.4f} percent deterministic; "
              f"Monte Carlo spread at {args.test_samples} samples: " +
              ", ".join(f"{k} {v*100:.2f}%" for k, v in spread.items()), flush=True)
        if args.probe:
            continue
        reference = monte_carlo_run(case, args.reference_samples, SEED)
        reference_spread = {k: v * np.sqrt(args.test_samples / args.reference_samples) for k, v in spread.items()}
        tolerance = {k: max(0.05, SIGMAS * (spread[k] + reference_spread[k])) for k in spread}
        fixture = {
            "caimiraVersion": VERSION,
            "generatedBy": "Scripts/caimira-oracle/make_fixtures.py",
            "name": case["name"],
            "description": case["description"],
            "inputs": {k: v for k, v in case.items() if k not in ("name", "description")},
            "deterministic": deterministic,
            "monteCarlo": {
                "referenceSampleSize": args.reference_samples,
                "seed": SEED,
                "testSampleSize": args.test_samples,
                "relativeSpreadAtTestSampleSize": spread,
                "relativeTolerance": tolerance,
                **reference,
            },
            "recordedSamples": recorded_samples_run(case, RECORDED_SAMPLES, SEED),
        }
        os.makedirs(OUT_DIR, exist_ok=True)
        path = os.path.join(OUT_DIR, case["name"] + ".json")
        with open(path, "w") as f:
            json.dump(fixture, f, indent=1)
            f.write("\n")
        print(f"  wrote {path}", flush=True)


if __name__ == "__main__":
    main()
