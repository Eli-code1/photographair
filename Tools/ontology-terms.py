#!/usr/bin/env python3
"""Writes IndoorAirMapper/Resources/OntologyTerms.json from the lab's ontology (lungfish.owl.ttl).

Task b102. The app keeps every LabKey list, column and saved word as it is; this file rides beside the
data and says which term of the lab's ontology each one means. Run it again whenever the ontology changes:

    python3 -I Tools/ontology-terms.py <path to lungfish.owl.ttl> [--commit <sha>] [--out <path>]

Where the ontology carries its own LabKey annotations (labkeyTable on a class, labkeyField on a
property, labkeyValue on a vocabulary value), they are used and the entry says so ("matchedBy").
Everything else follows the table below, taken from the ontology mapping of 2026-11-15. A column, field
or value mapped to None has no term on purpose (upload bookkeeping, an app detail). A term the table
names that the ontology no longer has stops the script, so a renamed term can't slip through.

Needs rdflib (already on this Mac). Writes sorted keys, two spaces, a final newline, no date, so the
same ontology always gives the same bytes.
"""

import argparse
import json
import pathlib
import sys

import rdflib
from rdflib.namespace import OWL, RDF, RDFS

LUNGFISH = rdflib.Namespace("http://example.org/lungfish#")
ONTOLOGY_IRI = rdflib.URIRef("http://example.org/lungfish")
SOURCE = "dholab/lungfish-ontology"

# The LabKey lists (SyncList in Sync/SyncRows.swift), each column the row builders write, and its term.
# "class" None: the ontology's labkeyTable decides, or the list is upload bookkeeping.
LISTS = {
    "ProjectVersions": {
        "class": None,
        "columns": {
            "projectID": "partOfRoomSurveyProject", "name": "hasProjectName", "date": "hasProjectDate",
            "site": "hasFacilityName", "investigator": "hasPersonName", "notes": "hasSurveyNotes", "sentAt": None,
        },
    },
    "RoomVersions": {
        "class": None,
        "columns": {
            "roomID": "recordedInRoomSurvey", "projectID": "partOfRoomSurveyProject", "name": "hasPreciseLocation",
            "scanStatus": None, "samplerCount": None, "ventCount": None, "folder": "hasLabFilePath",
            "roomFolder": "hasLabFilePath", "scannedAt": "hasScanCompletedAt", "sentAt": None,
            # Task b109: the room's location. The ontology has no latitude or longitude terms yet (hasPreciseLocation
            # is the room's name), so these have none until it does.
            "latitude": None, "longitude": None, "locationAccuracyMeters": None, "locationApproximate": None,
            "locationTakenAt": None,
        },
    },
    "VentVersions": {
        "class": None,
        "columns": {
            "ventID": None, "roomID": "recordedInRoomSurvey", "type": "hasVentType", "x": "hasScanPositionX",
            "y": "hasScanPositionY", "z": "hasScanPositionZ", "source": "hasVentDetectionMethod",
            "markedDuringScan": None, "widthMeters": "hasVentWidth", "heightMeters": "hasVentHeight", "sentAt": None,
            # Audit APP-13: the shipped map has it since task b111 (edited by hand); a rerun must keep it.
            "plateTiltDegrees": None,
        },
    },
    "SamplerVersions": {
        "class": "SamplerDeployment",
        "columns": {
            "samplerID": None, "roomID": "recordedInRoomSurvey", "label": "hasSamplerName", "type": "hasSamplerModel",
            "x": "hasScanPositionX", "y": "hasScanPositionY", "z": "hasScanPositionZ", "sentAt": None,
        },
    },
    "CO2Readings": {
        "class": None,
        "columns": {
            "roomID": "recordedInRoomSurvey", "sensorID": "usesCO2Monitor", "time": "hasReadingTime",
            "source": "hasReadingSource", "session": "partOfCO2Session", "co2": "hasCO2Concentration",
            "temperature": "hasAmbientTemperature", "humidity": "hasRelativeHumidity",
            "pressure": "hasBarometricPressure", "sentAt": None,
        },
    },
    "Pictures": {
        "class": None,
        "columns": {
            "sha256": "hasChecksum", "roomID": "recordedInRoomSurvey", "projectID": "partOfRoomSurveyProject",
            "deviceID": "recordedOnDevice", "batchID": None, "kind": "hasPictureKind", "filePath": "hasLabFilePath",
            "bytes": None, "takenAt": "hasPictureTakenAt", "pose": None, "answer": None,
        },
    },
    "Devices": {
        "class": None,
        "columns": {
            "deviceID": "hasDeviceId", "name": "hasInstrumentName", "model": "hasModelNumber",
            "appBuild": "hasSoftwareVersion", "enrolledOn": "hasInstallationDate",
        },
    },
    "Uploads": {
        "class": None,
        "columns": {
            "batchID": None, "deviceID": "recordedOnDevice", "startedAt": None, "finishedAt": None, "files": None,
            "bytes": None, "outcome": None,
        },
    },
    "AppLogs": {
        "class": None,
        "columns": {
            "deviceID": "recordedOnDevice", "file": None, "filePath": "hasLabFilePath", "startedAt": None,
            "bytes": None, "warnings": None, "appBuild": "hasSoftwareVersion", "sentAt": None,
        },
    },
}

