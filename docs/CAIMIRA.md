# CAiMIRA in Swift: the airborne risk model

CAiMIRA (CERN Airborne Model for Indoor Risk Assessment, formerly CARA) is CERN's open model of airborne infection
risk in a room: a well-mixed mass balance of virus in the air (emission against ventilation, settling and
inactivation), a short-range jet for face to face, an exponential dose response, all sampled over uncertain biology.
Authors: Andre Henriques and the CAiMIRA team at CERN (A. Henriques et al., "Modelling airborne transmission of
SARS-CoV-2 using CARA", Interface Focus 2022, https://doi.org/10.1098/rsfs.2021.0076; CERN-OPEN-2021-004).
Repository: https://gitlab.cern.ch/caimira/caimira. Documentation: https://caimira.docs.cern.ch/.

License: Apache License, Version 2.0. Copyright 2020 CERN. The app carries the full license text
(`Resources/CAiMIRA-LICENSE.txt`: CERN's own LICENSE of 4.19.0, then the full Apache License 2.0 text) and the
attribution (`AcknowledgementsText.caimiraNotice`), Settings, Acknowledgements. CAiMIRA 4.19.0 has no NOTICE file
(checked on CERN's GitLab, 2026-11-15), so there is no NOTICE text to carry (Apache 4(d)). The Swift is a port
written from its code, which is a Derivative Work under the license, so each `Risk/Caimira*.swift` file starts with
a header that says so and that it was changed (Apache 4(b), 4(c)); the changes are listed below. The fixtures are
numbers it computed.

The owner's words (2026-10-19): "use models properly", "run locally on the devices". So the whole model is ported,
not a subset, and every piece is checked against the real package.

## What is ported (part 1, task 84a) and where

Everything lives in `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Risk/` under the `Caimira` namespace.
Each Swift type's doc comment names the CAiMIRA class it mirrors (all in `caimira.calculator.models.models` unless
said otherwise), so a reader can hold both side by side.

| Swift (`Caimira.`) | CAiMIRA | File |
|---|---|---|
| `VectorisedFloat` | `_VectorisedFloat` (one number or one per sample, NumPy broadcasting) | CaimiraVectorised.swift |
| `Interval`, `SpecificInterval`, `PeriodicInterval`, `PiecewiseConstant`, `IntPiecewiseConstant` | the same names | CaimiraIntervals.swift |
| `Data` | `DataRegistry` (the constants the long-range model reads) | CaimiraData.swift |
| `Room`, `VentilationModel`, `AirChange`, `HVACMechanical`, `HEPAFilter`, `CustomVentilation`, `MultipleVentilation`, `WindowOpening`, `SlidingWindow`, `HingedWindow` | `Room`, `_VentilationBase` and its subclasses | CaimiraRoomAndVentilation.swift |
| `Virus` (with `types`), `Mask` (with `types`), `Particle` | `Virus` and `SARSCoV2`, `Mask`, `Particle` | CaimiraVirusMaskParticle.swift |
| `ExpirationModel`, `Expiration`, `MultipleExpiration`, `Activity` | `_ExpirationBase`, `Expiration`, `MultipleExpiration`, `Activity` | CaimiraExpirationActivity.swift |
| `Occupancy`, `PopulationModel`, `SimplePopulation`, `Population`, `InfectedPopulation` (with `Emission`) | `SimplePopulation`, `Population`, `InfectedPopulation` and `EmittingPopulation` | CaimiraPopulations.swift |
| `Cases` | `Cases` (the binomial of scipy's `binom.pmf` through log-gamma) | CaimiraCases.swift |
| `ConcentrationModel` | `_ConcentrationModelBase` and `ConcentrationModel` | CaimiraConcentrationModel.swift |
| `ExposureModel` | `ExposureModel` (long-range part) | CaimiraExposureModel.swift |
| `SeededGenerator`, `SampleableDistribution`, `Normal`, `Uniform`, `LogNormal`, `Custom`, `LogCustom`, `CustomKernel`, `LogCustomKernel`, `Sampleable` | `monte_carlo.sampleable` | CaimiraSampleable.swift |
| `MonteCarlo.*` (Room, Virus, Mask, Expiration, Activity, Population, InfectedPopulation, ConcentrationModel, ExposureModel with `build`), `BLOModel`, `activityDistributions`, `virusDistributions`, `maskDistributions`, `expirationDistribution`, `blendedExpiration` | `monte_carlo.models` (generated classes) and `monte_carlo.data`, plus `virus_validator.build_expiration` | CaimiraMonteCarlo.swift |

Three places read differently from the Python, on purpose:

| Where | CAiMIRA | The port |
|---|---|---|
| The concentration recursion | `method_cache` per instance, computed on demand | the value at every state change is computed once, at the first question, and kept; the same recursion, the same numbers |
| `InfectedPopulation` and `EmittingPopulation` | two subclasses | one struct with an `Emission` (a way of breathing, or a known rate per person) |
| `ExposureModel` with a `MultipleExpiration` | fails (its check reads `expiration.diameter`, which a blend has not got) | the check reads `particle.diameter`, so a blend is accepted; the fixtures' deterministic twins of blended cases still use one preset, so they match CAiMIRA |

Two things CAiMIRA 4.19.0 cannot answer for a varying infected number (an `IntPiecewiseConstant`): the total
probability rule is not implemented (the port throws `ModelError.notImplemented`, as CAiMIRA raises), and the
reproduction number fails inside its nested replace (the port computes it as the code intends: one infected over the
same presence). The fixture records null for both.

## The CO2 fit and the screen (2026-10-31)
`Caimira.CO2DataModel` (CaimiraCO2Fit.swift) is `CO2DataModel` and `CO2ConcentrationModel`, with SciPy's bounded Powell
ported step for step. `CO2AirRules` (Sensors/CO2SessionAir.swift) runs it on a finished reading's kept minutes, and the
Fresh air section of a past reading (Air exchange since build 84) shows the answer. The estimate is saved in `co2-sessions.json` as `air`.

Checked against the real package by `Scripts/caimira-oracle/make_co2_fixtures.py`: eight made up curves (the curve to 1e-9,
the fit to 1 percent), and the risk recipe at a million samples against a seeded 5,000 (5 percent).

| Where the app differs from CAiMIRA | Why |
|---|---|
| The curve starts from the first kept reading (`startConcentration`) | CAiMIRA starts from outdoor air, which a room with breath in it isn't. Checked on made up curves with known answers, not against the package, which has no such option |
| No number when the kept readings swing under 100 ppm (`minimumSwingPPM`), read through a running median of 5 | A flat line gives breathing over air, not the two apart, and the fit stays near its starting guess of 1 |
| "Doesn't fit" when the exhalation or the misfit is out of range (`fitsTheReadings`) | CAiMIRA reports whatever it finds |
| No number when the air change isn't pinned down (`airChangesArePinnedDown`) | A steady rise with the same people fits many pairs of breathing and air equally well, so CAiMIRA's answer is whichever its search stopped at |

### When the air change is pinned down
Written down before any curve was measured against it, and not changed after. Each fitted air change is held at half and at
double its value, and the other fitted values are searched again. If the readings can't tell that answer from the fitted one
at either end, the reading is refused with the same words as a flat one.

| Choice | What | Why |
|---|---|---|
| The margin | 30 ppm plus 3 percent of the kept readings' average | That is the sensor's stated error. Two curves closer than it are curves the sensor doesn't promise to tell apart. It isn't drawn from any room |
| What is compared | The square root of (held misfit squared minus best misfit squared), both root mean square | Noise adds to a misfit in squares. A plain difference shrinks as noise grows, so noise alone would refuse a good reading, and one odd reading would hide the gap. This is the distance between the two curves, about the same with or without noise |
| Both ends | Both half and double must clear the margin | A range with one open end is not a number |
| After the fit check | A fit that already doesn't match keeps its own answer, "doesn't fit" | There is no number to doubt, and it tells the person something different |
| The swing | `minimumSwingPPM` is measured on a running median of 5 kept readings | One odd reading isn't a change in the room's air |

The margin is the whole stated error, not a share of it, though part of that error is a steady offset that wouldn't hide the
shape of a curve. That can refuse a reading that could have given a number. The owner's finding was a number the data couldn't
support, so this errs toward no number. The misfit is over all the kept readings, so a long steady stretch can dilute a short
decay and refuse it too. Neither has been measured on held-out buildings.

These limits come from the sensor's stated error and CAiMIRA's breathing range, not from any measured room. They have not
been measured on held-out buildings yet. The risk is one infected person, seated, talking a third of the time, no masks,
original virus, shared room air only.

## How the output is shown, and why
CERN says the model is for comparing situations, and that its absolute risk is uncertain. So fresh air (air changes an
hour) stays visible, with a footer naming the model. Since build 105 (the owner's choice Y, 2026-11-28) the infection
estimate is a section headed "Infection estimate (beta)" with one white value row, "One other person catching it", whose
value is a band (fewer than 1 in 100, 1 to 5, 5 to 20, more than 20 in 100), never a precise percent, no color, no "safe"
or "low risk". Right under it the footer says what the band means, that a low number doesn't mean no risk, that it can't
tell whether the room is safe and that it isn't medical advice, then the CERN line. A row, About This Estimate, opens a
page of its own (`AboutThisEstimateView`) with what it assumes and leaves out, CERN's own disclaimers, how the app
differs, the citation, the two links and the CAiMIRA license (the owner: "CAiMIRA background information on the model
can be in a separate page"). Until build 104 it was a group that started closed and held all of that. The exact percent stays in `co2-sessions.json`
and the flight recorder. When the fit doesn't match the readings there is no estimate and no group.

An air cleaner removes particles but not CO2, so the fit can't see the air it cleans. When the person turns on "An air
cleaner was running" (`airCleanerRunning` on `CO2SessionAir`, saved in `co2-sessions.json`, absent in older files), the
fit still runs and fresh air still shows, with a line saying the number leaves out what the cleaner removes. The
infection estimate isn't worked out (`infectionRiskPercent` is nil) and the group doesn't appear: fitted air alone would
overstate the risk by an unknown amount. The footer also asks for a closed-off room, because the fit takes the scan's
size as all the air.

The answer sits directly under the chart (build 78): "About 2.7 air changes an hour", then "A room's worth of fresh air
about every 22 minutes." That line is arithmetic on the fit's numbers and nothing more: 60 over the air changes. Since
build 79 it leaves out the liters a second and the share for each person (the owner: "The liters per second isn't
relevant"); with no fresh air at all the headline stands alone. No verdict, no colour, no check mark (the wind mark is
grey, since only what can be tapped is in the tint). With a change of air each number names its times. The CERN footer
stays directly under it, and the infection estimate stays last, below the form. Exact values,
`litersPerSecond` among them, stay in the file. Build 105 (the owner's choice B, 2026-11-28, after "this is formatted horribly" about the loose grey lines): the
answer is two white label and value rows, Air exchange and Air coming in (for example "880 ppm CO2, mostly from other
rooms"), and every sentence about it (where it came from, how often a room's worth of air comes in, what was left out,
the air cleaner, a rough room size) is one grey paragraph under them (`AirExchangeText.answerRows`, `footer`). The
Airflow tab of Review in 3D shows the same. The one-sensor note went: the Air coming in row says it. The chart's dashed
outdoor line is 420 ppm, the level the Air coming in row compares with (until build 104 CAiMIRA's own 440).

The Airflow tab of Review in 3D (build 79) shows the same lines for the room's newest stopped reading whose numbers fit
(`CO2AirRules.newestAnswer`), with the same CERN footer and a "View CO2 reading" link that opens it. A room without one
shows nothing about CO2 there. The number stays out of the 3D legend.

The fit's guards live in one place, `CO2AirRules.whyNot`, which the fit, the form, the past reading's row and the running
page's coach all use: no scan, too short, too few readings, CO2 barely moved. With no scan the coach says to scan the room first, at any time, because no arranging of people can give a number without the room's size. When it refuses whoever was in the room, one
plain line takes the place of the form. The screens promise `CO2AirRules.promisedMinutes`, 40: the fit's half hour of kept
minutes takes at least 36 from the start (the settle, then 31 whole minutes), and the rest is room for a reading's seconds
and a lost minute or so, so someone who stops at the promised time isn't turned away for being too short. A real physical
change the person logged on one door or window inside the reading starts in the form, marked "From this room's log"
(`CO2AirPrefill`), except one that would leave fewer readings beside it than one number needs. The room form's All doors,
All windows and heating answers are never prefilled, because they're stamped when the form is saved, and neither is a
change to or from "does not open". People at the start isn't prefilled.

The infection estimate goes with a stale answer: when the form no longer matches, the air cleaner was turned on, or the room
was scanned again to a new size, the group disappears until the number is worked out again.

## Two rules added to the fit (build 78, the review of the CO2 screens)

These are the app's own, not CAiMIRA's.

**Every marked stretch needs its readings.** `estimate` refuses (`airChangesTooClose`) when a change of air leaves a stretch
with fewer than `readingsPerFittedValue` (6) kept readings, or too few in all for the numbers it asks for. Before, the fit
could print a number from three readings. The fall question's window answer isn't offered where it would do this.

**A fall that levels off high is doubted.** After everyone has left, the model's curve falls to outdoor air (about 440 ppm),
so if someone actually stayed the fit still draws a fall and reports too little air: on CO2 following 800 + 600e^-t, about
half the true air change, passing the misfit and pinned-down checks. So the last stretch of 0 people, after the last change
of air, is fitted again on its own terms, level + size x e^(-rate x t), with the level free. If the level sits well above
outdoor air and the readings really say so, `fitsTheReadings` is false, `levelsOffAtPPM` is saved, no number or estimate
shows, and the screen says someone may still have been there.

| Judgment call | Value | Why |
|---|---|---|
| Margin above outdoor air | 2 x the sensor's stated error at that level (about 90 ppm at 500) | A sensor reading 50 to 70 ppm high must pass |
| How much better the free level must fit | At least 5 ppm of curve, and 2 x what's left over after it | A level no better supported than outdoor air says nothing, as on a fall too short to show it |
| Readings needed | 18: 6 for each of level, size and rate | The fit's own count per number |
| CO2 must fall by | 100 ppm, the fit's own swing | A flat stretch has no fall to read |

None was set from a room, and none has been measured on held-out buildings. A room next to a space with high CO2 could level
off high with nobody in it, which is why the words say "may". On this path `exhalationRate` is saved as 0, since there's no
breath in those minutes to find; the risk model never reads it.

CERN's fitting report, doi 10.17181/CERN.US5U.4OJ4, has not been read, because its site blocks automated readers. So the
fit's limits (`CO2AirRules`) aren't checked against it.

## The free-background method takes over the screen (task b85j, 2026-11-06)

The owner (2026-11-06): "Yes, build it." The CO2 fit above holds the incoming air at 440.44 ppm and starts every curve
there, so a closed house that never falls below 850 ppm can only be explained by too little air exchange (the research
report `reports/CO2 air change estimation methods.md`). The fresh air on the screens now comes from the free-background
method in `Sensors/AirExchange/` (the fall after people left, the background free, with its own screening and minimum
data; the whole reading with the people when no fall gives a rate), saved as `air.exchange`. This CAiMIRA fit still
runs on every Work Out, is saved as `air.estimate`, and stays in the export and in Settings > Diagnostics for comparison
with the published tool. On made-up rooms that air out to 410 to 440 ppm the two agree within 15 percent; in a closed
house this fit reads a quarter to a half of the true rate (the task's report has the tables).

What `fitsTheReadings` (the 60 ppm margin above) gates now: nothing on a screen for a reading worked out since task
b85j. The owner (2026-11-06): with no rate from the new method the page and the past row say its reason, never this
fit's number, which stays in the export and Diagnostics. The infection estimate in the beta section is CAiMIRA's
Monte Carlo with the new rate, only when the incoming air is outdoor-like, since CAiMIRA takes the incoming air as
free of virus ("use the new rate if they are used in the same way"); with house air there is no estimate on the
screen, and the export says why. The time in the room comes from the form (`CO2AirExchange.visits`): each visit, from
a row with people to the row where the count drops to 0, is its own (start, end) in CAiMIRA's `SpecificInterval` for
both the infected person and the others, and the air runs at the one rate from the first arrival to the end of the
last visit, gaps included (task 97, Eli's choice "Separate visits"). CAiMIRA itself integrates the dose over every
presence interval and lets the concentration fall while nobody is in (`population_state_change_times`,
`_long_range_normed_exposure_between_bounds`; checked against its source). `CaimiraFixtureTests` already compares the
port's dose, probability and concentration with CAiMIRA 4.19.0's own output for fixtures with several presence
intervals, some different for the infected person and the others (`classroom-ach-1.json` (8, 10) and (10.5, 12),
`lab-mechanical-flow.json`, `form-baseline.json`, and `owner-room-0N.json` with the infected person at (9, 12) and
(13, 17) against the others at (8.5, 12.5) and (13.5, 17.5)); `CaimiraModelPiecesTests` has CAiMIRA's own two-visit
concentration cases. One visit is exactly the single stretch from 0 used before. With no visit during the readings
(nobody named, or the people left before the readings began) there is no estimate, and the export says nobody was in
the room (`riskLeftOut` `nobodyInTheRoom`). `riskHours` in the export is the visits' sum. The CERN line goes only with the beta section. A reading worked out before then
(fix round 2) shows no CAiMIRA number, doubt or estimate either: it asks to be worked out again, and its saved fit
stays in the export.

## Part 2 still owes
The short-range jet (`ShortRangeModel`, the dilution factor, the short-range expiration distributions and
distances, the short-range terms of `ExposureModel.concentration` and `deposited_exposure`), `ExposureModelGroup`, the
vaccine host immunity tables and the weather data (the app has its own outside temperature sources).

## How the port is checked

The oracle `Scripts/caimira-oracle/make_fixtures.py` runs the real package (version 4.19.0, installed in
`/Users/eli/Downloads/roomMapper-tools/caimira-venv`, Python 3.13) and writes one JSON per case into
`Packages/IndoorAirMapperCore/Tests/IndoorAirMapperCoreTests/Fixtures/caimira/`. Run it from the repository root:

    /Users/eli/Downloads/roomMapper-tools/caimira-venv/bin/python -I Scripts/caimira-oracle/make_fixtures.py

(`--probe` prints the Monte Carlo spread and writes nothing.) Each fixture holds the case's inputs, and three sets of
CAiMIRA's numbers at a dozen time points (the concentration, the cumulative dose, the probability of infection, the
removal rate and the air exchange) plus the totals (emission rate per person, dose, probability, expected new cases,
reproduction number, total probability rule):

| Layer | Built with | The Swift test checks | Tolerance |
|---|---|---|---|
| `deterministic` | CAiMIRA's fixed presets (`Virus.types`, `Activity.types`, `Mask.types`, `Expiration.types`) | the same presets | 1e-6 relative |
| `recordedSamples` | CAiMIRA's own 100 Monte Carlo draws, recorded with the numbers they give | the vectorised model built from those very numbers | 1e-6 relative (the arithmetic and the integration over droplet sizes, no random generator in the way) |
| `monteCarlo` | CAiMIRA's distributions at 1 000 000 samples | a seeded Swift run at 5 000 samples | per quantity: at least CAiMIRA's own 5 percent (its `test_monte_carlo_full_models.py` takes 5 percent at 500 000 samples with retries), or four standard deviations of the mean at 5 000 samples plus four of the reference, measured over sixteen seeds, where the viral load's heavy tail makes the mean wider (about 15 percent spread for the emission rate and the concentration, 2 to 4 percent for the dose and the probability) |

The random streams of NumPy and Swift differ, so the Monte Carlo layer can only agree statistically; the recorded
samples are what make the check exact. The samplers themselves are checked on their moments, as CAiMIRA's own tests do
(`CaimiraModelPiecesTests`): the breathing rates against Henriques et al. table 3, the log viral load against mean 6.22
and spread 1.80, the sampled droplet sizes against the analytic BLO volume integral.

The cases (the two forms are CAiMIRA's own; the rooms vary volume and ventilation):

| Case | Room | Ventilation | People |
|---|---|---|---|
| form-defaults | 75 m3 | none besides 0.25 ACH infiltration | CAiMIRA's form with the values of `validators/defaults.py` (the fields without a default take the test baseline's) |
| form-baseline | 75 m3, Geneva, January | one sliding window open all day, infiltration | `baseline_raw_form_data`: ten in an office, lunch, four coffee breaks |
| small-office-no-ventilation | 30 m3 | none at all | two seated, speaking, Type I masks |
| classroom-ach-1 | 160 m3 | 1 ACH | a teacher speaking, 19 pupils |
| meeting-ach-3 | 60 m3 | 3 ACH from 08 to 18, infiltration | four in cloth masks, a blend of speaking and breathing |
| gym-ach-6 | 300 m3 | 6 ACH | two infected in heavy exercise, 28 exposed |
| lab-mechanical-flow | 120 m3 | 500 m3/h from 07 to 19, infiltration | Type I masks, a vaccinated exposed group |
| window-cold-day | 75 m3 | a sliding window open two hours, a cold outside warming through the day, infiltration | standing, shouting |
| hinged-window-periodic | 50 m3 | two hinged windows 15 minutes every hour, infiltration | seated, speaking |
| hepa-unit | 50 m3 | a HEPA unit 250 m3/h, infiltration | Omicron, half immune exposed, with local incidence |
| varying-temperature-and-occupancy | 90 m3, warmer after noon | 2 ACH | two infected in the morning, one in the afternoon (a piecewise number) |

Fixtures are plain numbers. The outside temperatures of the Geneva form case are the values CAiMIRA's own weather
data gives, written as a piecewise constant; nothing else of its data files is in the repository.
