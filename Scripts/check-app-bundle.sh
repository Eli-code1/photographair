#!/bin/bash
# Fails unless a built PhotographAir .app holds the files the app needs at run time.
#
#   Scripts/check-app-bundle.sh <path-to-.app>
#
# Task 95 shipped a project whose app target had lost its Resources build phase: every build succeeded and the app had
# no asset catalog, no privacy manifest and no models. This check catches that before an archive goes anywhere.
set -u

if [ $# -ne 1 ]; then
  echo "usage: $0 <path-to-.app>" >&2
  exit 2
fi
APP="$1"
if [ ! -d "$APP" ]; then
  echo "check-app-bundle: $APP is not a folder" >&2
  exit 2
fi

REQUIRED=(
  Assets.car
  PrivacyInfo.xcprivacy
  PersonDetectorRFDETR.mlmodelc
  VentDetectorRFDETR.mlmodelc
  ReleaseNotes.json
  OntologyTerms.json
  PrivacyPolicy.md
  Settings.bundle
)

missing=0
for name in "${REQUIRED[@]}"; do
  if [ -e "$APP/$name" ]; then
    echo "check-app-bundle: found $name"
  else
    echo "check-app-bundle: MISSING $name" >&2
    missing=$((missing + 1))
  fi
done

if [ "$missing" -gt 0 ]; then
  echo "check-app-bundle: $missing of ${#REQUIRED[@]} files missing from $APP" >&2
  exit 1
fi
echo "check-app-bundle: all ${#REQUIRED[@]} files present in $APP"