# The export's files (docs/EXPORT-FORMAT.md): every CSV column, and the fields of room.json and
# project.json that the mapping names.
FILES = {
    "project.json": {
        "class": "RoomSurveyProject",
        "fields": {
            "name": "hasProjectName", "date": "hasProjectDate", "site": "hasFacilityName",
            "investigator": "hasPersonName", "notes": "hasSurveyNotes",
        },
    },
    "room.json": {
        "class": "RoomSurvey",
        "fields": {
            "projectID": "partOfRoomSurveyProject", "name": "hasPreciseLocation", "roomNumber": "hasRoomNumber",
            "building": "hasFacilityName", "floor": "hasFloorLevel", "doorState": "hasDoorState",
            "windowState": "hasWindowState", "hvacOperatingState": "hasVentilationStatus",
            "approximateOccupancy": "hasOccupantCount", "notes": "hasSurveyNotes",
            # Free text, so not hasActivityLevel (a vocabulary): the ontology sends free text to hasSurveyNotes.
            "activity": "hasSurveyNotes",
            "scanCompletedAt": "hasScanCompletedAt",
            # Task b109: no term yet (see RoomVersions).
            "location": None,
        },
    },
    "samplers.csv": {
        "class": "SamplerDeployment",
        "fields": {
            "room_id": "recordedInRoomSurvey", "sampler_id": "hasSamplerName", "sampler_type": "hasSamplerModel",
            "x_m": "hasScanPositionX", "y_m": "hasScanPositionY", "z_m": "hasScanPositionZ",
            "height_above_floor_m": "hasHeightAboveFloor", "notes": "deploymentNotes",
        },
    },
    "hvac.csv": {
        "class": "HVACVent",
        "fields": {
            "room_id": "recordedInRoomSurvey", "hvac_id": None, "type": "hasVentType", "x_m": "hasScanPositionX",
            "y_m": "hasScanPositionY", "z_m": "hasScanPositionZ", "width_m": "hasVentWidth", "height_m": "hasVentHeight",
            "detection_method": "hasVentDetectionMethod", "user_confirmed": None, "blows_both_ways": None,
        },
    },
    "co2-readings.csv": {
        "class": "CO2Reading",
        "fields": {
            "time": "hasReadingTime", "co2_ppm": "hasCO2Concentration", "temperature_c": "hasAmbientTemperature",
            "humidity_percent": "hasRelativeHumidity", "pressure_hpa": "hasBarometricPressure",
            "sensor_id": "usesCO2Monitor", "source": "hasReadingSource", "session": "partOfCO2Session",
        },
    },
    "opening-states.csv": {
        "class": "RoomOpening",
        "fields": {
            "room_id": "recordedInRoomSurvey", "entry_id": None, "entry_kind": None, "target": None, "surface_id": None,
            "target_name": None, "surface_kind": "hasOpeningKind", "old_value": "hasOpeningState",
            "new_value": "hasOpeningState", "occurred_at": None, "recorded_at": None, "source": None,
            "refers_to_entry_id": None, "note": None,
        },
    },
}

# The words the app saves for each choice. "class" is a vocabulary of the ontology: its values come
# from the labkeyValue of its individuals. "values" names the term of each word by hand where the
# ontology has no labkeyValue for it (None: no term).
VALUES = {
    "ventType": {"property": "hasVentType", "class": "HVACVentType"},
    "ventShape": {"property": "hasVentDetectorLabel", "class": "HVACVentDetectorLabel"},
    "openingState": {"property": "hasOpeningState", "class": "RoomOpeningState"},
    "openingKind": {"property": "hasOpeningKind", "class": "RoomOpeningKind"},
    "ventDetectionMethod": {"property": "hasVentDetectionMethod", "class": "HVACVentDetectionMethod"},
    "pictureKind": {"property": "hasPictureKind", "class": "RoomPictureKind"},
    "co2ReadingSource": {"property": "hasReadingSource", "class": "CO2ReadingSource"},
    "airChangeMethod": {"property": "hasAirChangeMethod", "class": "AirChangeMethod"},
    "airChangeQuality": {"property": "hasAirChangeEstimateQuality", "class": "AirChangeEstimateQuality"},
    "samplerModel": {
        "property": "hasSamplerModel", "class": "AirSamplerUnit",
        # OOTA (task 105): no term in the lab's ontology yet.
        "values": {"AerosolSense": "ThemoFisherAerosolSampler", "Apollo": "InBioApolloSampler", "OOTA": None},
    },
    "hvacOperatingState": {
        "property": "hasVentilationStatus", "class": None,
        "values": {"on": None, "off": None, "unknown": None},
    },
}


class Ontology:
    def __init__(self, path):
        self.graph = rdflib.Graph()
        self.graph.parse(path, format="turtle")

    def has(self, name):
        return (LUNGFISH[name], RDF.type, None) in self.graph

    def term(self, name, matched_by):
        if not self.has(name):
            sys.exit(f"The ontology has no term {name}: update the table in Tools/ontology-terms.py.")
        label = self.graph.value(LUNGFISH[name], RDFS.label)
        if label is None:
            sys.exit(f"{name} has no rdfs:label.")
        return {"iri": str(LUNGFISH[name]), "label": str(label), "matchedBy": matched_by}

    def names_with(self, annotation, value):
        return sorted(local(s) for s in self.graph.subjects(LUNGFISH[annotation], rdflib.Literal(value)))

    def info(self):
        g = self.graph
        version = g.value(ONTOLOGY_IRI, OWL.versionInfo)
        name = g.value(ONTOLOGY_IRI, RDFS.label)
        modified = g.value(ONTOLOGY_IRI, rdflib.URIRef("http://purl.org/dc/terms/modified"))
        if version is None or name is None:
            sys.exit("The ontology has no owl:versionInfo or rdfs:label.")
        return {"iri": str(ONTOLOGY_IRI), "name": str(name), "version": str(version),
                "modified": str(modified) if modified is not None else None}

    def vocabulary(self, class_name):
        """labkeyValue word to term, for the individuals of a vocabulary class."""
        if not self.has(class_name):
            sys.exit(f"The ontology has no vocabulary {class_name}.")
        words = {}
        for individual in self.graph.subjects(RDF.type, LUNGFISH[class_name]):
            for word in self.graph.objects(individual, LUNGFISH.labkeyValue):
                if str(word) in words:
                    sys.exit(f"{class_name} has two values with labkeyValue {word}.")
                words[str(word)] = self.term(local(individual), "labkeyValue")
        if not words:
            sys.exit(f"{class_name} has no value with a labkeyValue.")
        return words


def local(iri):
    return str(iri).split("#")[-1]


def column_term(ontology, name, column):
    """The ontology's own labkeyField when it names the same term, else the table's choice."""
    if name is None:
        return None
    return ontology.term(name, "labkeyField" if name in ontology.names_with("labkeyField", column) else "mapping")


def build(ontology, commit):
    lists = {}
    for list_name, entry in LISTS.items():
        tables = [n for n in ontology.names_with("labkeyTable", list_name)]
        if entry["class"] is not None:
            list_class = ontology.term(entry["class"], "mapping")
        elif len(tables) == 1:
            list_class = ontology.term(tables[0], "labkeyTable")
        else:
            list_class = None
        lists[list_name] = {
            "class": list_class,
            "columns": {column: column_term(ontology, name, column) for column, name in entry["columns"].items()},
        }
    files = {}
    for file_name, entry in FILES.items():
        files[file_name] = {
            "class": ontology.term(entry["class"], "mapping"),
            "fields": {field: column_term(ontology, name, field) for field, name in entry["fields"].items()},
        }
    values = {}
    for group, entry in VALUES.items():
        words = {}
        if entry.get("class") and "values" not in entry:
            words = ontology.vocabulary(entry["class"])
        for word, name in entry.get("values", {}).items():
            words[word] = ontology.term(name, "mapping") if name else None
        values[group] = {
            "property": ontology.term(entry["property"], "mapping"),
            "class": ontology.term(entry["class"], "mapping") if entry.get("class") else None,
            "values": words,
        }
    info = ontology.info()
    info["source"] = SOURCE
    info["commit"] = commit
    return {"ontology": info, "lists": lists, "files": files, "values": values}


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("ttl", help="path to lungfish.owl.ttl")
    parser.add_argument("--commit", default=None, help="the ontology commit the file comes from")
    default_out = pathlib.Path(__file__).resolve().parent.parent / "IndoorAirMapper/Resources/OntologyTerms.json"
    parser.add_argument("--out", default=str(default_out))
    arguments = parser.parse_args()
    terms = build(Ontology(arguments.ttl), arguments.commit)
    text = json.dumps(terms, indent=2, sort_keys=True, ensure_ascii=True) + "\n"
    pathlib.Path(arguments.out).write_text(text, encoding="utf-8")
    counts = sum(len(entry["columns"]) for entry in terms["lists"].values())
    print(f"{arguments.out}: lungfish {terms['ontology']['version']}, {len(terms['lists'])} lists, {counts} columns, "
          f"{len(terms['files'])} files, {sum(len(v['values']) for v in terms['values'].values())} values")


if __name__ == "__main__":
    main()
