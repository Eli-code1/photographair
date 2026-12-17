# Sampler placement guidance, version 6 ("generalGuidance")

Written by the controller on 2026-09-27 at the owner's request: "I want you to please
generate your OWN recommendations. The lungfish ones might not have been that good. Generate
your OWN general guidance in such a way that the guide will give something that can kinda be
placed in the right place."

This replaces the owner's earlier instruction of the same day to use no built-in guidance.
That earlier design (facts only, the on-device model decides) was built and tried. The
model's first real answer chose the top of a cabinet at 1.80 m and gave drawbacks as reasons.
The owner saw that answer and then asked for this guidance.

## What this guidance is and is not

- It is general practice for sampling the air of an occupied room, put into rules a program
  can apply to a scanned room. It draws on published practice for indoor air measurements
  (the breathing zone idea used in ventilation standards, the siting rules of large building
  air studies, and general rules for where to put an indoor air monitor) and on plain
  physical reasoning about how air moves in a room.
- It does NOT use the lab's own manual as a source.
- It is NOT proven for pathogen detection. No study known to the controller compares how well
  a sampler detects pathogens at different spots in the same room. So this guidance aims at a
  spot that samples well-mixed room air near where people breathe, which is the reasonable
  goal, not a measured optimum.
- Every number below is a choice, marked with how sure it is. All numbers live in ONE table in
  code so they can be changed without touching the logic, and the version is recorded with
  every suggestion.

## The goal in one sentence

Put the sampler's air intake where it draws in air that has mixed through the room and that
people in the room breathe, away from places where one air stream dominates.

## The principles

Each principle has: what it says, why, the numbers, and how sure the numbers are.

### 1. Breathing height
The intake should be at the height where people in the room breathe.
- Why: particles people breathe out start at mouth height, and the air they breathe in is
  taken at mouth height.
- Preferred: intake 1.0 to 1.5 m above the floor. Best value when a height can be chosen
  freely (a tripod): 1.2 m, between a seated head (about 1.1 m) and a standing head
  (about 1.5 to 1.7 m).
- Acceptable: 0.7 to 1.8 m. Outside this range: not suggested.
- Sure: high that breathing height is right. Medium for the exact limits.

### 2. Out of the supply air stream
The sampler should not stand in the air stream coming out of a supply vent.
- Why: supply air is fresh or filtered air that has not mixed with room air yet. Sampling it
  dilutes what the room's people add to the air.
- Not suggested: closer than 1.0 m to a supply vent.
- Preferred: 2.0 m or more from every supply vent. Between 1.0 and 2.0 m counts as a weakness.
- Extra: when a vent's discharge direction is known and points at the spot (within 30
  degrees) with nothing in between, the spot counts as in the stream up to 3.0 m. A vent that
  blows to two sides has both throws, and a piece of furniture the vent is set into (a toe
  kick register, a window seat) is not "in between" (task 143).
- Task 143: with a wall between the supply and the spot, the distance is the way round the
  wall's end ("Supply 1 (around a wall)"), and a supply the walls close off from the spot's part
  of the room sends it no air. See "Walls between a vent and the spot" below.
- Sure: high for the idea. Medium for the distances.

### 3. Toward where the air leaves the room (version 6: the strongest reason)
Spots near a return or exhaust, where the air leaves the room, are better than spots near a
supply, where it enters. Since version 6 this is the reason that counts most in the ranking.
- Why: air on its way out has passed through the room and mixed, so it stands for the room.
  Right at the grille the air comes mostly from close by. A TestFlight tester asked for this
  emphasis ("Emphasize putting stuff closer to higher vent than right by supply").
- "Higher vent" is read as the return or exhaust: in the owner's home the returns sit high in
  the wall and the supplies are registers in the floor. The owner is asked to confirm. The
  vent types that count live in one line of the table (`ventTypesWhereAirLeaves`).
- By degree, from the distance of the intake to the nearest return or exhaust:
  - 1.0 to 2.0 m: all of the weight.
  - From 2.0 m the share falls evenly to a quarter at 5.0 m, and stays a quarter beyond.
  - 0.5 to 1.0 m: half.
  - Closer than 0.5 m (at the grille): a quarter.
  - A spot nearer to a supply than to every return or exhaust gets at most half.
- The mark in "Why here?" stays plain: "fits" on the return side from 1.0 m, "weak" when
  closer, on the supply side, or from 4.0 m, where its share has fallen to half (task 50).
- When the room has several returns or exhausts, the nearest counts.
- Task 143: with a wall between, the distance is the way round the wall's end, and the text
  says "around a wall". When the walls close the spot off from every return and exhaust, the
  spot gets the far share (a quarter), marked weak.
- When the room has no marked return or exhaust: this principle is left out, and the text
  says so.
- None of this removes a spot. Closer than 0.5 m to a grille is a weakness, not a rejection.
- Sure: medium. It is a choice, made from plain reasoning and the tester's request, not a
  measured optimum.

### 4. Near people, not on top of them
The sampler should stand in or next to the part of the room people use, with some distance
to the nearest person.
- Why: it should sample what the group breathes. Very close to one seat it samples mostly
  one person and is in the way.
- Preferred: at least 1.0 m from the nearest seat; from 1.0 to 4.0 m it fits fully (the 3.0 m
  in `seatPreferredMeters` is said only in the guidance's short form, the ranking never reads
  it). Closer than 1.0 m: a weakness. Closer than 0.6 m: not suggested (in the way). Farther
  than 4.0 m from every seat: a weakness.
- When the scan found no seats: this principle is "not known" and left out of the ranking ("The
  scan found no seats, so the suggestion leaves out the distance to people."). Only the
  facing (principle 11) uses the middle of the floor then.
- Sure: medium for the idea. Low for the numbers.

### 5. Away from doors and windows that open
- Why: a door brings in air from the corridor and makes drafts each time it opens. An open
  window brings in outdoor air. People also walk through doors and bump things.
- Not suggested: closer than 1.0 m to a door or an opening. Preferred: 2.0 m or more.
- Doors count whatever their state: a closed door gets opened.
- A window that is open or partly open counts like a door: not suggested closer than 1.0 m,
  preferred 2.0 m or more.
- A closed window, or one nobody marked open or closed: preferred 1.0 m or more. Closer is a
  weakness, not a rejection (many windows do not open).
- The states are the current ones of the room (the room's answer for all doors or windows,
  a door's or window's own answer, or the scan), the same the drawing and the airflow view
  use. "Why here?" names the door or window and the state it used, for example "1.4 m from
  Window 2, which is open".
- Sure: high for doors. Medium for windows.

### 6. Away from walls and corners
- Why: air along walls and in corners moves differently from air in the room (slow air in
  corners, air sliding down walls), and a wall close to the device can block its intake or
  send its own outflow back in.
- Preferred: intake 0.5 m or more from every wall. Closer than 0.3 m: not suggested. (A
  device hung on a wall on purpose has no exception in the code: the app only suggests spots
  on a stand, a furniture top or the floor.)
- Corners: within 1.0 m of two walls at once is a weakness.
- Sure: medium.

### 7. Free air around the intake
- Why: a blocked intake samples the air of a pocket, not of the room.
- Not suggested: anything within 0.3 m in front of the intake, or a shelf or tabletop less
  than 0.3 m above the device.
- Sure: high.

### 8. Away from things that make particles, heat, or their own air stream
- Why: they add particles or air movement that are not the room's air.
- Preferred: 1.0 m or more from a stove, oven, refrigerator, dishwasher, washer or dryer,
  fireplace, and from another sampler (so one does not sample the other's outflow).
  Closer is a weakness.
- Two samplers in one room: the second one is suggested at least 2.0 m from the first, so
  they cover different parts of the room.
- Sure: medium.

### 9. Stable and reachable
- Why: the cartridge or filter is changed by hand, and the device must not fall.
- The spot must be a level surface where the device's footprint fits, or a floor spot with
  room for a stand (a circle of 0.6 m diameter for the tripod's feet).
- Task 143: the footprint fits at the suggested facing too (principle 11), and the device's
  middle stands on the spot: the intake is moved by its own offset from the middle of the
  device (an AerosolSense's head is 7 cm behind the middle of its box), so the drawn ghost and
  the placed sampler stand fully on the top.
- The intake is not suggested above 1.8 m (not reachable).
- Power outlets are not in the scan, so the app cannot check them. The text reminds the user.
- Sure: high.
- Which types can go on a stand (version 5): an Apollo can stand on a surface or on a tripod.
  An AerosolSense is a box with its sampling head on top: it stands on a surface and has no
  mount for a tripod. So for an AerosolSense only level furniture tops are suggested, judged by
  its intake as it stands there (the top plus its own intake height), with the rules of "without
  a tripod". Only when no top fits is the floor suggested, and then the text says its intake is
  below breathing height. The "I have a tripod" switch is not shown for it, and it is never
  raised or drawn on a pole.

### 10. Rather central than at the edge
- Why: when nothing else decides, the middle of the used part of the room is the safer
  choice for mixed air.
- A small preference for spots nearer to the middle of the floor. It only breaks ties.
- Sure: low.

### 11. Which way the sampler faces (version 4)
The suggestion also says which way the device should face, so the person who sets it down
turns it the same way. Written by the controller from general practice and plain reasoning,
not from the lab's manual.
- Apollo (the air goes in through the front grille): the front faces the part of the room
  people use: the middle of the seats when the scan has seats, otherwise the middle of the
  floor inside the walls (in an L-shaped room, the point inside the walls nearest to the
  middle of the outline).
- Why: the intake then draws the air of the used part of the room, not the air of a wall or
  a cabinet right in front of it.
- Nothing is closer than 0.5 m in front of the intake: no wall, piece of furniture (tables and
  chairs too, other than what the device stands on), or window. Otherwise the facing is turned in steps of 15 degrees to the nearest free
  direction, the smaller turn first (left first when both are equal).
- The front does not face into the air stream of a supply: a supply within 3.0 m of the
  intake must be more than 30 degrees off the front, otherwise the facing is turned away by
  the smaller turn, and the text says so.
- The back (where the air leaves the device) is not closer than 0.3 m to a wall.
- "Toward the people" holds while the front is within 90 degrees of the direction to them.
  If no such facing meets the other rules, that rule is given up first, and the text says
  why ("Front toward the free side: every direction toward the people is blocked, ...").
- On a top (task 143): only facings where the device sits fully on the top, 2 cm in from every
  edge, are suggested; the four facings square with the top's sides are tried with the steps,
  the smaller turn first. When no facing on the top meets the other rules, the one that fits is
  still given ("Set it so it sits fully on the top."), never none.
- A vent whose type is not set counts as a supply here too (as in principle 2), and a supply
  with a wall between does not turn the facing (task 143).
- AerosolSense (the air goes in at the top): the direction does not change what is sampled.
  The facing puts the side a person works at toward the free floor (0.5 m free), so it can
  be reached. The text says so.
- Other sampler types: no facing is suggested, and the text says so.
- Sure: medium for the idea, low for the numbers.

## How a suggestion is made

1. Candidate spots: level furniture tops where the device fits, and floor spots with room for
   a stand, on a grid across the room (this part exists already).
2. For each floor spot the height is chosen by principle 1. The owner's stands reach any
   height ("Tripod can be as low or high as we want here basically"), so the only limits are
   the floor and the ceiling: the proposed intake height on a stand is 1.2 m, or lower when
   the ceiling does not allow it. `standHeightRange` stays as a setting with no limit by
   default. For a furniture top the height is the top plus the
   device's own intake height.
3. Spots that break a "not suggested" rule are removed. If that removes every spot, the rules
   are relaxed in this order, and the suggestion says which one was relaxed: 6, 4, 5, 2.
   Principles 1, 7, 8 and 9 are never relaxed (8, the 2.0 m from another sampler, is in
   neither order).
4. The remaining spots are ranked by how well they meet the preferences. Weights, out of 100
   (version 6): toward the return 25, out of the supply stream 20, breathing height 20, near
   people 15, doors and windows 8, walls and corners 7, other sources and samplers 3,
   central 2.
   The ranking number is internal. It is NEVER shown, exported as a score, or turned into a
   percent.
5. The best spot and up to two more that are at least 1.5 m away from it and from each other
   are returned: "Best spot", "Also good", "Also good".
6. If the best spot has more than two weaknesses, the headline is "Best available spot" and
   the weaknesses are named first.
7. With or without a tripod. The owner's answer: "Pick tripod generally if we can but if we
   dont have tripods table is a suitable alternative". So the user says whether a tripod is at
   hand ("I have a tripod").
   - With a tripod: as above. When none of the three picks is on furniture, one furniture top
     that breaks no "not suggested" rule is kept among them as "Also good", with the note
     "No tripod needed", so the user sees the choice without a tripod without switching. It
     may stand closer than 1.5 m to the other picks: the spacing keeps picks of the same kind
     from being the same place, and this pick is of a different kind. It is at most one.
     Breathing height is never relaxed with a tripod.
   - Without a tripod: no spot needs a stand. The candidates are furniture tops and the floor
     itself, and the height is what the surface gives (the top, or the floor, plus the device's
     own intake height). Principle 1 judges that height as it is, so a sampler on the floor is
     below breathing height and is not suggested, and a table top at about 0.75 m with the
     Apollo (intake about 0.81 m) is within the acceptable range. Without a tripod the rules are
     relaxed in the order 6, 4, 5, 2, and last 1: breathing height is then relaxed for furniture
     tops only, never for the floor, and only down to an intake 0.40 m above the floor (sure:
     low). Such a spot is shown as "Best available spot" and its weakness comes first: "Lower
     than breathing height. A tripod or a higher table would be better." The owner's rooms have
     coffee tables about 0.5 m high, and their words were "if we dont have tripods table is a
     suitable alternative". If no furniture top is left, the result says: "No table or shelf at
     a usable height was found, so without a tripod the sampler would stand on the floor, below
     breathing height."
   - The Review screen asks through `PlacementSuggestionRequest`: with "I have a tripod" off it
     passes the advisor's own no-tripod rules (task 96, audit PLACE-2) and drops any spot that still
     needs a stand. When the advisor itself finds nothing, its own reason stays (audit PLACE-2),
     as on the test screen and in the self test, which call the advisor directly. Only when
     dropping those spots leaves nothing does it say "No spot without a tripod was found."
   - When nothing can be suggested, the result names the rule that removed the last
     candidates, for example "Every table or shelf top left is within 2.0 m of sampler
     AE-104."
   - The sentence of a spot on furniture names it: "On the table, intake 0.8 m above the
     floor, ...".
8. Ranking detail: a principle marked "weak" earns half of its weight (0.5, a choice of the
   ranking, sure: low), "fits" earns all of it, "not known" is left out, and a relaxed rule
   counts as weak. Two principles count by degree instead: toward the return (principle 3,
   version 6) and central (principle 10). When rules were relaxed, a spot that breaks fewer of
   them comes before one that breaks more, whatever their ranking (task 96, audit PLACE-5), so a
   spot in a doorway or right by a supply never wins on other points over one that keeps the rule.

## Walls between a vent and the spot (task 143)

Air goes round furniture (the airflow picture since task 68), so only walls change the way air
takes from a vent to a spot. Seen from above, a wall between them sends the way round the wall's
end: through a point 15 cm past each end of each wall piece, inside the walls and 10 cm from every
wall, the shortest way. The height between the vent and the intake is added at the end. Past 64
wall pieces (no scan has that many) the straight distance is used. Supply distances (principle 2),
return distances (principle 3), the supply side, and the facts for the on-device model use this
way; the stream test of principle 2 stays a straight line that walls, doors, windows and furniture
block, and the facing ignores a supply with a wall between.

Review 1 of task 143:
- A door (open or closed, since doors get opened, as in principle 5), an opening, and a window
  marked open are gaps in the wall they lie in (their middle within 20 cm of the wall's line, as
  the CO2 guide's route has it), so the way goes through a doorway or an archway. Review 2: only
  where the room lies on both sides of the wall (15 cm out each way), so a door in an outer wall
  never lets the way leave the room and come back through another.
- A wall lower than 1.5 m (a kitchen bar wall, a stair wall) leaves the air free above it and is
  no wall here.
- Walls within 30 cm of the vent are its own: the way starts 15 cm in front of each of them, on the
  room's side (for a partition, the vent's own side). So a vent saved a little behind its wall
  still reaches the room, and a vent on one face of a partition goes round it to the other side.
- A gap narrower than about 25 cm at a wall's end (the end's point must be 10 cm from every wall)
  counts as closed. This keeps the way from slipping through a corner where two scanned walls
  don't quite meet.

## Rooms saved with sizes no room has (task 143)

A corrupt file can hold a room or a top kilometres across. The advice and the airflow picture
then stay bounded: a grid axis of more than 2,000 steps, or a grid of more than 40,000 points,
gets no spots (a floor of 100 by 100 m at 0.5 m still does); the middle of the floor and the
direction arrows use at most 200 steps per side, spread wider; numbers too large to be cells or
pathway counts are limited first. Such a room gets few or no suggestions, never a hang.

## What the user sees

Simple, with the details one tap away:
- On the room model: up to three ghost samplers, labeled "Best spot" and "Also good".
- For each: one sentence, built from the measured facts, for example:
  "1.6 m from the return, where the air leaves the room, at breathing height, 2.6 m from the
  supply vent and out of its air stream."
  When the room has a return or exhaust and the spot is on its side, the sentence names it
  first (version 6). On furniture the sentence still starts with the furniture and its height.
- "Why here?" gives the distance to the nearest return or exhaust and to the nearest supply,
  for example "It is 1.6 m from Return 1, where the air leaves the room, and 3.2 m from the
  nearest supply vent."
- "Why here?" opens the list: every principle with the measured value for this spot and a
  plain mark: fits, weak, or not known.
- What was not known is said in "Why here?", principle by principle. The panel itself shows
  one line only when a vent or its type is missing, with "Mark a Vent" (design batch C: no
  fixed note, no About sheet, no fold of what the room lacked). The other "not known"
  sentences reach only the DEBUG test screen.
- Each ghost is turned the suggested way, with an arrow on the floor and the word "Front"
  at its tip; the best spot's arrow is drawn stronger. "Place Here", pinned under the list,
  places the sampler at the chosen spot and keeps the facing; "Place by Hand" closes the
  suggestions.
- `PlacementGuidance.about` (this document's principles in short form and the version) is
  built in the package but not shown in Review.

## What is recorded

With every suggestion that the user accepts: the guidance name and version
("generalGuidance" and its version, 6 today), which rule was relaxed if any, and that the position was suggested by
the app and confirmed by the user. The ranking number is not recorded. From task b108 (the owner, 2026-11-18) these
facts, and who chose the facing, are kept in the saved record, the export and Diagnostics only: the sampler inspector
and the placement form no longer show a Placement or a Facing line for them. From task 96 (audit REV-4, REV-5) a
sampler moved by hand more than 10 cm from the suggested spot (Move, a typed position, the camera screen's Move; the
moves add up in the record's `offsetFromSuggestedSpot`, so many small moves count as one long one) loses the
suggestion's record and a suggested facing, and a turn in place records the facing as the person's
(`suggestedThenTurnedByUser` for a suggested one, else `setByUser`).

## The on-device model

It no longer decides anything. The test screen under Settings > Diagnostics stays, so its
answers can be compared with the guidance. It is not shown in the normal screens.

## The CO2 sensor's spot (task b91, not part of the sampler guidance version)

The CO2 sensor for the air exchange reading is placed with the camera, from the CO2 page. Its rules are not the
sampler's: they are `MonitorPlacementCheck` in the package, the same check that runs after the reading.

Task 111: it can also be placed right at the end of the scan, while the scan's own session runs and the room is still
lined up, so nothing has to be found again. The Room Scanned screen shows "Place the CO2 Sensor Now" right under Place
Samplers and Vents when that is the main button (the scan is fine or has small findings only, and the iPad's place is
confirmed), the session holds the room on a LiDAR iPad, and the room has a green patch the sensor fits (the marked
square of a room where no top passes doesn't count) (`CO2ScanEndOffer`). The button opens the same placing screen and
guide as the CO2 page. Place Here saves the spot in `co2-sensor-spot.json` (`CO2SensorSpotFromTheScan`), and the
screen goes back to Room Scanned, where one line takes the button's place: "The CO2 sensor's spot is saved for this
room's next reading." The room's next Start a Reading sheet opens with "Placed with the camera" chosen and the height
filled from the spot, as if its own camera had placed it; the reading keeps the spot in its placement, and the file
names that reading. A spot of an earlier scan of the room is never offered. Placing from the CO2 page works as before.

Review of task 111: the room's CO2 model reads the spot again whenever it reads the scan again (when a scan or placing
screen of the room closes, and when the CO2 page opens), so a spot placed after a scan started from the room screen
reaches the next reading, and a newer scan clears the spot of the scan it replaced. The Room Scanned screen's saved
line belongs to the scan on screen (`CO2ScanEndOffer.spotIsSaved`): after Scan Again the new scan shows the button
again. The spot needs no camera to be used, so the sheet opens placed with it even where the CO2 page can't place with
the camera; only Place Again, which opens the camera, is off there (`CO2StartSheetPlace`). Saving the spot tells sync
the room changed.

Task 117 (the owner: a couple of days between placing and starting, and the person should place it again): a spot from
the scan counts for 24 hours after Place Here (`CO2SensorSpotFromTheScan.usableSeconds`, up to and including 24 hours,
by the iPad's own clock). After that the Start a Reading sheet opens as if nothing was placed: Place with the Camera,
nothing checked, no height. The same holds when its age can't be told: the file has no `placedAt`, or the clock was set
back more than a minute before it (`clockSlackSeconds`). The file is never deleted: the first time the room's model
reads it past the limit, it is marked `notUsedBecause` (`tooOld` or `placedTimeUnknown`) and `notUsedAt`, so the
export says why it wasn't used, and it is never offered again even if the clock comes back. Sync is told the room
changed. The sheet asks again as it opens, so a page left open past the 24 hours doesn't offer it either. No new text:
where the CO2 page can't place with the camera, the sheet shows what it shows in a room with no spot.
Task 120 (audit S5): the Room Scanned screen's line says so: "The CO2 sensor's spot is saved for 24 hours, for a reading
you start in that time." The Start a Reading footer follows the camera's guide (S6): "Tap Place with the Camera to see
the best spot, set the sensor there, then tap Place Here (or choose Not Placed)."

| Rule | Value | Where it comes from |
|---|---|---|
| Height above the floor | 0.5 to 2.2 m | The sources favour head height, but a closed room's CO2 mixes within minutes, and a table is where a sensor really sits. The top is the 2.2 m wall spot (Honan et al. 2026). The floor and low shelves still fail. |
| From beds, sofas and chairs | at least 1 m | Aranet's calibration help; the UK Health and Safety Executive says over 50 cm. |
| From doors, windows and openings | at least 1 m | Judgment, the same as the sampler guidance's "not suggested" distance. |
| From a supply vent | at least 1 m | Judgment, the same. |

What the camera shows while placing:

- A flat green patch lies on each part of a table, desk, nightstand, dresser or other level furniture top (the same
  kinds of furniture as principle 9) where every rule passes. The first patch (task 132: the largest, or of about the largest size the one whose spot has
  the most room for error) is a little stronger.
- Task 108 (build 98, the owner: "the green box was way above the table"): the green lies on the real top the iPad
  measures, not on the scan's furniture box. RoomPlan's boxes are rough (in the owner's bathroom the vanity's box top
  was 9 cm under the real counter). The scan still says which parts of a top pass; the height comes from live readings
  of level surfaces over the top's own footprint, within 20 cm of the box top: the aim, a ray from the camera to a point
  of the green in view, or a ray straight down over it (`MonitorSpotLiveTops`). The review of task 108 made it strict:
  only readings over the green itself count (never over a sink or stove cut out of the top); three places at least
  15 cm apart must agree within 2 cm, at least one of them a look of the green's own (the aim alone can rest on
  anything). The second review of task 108 judges the height per part of the green, not per top, because one box can
  hold two real levels (a kitchen island with a raised bar, a desk with a lower return): each agreeing group is a level
  of its own, and every part of the green lies on the level read nearest to it (a higher level only when its reading
  is nearer by 5 cm or more, so no strip of desk floats in front of a riser). Holes come first (third and fourth
  rounds of task 112): a lower level that a higher one lies round on two opposite sides is a hole, the basin of a sink
  the scan missed, whatever the box top says, when the higher one also lies beside it on a third side (the counter in
  front of or behind a sink) or reaches more than two and a half times as far along that line (a 25 cm basin in an
  82 cm counter). It is judged against the level round it, never by a fixed size, so a big kitchen sink or a washroom
  trough is a hole too. Then a group is a thing standing on a top, never a level, when
  a lower level lies round it on two opposite sides, or when it is under 45 cm across (a monitor riser, a stack of
  books, a speaker, the sensor itself) and the lower level lies nearer the box top (RoomPlan makes its box round the
  furniture). So a riser or books never set the height once the table round it is read, while a bar, a desk or a
  counter keeps its level even when the box is drawn low (in the owner's bathroom it was 9 cm low): a level kept
  wrongly puts the green on a real surface, a level dropped would put it inside the furniture. A desk read between two
  risers at its ends is no hole: the risers lie on two sides only and reach less than two and a half times as far. A group by a sink or stove is its basin once anything higher is
  read on the top, or, with nothing higher yet, when it lies under the box top and some of the green lies away from
  the sink. Only a look whose hit lies within 5 cm of its point, seen from above, says what lies under that point. A
  table whose live levels all lie 8 cm or more under its box, while the looks at half of its points went through to
  well under the green (straight under it, at heights that agree: the floor or a low shelf) and the level lies beside
  those points on one side at most (as round a shelf under part of the glass), has a glass top, and its green is drawn on the box; its levels are kept, so a later look that reads the top undoes it, and
  a top that goes onto its box or off it is read again. The floor seen past a desk's back edge, through a gap between
  two desks under one box lies under fewer points, and the empty corner of an L-shaped desk has the desk beside it
  on two sides, so a box drawn too tall over them still goes down onto the desks, and the green nearest a point that saw the floor isn't drawn and the
  guide moves off it: nothing floats over the floor. A known limit: a glass top over a shelf under more than about
  half of its points reads like a box drawn too tall over a desk (one level under the box, little through to the floor);
  it is taken as the desk, so the green lies on the shelf, a real surface seen through the glass, and Place Here there
  stores the shelf. On the iPad the sign is a `co2 sensor green live top found` line on a table with `dy` 8 cm or more
  under the box. The green is drawn 2 cm over each level's middle height and moves only when it moves by 1 cm. Until a top is measured its green isn't drawn, the aim gets no check mark over it, the line says
  "Finding the best spot" and the see-through sensor on it is grey. A real top (or a part of one) under 0.5 m or over
  1.25 m (task 122, was 1.5 m) is never green, whatever its box says, and the guide moves on from a spot on it; when every top is refused
  the guide leads nowhere and says "The iPad can't find a best spot in this room. Set the sensor on a table or shelf, then tap Place Here" (task 122), and the aim is judged as
  in a room without green. Only points on the screen are looked at (a top out of view waits and costs no raycast);
  tops still looked for and found tops read a second time take turns, and the looks stop once every top in view is
  found and each of its points in view was read twice. The looks are counted per point, so a part of the green that
  comes into view later (a desk's return seen after the desk) is still read and gets its own level. A top seen only
  from farther than 2 m is looked at for 8 seconds at most, then waits until the person comes closer. A top whose real
  surface isn't found after 8 seconds with a point of its green on the screen within 2 m of the person (the guide's
  close range; from farther the rays meet a top at a grazing angle; any point, so a long glass table seen from one
  end still counts, but not its far end alone) is drawn on its box, or on the lowest real surface its looks saw over
  the green above the box at two places that agree, read at two different points, so it is never hidden under its
  real top and one thing standing on it can't lift it; it is still read once a second up close, a second place read
  later still lifts it, and a live reading replaces the box. A top with only far points on the screen is looked at
  for 8 seconds at most too. The 8 seconds are
  real time with the green in view, however many tops share the looks. A camera ray that lands off
  a small green (its box a few cm under the real top) is followed by one to the green at the height it met, then one
  straight down. The marked spot on a top has nine points to look at. When the room's position is checked again, or
  the origin or the true floor shift changes, the readings start again, and what is drawn stays until new readings
  agree, so a small correction doesn't make the green blink out. The marked spot on the floor of a room with no tops
  stays where it is. The ring, the pin and the see-through sensor use the height of the part of the green the spot
  lies on, never a single reading, and Place Here on the spot of a found top stores that same number, or the real
  surface the ray straight down met when that lies up to 10 cm higher (the sensor on a book or a riser). While the top
  is still looked for (nothing drawn, the see-through sensor grey on the box), Place Here stores the real height the
  ray straight down under the spot met when it lies within 20 cm over the box top, since that is where the sensor sits
  and the box can be 9 cm off; under the box only when another place of the top agrees with it (a desk under a box
  drawn too tall, never a lone shelf under glass or a bench under the box's overhang), else the box. On a top drawn on
  its box it stores the drawn height, or the real surface the ray met when that lies higher (a book on a glass top),
  never a shelf seen through the glass.
- Only tops from 0.5 m up to 1.25 m count (task 122, was 1.5 m: about the iPad's own height): a person holding the iPad sees those from above and can reach them. A
  wardrobe or upper cabinet top higher up is never green and never the marked spot, though a sensor held there on
  the wall still passes the check (up to 2.2 m).
- Where two tops overlap at one height (tables pushed together), each part is green once, on the larger top.
- No green where a sink or a stove is set into a top, or where a toilet, bathtub or fireplace reaches into one
  (task 104: the owner's one green patch in build 97 was a vanity, and 44 percent of it lay over the sink basin,
  which the scan reports as a box flush with the counter). What stands under a top (a chair, a dishwasher) takes
  nothing away.
  Each top is tried on a grid of 5 cm squares, every square with the same check the aim uses, so the green and the
  aim can't disagree by more than half a square.
- Nothing marks where the sensor can't go: no amber zones and no stripe on the walls (build 84 had them, and in a
  bedroom the zones covered nearly the whole room).
- When no top passes anywhere, one spot is still marked green, a square of 20 cm: the point on a top from 0.5 to
  1.25 m (or, with no such tops, on the floor) that breaks the fewest rules, then the one farthest from what it breaks. Over it the aim
  says "Best spot in this room". Task 132: the point is the middle of its square, and a floor spot is only where the
  sensor fits and the guide's free floor is within reach, with the most room from walls and furniture up to 30 cm.
- The aim marker in the middle shows a check mark over the drawn green (VoiceOver hears "Good spot"), and nothing
  over a place that passes off the green, such as a sink's basin (task 104 review), or what to change
  ("A bit farther from the bed", "Put it on a table or shelf", "A little lower"). Nothing on screen says how a spot
  was chosen.
- The line changes only after the aim has stayed in its new state for half a second (task 104: in build 97 it
  flipped every quarter second between four lines while the owner moved the iPad over a counter).
- Place Here works wherever it aims, except that while the see-through sensor is shown it stores where the see-through
  sensor stands (on the spot, that is the top under it; "Aim at where the sensor sits" in the panel, not an alert, when none is found (task 120)).
- A patch must hold the sensor's footprint (7 by 7 cm) with 1.5 cm to spare (10 cm across, two squares, the sensor's
  middle on the line between them); a smaller one is not offered, and if that leaves none, the one marked spot takes
  over (task 104).

### The guide to the spot (task 104, first version)

The design is the guide's design note. Leading with the room, not with words:

| Moment | In the room | On the screen |
|---|---|---|
| Spots being worked out | nothing yet | "Finding the best spot" |
| Far (until 1.6 m from the spot) | chevrons on the real floor (the floor the scan's check found, or read under the iPad) along a walking path round furniture and through doors, a green pin 45 cm over the spot | an arrow at the screen's edge while the spot is off the screen (below Done, above the panel), "Go to the green spot", the plain cross |
| Close (until past 2.0 m again) | a ring on the real top round the spot that closes as you come nearer while no sensor stands there, the sensor at its true size where the aim meets a level surface (on the spot while it meets none) | "Set the sensor on the green" ("Set it on a table or shelf near here" for a spot on the floor, task 119) |
| Aim rested on the green | the see-through sensor at the aim, green when all of it is on green, grey otherwise | the check mark, no line |
| Near another spot | the aim is judged there too; standing still within 1.6 m of it with the aim resting half a second on its green makes it the spot (walking past keeps the spot) | the check mark |
| Placed | the see-through sensor turns white for half a second | then the CO2 page |

The rules are in the package: `MonitorPlacementTarget` (the point with the most room on a patch, Another Spot's
order), `SensorSpotGuide` (the path, look ahead, the arrow's aim), `GuideRibbon` (the strip), `EdgePointer` (the
arrow), `CO2GuidePhase` (the phases and the line), `GuideRing`, `SensorGhost`; the numbers in `CO2GuideConstants`.
The owner's two open questions are one line each there: Another Spot goes to the next best spot
(`anotherSpotOrder`), and no sound in this version (`playsSounds`). Review fixes: `CO2GuideTargeting` (which spot,
Another Spot never undone by an aim still on the old spot, shown only when it goes somewhere), `SensorSpotWaySearch`
(no search again from where no way was found), `GuideFloor` (the floor the strip lies on). A room with no spot at all
says "The iPad can't find a best spot in this room. Set the sensor on a table or shelf, then tap Place Here" (task 122).

### Task 116: steady arrows, a big arrow to turn by, the sensor as it is, and nothing off the edge

The owner tried build 99: "the chevron arrows, while cool, seem to be kind of flaky ... so they don't like cut
themselves off, and can understand contextually how to get around in a space"; "there's like a green circle in the
thing. I don't understand what that is. And then in like under the circle, it's like transparent"; no green spot
hanging off the table; and "something bigger that really clues someone in, like this is, you need to look this way".
Their flight log showed the way made again every second with a new length and new corners, and ways of 0.08 and 0.20 m.

| What | Build 99 | Task 116 |
|---|---|---|
| Where the way starts | the nearest free floor, up to 1 m from a person by a wall or a table, so the person stood off it | the person's feet, then on from the nearest free floor |
| When it is made again | 0.5 m off it, every second | only once the person is more than 0.8 m off it (`routeLeaveMeters`) or it no longer leads through free floor; a search that finds nothing (by the spot, boxed in) keeps the old way |
| Room round furniture and walls | 0.25 m from furniture, 0.2 m from walls, the straightened line hugging both | the same limits, and with space to spare it keeps 0.45 m from furniture and 0.4 m from walls (each metre closer costs up to 4 times more), so it rounds a table and a corner and passes the middle of a door; a short cut never trades that room for a few centimetres |
| Where it ends | 0.5 m before the spot's table | 0.35 m before it, where an arm reaches the spot |
| Where the strip starts | 0.8 m along, so a 1.2 m way showed one chevron or two | 0.4 m along, at least 0.9 m drawn while that much is left, never behind the person, always on to the way's end (`GuideRibbon.startMeters`) |
| Hidden by real things | the strip lay 2 cm over the floor and the live mesh, a rug or a chair could hide parts of it | the same strip, plus a faint copy at 0.3 that real things don't hide, so it never looks cut off and its way on through a door shows |
| Turned away | the small arrow at the edge only | when neither the drawn strip nor the spot are on the screen for 0.6 s, a big arrow (88 pt, twice the small one) at the edge on the side to turn to, with "The arrows are this way" (toward 1 m along the strip) or, up close or with no strip, "The spot is this way"; it grows into place once (not with Reduce Motion) and fades out the moment the arrows or the spot come into view (`CO2GuideTurnCue`) |
| At the spot | a green ring round a see-through box | the ring shows only while no sensor stands there (`GuideRing.isShown`); the sensor is a 90 percent solid body, shaded per face and tinted green on the green, grey off it, with a dark solid screen on its front (`SensorGhost.bodyOpacity`, `screenBrightness`), fully solid with Reduce Transparency, white once placed |
| The green near an edge | right up to the box's edge, so the sensor on its last row hung 1 cm over | cut 5 cm in from the box's edge (`MonitorPlacementSpots.edgeMarginMeters`, half the sensor plus its 1.5 cm), so the sensor anywhere on the green lies on the top; the marked square too |
| The real edge | the green nearest a look that saw the floor wasn't drawn | a part of the green is drawn only while it lies 10 cm nearer to a reading of the top than to a look that saw through (`realEdgeMarginMeters`), and the spot the guide leads to moves in to where the whole sensor lies on drawn green (`MonitorPlacementTarget.footing`); a spot with no such place is left for the next |

All numbers are about people and the sensor, not tuned to any room; the tests use made-up rooms (a table between the
person and the spot, an L-shaped room, a doorway, the person walking along the way, a desk whose box reaches past its
back edge). What only the iPad can show: how the faint copy looks through a real wall and over a rug, and how the
big arrow feels while turning.

The review of task 116 changed these:

| Finding | Now |
|---|---|
| M1: on boxes that aren't a whole number of 5 cm cells the green started 8 to 10 cm in, and shelves 21 to 29 cm deep lost their spot | The green is cut at the line 5 cm in from the box's edge (`MonitorPlacementPatch.inset`), on the scan's green and on the live top, so it starts at 5 cm on any box; every shelf from 21 cm deep has a spot. |
| S1: a target behind gave the same down arrow as "tilt down" | Straight behind, the big arrow sits at a side and points to the shorter turn; it keeps that side until the target is 15 degrees past straight behind. The down arrow is only for a target in front and below. |
| S2: the strip's start was measured on the corner to corner way but drawn on the rounded one, so it stopped short after corners | The person's place is measured on the rounded way the strip is drawn on (`GuideRibbon.progressMeters`). |
| S3: the spot could move along a long top away from where the route ends | When the spot moves more than 0.3 m to where the sensor fits, the target moves there and the route is made once again to end there. |
| S4: early readings could take all the green away and the outline cut every side | The outline of where the top was read cuts only once every probe point had its look, and only the sides where a look saw through; a spot isn't left for that until then. |
| S5: a spot behind a wall counted as in view | A spot with a wall of the scan between it and the person counts as out of view for the big arrow. |
| S6: VoiceOver could say one side for the big arrow and another for the hidden small one | While the big arrow shows, VoiceOver says only its label, which names what it points at ("Arrows to your right", "Green spot behind you"); the line under it isn't read twice. |
| S7: the faint strip showed through every wall | The faint copy is drawn only for the part of the way in the person's own space, up to the next wall or doorway (`SensorSpotGuide.ownSpaceMeters`). |
| m1: nothing marked the spot up close while the aim was elsewhere | The ring marks the spot while the sensor stands more than 15 cm from it, never round the sensor. |
| m2: an old way was kept after the person reached the spot from the far side | It is kept only while the person is within 0.8 m of it. |
| m3: the big arrow's line had a fixed size | It follows the text size, wraps inside the screen, sits on the side of the arrow toward the screen's middle, and is solid with Reduce Transparency. |

### Task 119: arrows that are never cut off, on to the table, and the white sensor

The owner tried build 100: "why do the arrows seem to get cut off and stopped??", then "it wasnt an arrow fade it was
arrows getting cut off", "as if the arrows are animated within a box and that box has a certain width", and "restyle
the co2 monitor a bit to make it more like the white box from before". An independent audit of what the camera draws
(the visuals audit) found the same cause and more.

| What | Build 100 | Task 119 |
|---|---|---|
| How the chevrons are drawn | one picture scrolling along one strip, so a chevron sliding into its end, out of its start, or past the faint copy's end was sliced | each chevron is a small whole picture of its own placed along the rounded way (`GuideChevronTrail`); only chevrons wholly between the start and the end are drawn, and each fades in over its first 10 cm after the start and out over its last 10 cm before the end |
| The strip's start | jumped 15 cm at a time as the person walked, slicing the nearest chevron; 0.4 m ahead of the iPad | glides with the person at most 2 m a second, forward and back (so turning round fades chevrons in near the feet); 0.25 m ahead of the iPad, which is held out ahead of the body; the faint copy's end glides too |
| Where it ends | 0.35 m before the table, where the route ends | the route still ends there (where a person stands); the strip goes on in a straight step to 10 cm before the table's edge, short of a chair in the way and never through a wall (`SensorSpotGuide.stripPoints`) (task 122: the small soft mark where to stand, `GuideStandMark`, is gone, as the owner didn't know what the green circle on the floor was); the chevrons of that last step are drawn over real things at full strength, so the table's live mesh or a threshold never cuts them in two; once hidden at the end the strip shows again only 10 cm back, so the strip doesn't shimmer while the person stands at its end |
| Up close | from 1.6 m the strip dropped to a quarter strength and its faint copy went | the same strength (0.9) and faint copy (0.35, in the person's own space) in every phase (`GuideStrip`) |
| Its floor | a reading straight down under the iPad, taken within 5 cm of the scan's floor, the strip rebuilt for every centimetre | readings over the strip 0.6 to 1.4 m ahead, the middle of the last five within 2 cm of the scan's found floor (`GuideFloorReadings`), the strip gliding to a new height over 0.3 s, 3 cm over the floor |
| A new route or another spot | the strip blinked out until the new route was found, then snapped | the old strip stays until the new one is ready, then fades out while the new one fades in |
| The big arrow | "the spot" up close and "the arrows" far, so it flicked between them at the 1.6 m line (70 ms apart in the log) | "the arrows" while at least 0.6 m of them is drawn, else "the spot"; what it shows changes at most once a second (`CO2GuideTurnCue.holdSeconds`); the hint card and Done count as covering the strip |
| The sensor | tinted green or grey, a dark screen, standing 1.8 cm inside the drawn green | a white box with a light grey screen, standing on the drawn green at the green's own height whatever the aim's reading (`SensorGhost.standingPoint`, the same for the app and the harness), a soft green or grey glow at its base breathing gently (steady with Reduce Motion, solid with Reduce Transparency), solid white with no glow once placed; it glides to its place and turns smoothly, and fades in after a jump |
| On a table and on the floor | drawn in whatever order distance gave | one fixed order on a table (the green, its dashed edge, the ring, the shadow, the glow, the sensor) and on the floor (the chevrons, the last step, the faint copy); see-through pieces write no depth, so none notches another |
| The 1.6 m line | the pin, the ring and the sensor popped | each fades over 0.3 s (0.2 s with Reduce Motion) |
| The green | appeared and moved at once | fades in and out over 0.25 s; a little stronger (0.25 and 0.4), near solid with Reduce Transparency |
| Pictures | small, without smaller sizes, so soft up close and shimmering far | four times the pixels with mipmaps and some anisotropy (chevrons, dashes, ring); a lighter chevron green with a wider white rim |
| The aim marker | a 54 pt disc over the sensor's screen | a small dot while the sensor stands at the aim; VoiceOver hears "Good spot" once when the aim lands on the green |
| The panel's line after Place Here | "Set the sensor on the green" | "Placed" (`AppMessage.co2GuidePlaced`, information) |
| A spot on the floor | "Set it on something table high here" | "Set it on a table or shelf near here" |
| Vents and samplers while placing | drawn over everything | drawn faint |

The recorder says what the strip draws whenever it changes: `co2 guide strip drawn start= end= ofRoute= faintTo=
opacity= hiddenBecause=` (none, noSpot, placed, noRoute, reachedTheEnd or placeNotConfirmed), with the start and faint
end as drawn (glided) and the drawn strength (with Reduce Transparency), at once when it shows, hides or a new route is
drawn (a flip back to what it just left at most once a second), otherwise when an end moved 25 cm and a second has
passed. The big arrow keeps its kind for a second but follows the iPad's turn at once; VoiceOver hears "Good spot"
each time the green is reached again, at most once every 3 seconds.

### Task 122: the sensor on the counter, arrows that never cross a wall, and no green on the floor

The owner, build 101: "the box is too high above the countertop", "the arrows arent going around furniture sometimes",
"Really it's more that the arrows shouldnt go through walls if possible", "there was a green circle on the floor and I
dont know why", and in a living room the arrows did not show at all.

| What | Build 101 | Task 122 |
|---|---|---|
| The sensor's height | stood on the drawn green, 2.5 cm over the measured top | stands on the measured top, 4 mm up; the green is drawn first and writes no depth, so the sensor shows whole over it |
| The top's height | the lowest group of readings that agreed; the LiDAR reads one top 2 to 4 cm higher or lower from look to look, so the green and the sensor hopped | the mean of the middle half of the top's 40 newest readings within 4 cm of the level (`MonitorSpotLiveTops.sameLevelMeters`), so it holds still in the middle of them |
| A reading near the top | within 3 cm counted as the green, so a high reading put the sensor on itself now and then | within 4 cm is the top (a book 6 cm high still keeps its own height), for the sensor and Place Here alike |
| The green's shape | the aim's readings (wherever the aim lands) moved the outline of where the top was read, so the green near an edge was redrawn many times a second and the guide gave up and took the spot back | only the probes' readings say where the top is |
| Where the route starts | the nearest free floor within a metre, even across a wall (from a bathtub's box by a wall the route went through the wall and round through the next room) | the nearest free floor on the person's side of every wall; with none, the straight line toward the spot when it crosses no wall, else nothing, and the big arrow points |
| Where the route ends | within 0.35 m of any edge of the spot's table, so on a long cabinet it ended at the far end, out of reach | in front of the spot: within arm's reach of it, or at the table's edge nearest it |
| The chevrons | could lie on furniture (from the feet in a box the scan drew big, a rounded corner, a chevron wider than the way's line) or on a wall (from the feet by a wall) | never on a wall or a piece of furniture: those parts are left out, and the chevrons fade out before them and in after them, as at the strip's ends (`SensorSpotGuide.chevronBlockedMeters`) |
| Green on the floor | a soft disc where the route ends (`GuideStandMark`); a green square, a dashed ring, the ring and a green glow for the marked spot of a room with no tops | none: the disc is gone, and a marked spot on the floor draws nothing green (it still leads the arrows and the words) |
| The line under the aim | named the nearest sofa, bed, chair or door first, even on the floor, so it flipped as the aim crossed the room | too low or too high comes first: on the floor or a seat it says "Put it on a table or shelf" |
| The recorder | | `co2 guide sensor heights` (the base, the green, the live top and the reading, above the floor), the route's straight line and how far the spot is, why there is no route, the marked spot's top and its height |

### Task 128: offline checks on frozen rooms, every build

Frozen copies of the owner's rooms (outside the repository) are checked once per build with no iPad, so the spot,
the green and the arrows can be compared with numbers from build to build (the AR testing plan, section 6). The
controller runs `Scripts/frozen-room-checks.sh <rooms folder> <results folder>`, which runs `FrozenRoomChecksTests`
through `buildq --here` (the rooms stay on this Mac). Rooms are read in place and printed as Room A, B and on, by
folder name. A room with fewer than 4 walls or no floor (the small self test rooms) is skipped and says so; a run that can check no room fails. The script refuses folders inside any git checkout or `.git` folder. The checks
themselves are tested on made-up rooms (`FrozenRoomCheckRulesTests`).

| Check | What it does | Fails or reports |
|---|---|---|
| C1. The arrows | The guide's route to every spot of the room from starts every 20 cm over its floor, with the strip, its rounded corners and the drawn chevrons (`GuideRouteReplay`, shared with `GuideRoomReplayTests`). One line per room: spots, the starts of each (and how many end out of arm's reach of it), the nearest a chevron came to a wall, to furniture, and to the spot's own top | Fails on any wall crossed or chevron on a wall or furniture, a spot whose guide can't be made, and a spot no start reaches |
| C2. The spot's error budget | For the spot the guide leads to first: how far it is from where the scan began, the green's depth and width through it, how far it is from the green's edge (in any direction) and from the top's edge (in the top's own frame), and the box's RoomPlan confidence (captured-room.json). The budget is the scan's own limit at that distance ("Position accuracy" in AR-SESSION-RULES.md: 3 cm plus the distance times the tangent of 0.5 degrees) plus 10 cm for the come back. Moved by the whole budget, the green's middle stays on the green, leaves the green but stays on the top, or leaves the top. When it doesn't stay on the green, it names another top, nearer or with a deeper green, that holds it better | Reports. The budget adds the upper ends of two errors, so it is a bad visit, not the usual one, and the spot is chosen for its room (the green with the most area), a product rule; a failure would only stay red until that rule changes. C4 catches the day the answer changes |
| C3. Box error | Every box moved 5 cm along each of six directions (with no turn and with a 2 degree turn either way) and turned 2 degrees alone: 20 ways, then the same 20 for the chosen top alone (RoomPlan's error is one per box). The spot choice runs again on the moved boxes, and the green drawn on the boxes as scanned is laid over the moved top | Reports a change of top, a sensor at the spot hanging off the moved top, and a move that leaves less than 95 percent of the green over the moved top |
| C4. The same answer as last build | Writes each room's spot (its top and place), the route's length from where the scan began and its mean from all C1 starts, the chosen green's area, all green and the number of patches to a new file in the results folder (`frozen-room-checks-<time>.json`, to the millisecond and never replaced, by folder name), and lists what changed since the newest earlier file. The first run makes the baseline. A run that checks no room writes nothing and fails. A line never names a folder: a room gone from the folder is "a room no longer in the folder", and a checked room that lost its spot says "checked, no spot this time" | Reports: a change is fine when a task asked for it, and the controller reads the list |
| C5. The box against measured points | When a room folder has `level-points.json` (task 129: `{"version":1,"savedAt":"...","points":[[x,y,z],...]}`, in the scan's world numbers, points of level surfaces 0.3 to 1.6 m up), the share of each green, in its own 5 cm cells, that has a measured point within 3 cm of its height (each cell looks half a step of the points' grid wider on each side: `gridMeters` in the file, else measured from the points). The points are in the scan's own frame, and since task 133 so is the green: the camera finds it on the room model moved by `scanFrameOffset` (`CameraRoomModel`), so C5 judges it there. When scan-alignment.json has a `scanFrameOffset`, it also gives the share of the green found at the model's own numbers, where build 102 and before drew it; a gap between the two is what task 133 fixed. Without the file it says "no measured points" | Fails when the chosen green has less than 80 percent, as the plan says, and on a file it can't read whole (not the agreed JSON, another version, a point that isn't three numbers); other greens are reported |

### Task 133: the green and the arrows in the scan's own frame

The camera's live world is held on the scan's own frame, and every position the camera takes (Place Here, the vents,
the samplers) lies in it. Since task 118 the end of a scan can measure that RoomPlan's room model lies off that frame,
by a turn about the vertical and a shift on the floor plan of up to 30 cm and 5 degrees (`scanFrameOffset` in
scan-alignment.json). The position check already lined the live room up with the model moved by that offset. The
placing screen did not: it drew the green at the model's own numbers, so in such a room the green, the spot, the
white sensor, the arrows' walls, door gaps and furniture, and the live tops it looks for all lay off the real
furniture by the offset.

| What | Before | Task 133 |
|---|---|---|
| The model the placing screen reads | room-geometry.json as saved | the same model moved into the scan's frame, read once when the screen opens (`CameraRoomModel`, `ProjectStoring.loadGeometryInTheScanFrame`) |
| The green, its patches, the spot, the guide's walls, door gaps and furniture, the live tops, the white sensor and Place Here's ray down | off the real top by the offset | on the real top: all of them come from that one model |
| The visit measures (task 127: support, overlap, clearances, error at the spot) | measured a green drawn off its top | measure the green where the camera draws it |
| "Place the CO2 Sensor Now" on Room Scanned (whether the room has green) and the CO2 page's check of where a reading's sensor sat | the sensor's place and the vents from the camera against the model's numbers | against the moved model |
| The position check | the moved model | the same, through the same rule, so the offset is applied once |
| A room without an offset (every room scanned before task 118, and every offset measured weak, within 2 cm or not at all) | | exactly as before, to the bit |
| What is stored | Place Here's point in the scan's frame; a sampler placed in Review in 3D (a tap, a move, a typed position, a used suggestion) on the saved model's numbers | both in the scan's frame: Review in 3D reads the same moved model, so a sampler placed by hand and one placed with the camera at the same real spot are stored at the same place. room-geometry.json keeps the model as RoomPlan made it. An older file of a room with an offset is moved into the scan's frame once when the room opens (`HandPlacedFrame`, rule 12 of AR-SESSION-RULES.md) |
| The suggestions in Review in 3D | worked out on the saved model, so in a room with an offset they stood off the real room by it | worked out on the moved model, in the frame they are stored in |

The offset has no height part, so the floor, the true floor shift and the scan's own floor are unchanged by the move.
Tests: `CameraRoomModelTests` (a made-up room with an offset of 3 degrees, 30 cm and -10 cm), the model test in
`CO2GuideModelGhostTests`, and `GuideRoomReplayTests.testTheCameraModelOfTheRoom` on a room folder. None of the owner's
frozen rooms has an offset, and all 15 with a scan give the same model and the same green as before.

### Task 132: spots with room for error

The owner, build 102: "It looked like the green thing was way. way off the table". Task 128's offline checks showed
that a bad visit (a 2 degree turn left uncorrected, about 15 cm at a spot 3 m from where the room was checked) puts the
green partly off its top when the spot sits near a top's edge or on a narrow top. The rules are in
`MonitorPlacementRoom`; every number is about the sensor, people and the iPad's position error, not tuned to any room.

| What | Before | Task 132 |
|---|---|---|
| The spot on a green (the pin, the guide's end, the ring) | the point with the most room to the green's own edge, which on a green cut by a rule (a metre from a bed) is the green's middle, near the top's end | of the points where the whole sensor fits on the green (and so passes every check), the one with the most room to the top's real edges, counted up to 30 cm (`topRoomCapMeters`): the top's edge (or its wall, when the box reaches through it), a sink or stove set into it, a thing standing on it (`MonitorPlacementPatch.topOutline`); then the most room on the green. On a plain green both are its middle |
| Which green comes first | the largest | still area first: of the greens left, those at least half as large as the largest (`closeAreaShare`); of those, the one whose spot keeps the most room after a 2 degree turn (`badVisitTurnRadians`) about the worse of the room's middle and where the scan began, so more room to its edges and nearer both, where a turn moves it least; within 1 cm of that, the larger (`MonitorPlacementRoom.order`). Another Spot follows the same order, and the first is drawn a little stronger |
| The marked spot (no green in the room) | moved 5 cm in from the top's edge, with its square kept inside that line, so the point sat on its own square's edge | placed in its square as a floor spot is chosen (review 2): of the old point, the point 10 cm in from the top's real edges (its sides, a sink, a thing on it) and the square's middle, the fewest rules broken, then 10 cm of room, then the farthest from what it breaks, then up to 30 cm of room; so a point that passes every rule is never moved onto a rule's wrong side, and extra room never costs distance from a bed. Each candidate is judged where it would go, and what it breaks is judged there |
| A spot on the floor (no tops at all): where | any floor point not under furniture, so in one room the gap behind a wall hung sink, 1 and 2 cm from two walls | only where the whole sensor fits 5 cm clear of every wall and piece of furniture standing on the floor (a hung sink too) |
| A spot on the floor: reached | | near the free floor the guide's route reaches (`SensorSpotGuide.freeFloor`, filled once per room from its doors; the main part is the region with the most doors, then the most floor; with no door, the largest free floor inside the walls), within arm's reach (0.7 m) with no wall between, so never a pocket behind cabinets. The guide confirms the pick, at most 10 times; when it confirms none, the fill's best point is the spot and the placing screen's recorder says so |
| A spot on the floor: room to stand | | the floor the route reaches must hold a circle 40 cm across (`standingRoomMeters`), a person's stance, clear of walls and furniture, its middle on the scanned floor (measured with half a cell to spare, and to walls and furniture only, since a scan draws the floor a few cm short or past the walls). A scan's 20 cm strip of floor gets no floor spot; a 50 cm hall or a toilet room with 45 cm in front of the toilet does |
| A spot on the floor: order | | the fewest rules broken, then room from walls and floor furniture counted up to 10 cm (the sensor and a hand, and room for the arrows), then the farthest from what it breaks (a sensor in a sleeper's breath reads the person, not the room), then room counted up to 30 cm, so it doesn't walk into the room's path |
| A spot on the floor: none | | with no such point the room has no spot, and the guide says it can't find a best spot. A room with a floor and no walls gets no floor spot (the guide needs walls), so the aim's "Best spot in this room" isn't shown there |
| A toilet (review 3) | not a seat for the sensor | a seat, as a chair or a sofa, for where the sensor goes: the advice, the aim ("A bit farther from the toilet") and the spot choice, since a person sits there. Review 4: not for the fresh air estimate or the export: `monitorNearPeople` and `nearestSeatOrBedMeters` still count sofas, chairs and beds only, as docs/EXPORT-FORMAT.md says. The sampler guidance's seats are unchanged |
| The marked spot among tops (review 4) | the candidate breaking the fewest rules, then the least shortfall | compared as the floor is: the fewest rules broken, then 10 cm of room to the top's real edges, then the farthest from what it breaks, then up to 30 cm, so a spot squeezed between a sink and the counter's edge loses to one with room |

The room's middle is the middle of its walls' feet, each wall counted by its length. Review 1 of task 132 took the turn
about the worse of that and the scan's start, since "Position accuracy" measures from where the scan began and a later
visit's correction doesn't always run. Review 2: the Room Scanned screen asks only whether there is green, so it skips
the floor search (`searchesTheFloor`), and both screens pass their cancel to the search, which stops between tops and
between tries. The arrows replay (`GuideRouteReplay`) counts starts outside the walls apart: from
there, with no door to start from, a straight line toward the spot is the guide working, not a fault. The patch itself (the green) is as it
was. Nothing of the green's glow, the sensor, Place Here or the route changed. Task 128's C2 above says the spot is chosen by
area; since task 132 that is area first, then the room a spot keeps after the turn.

## Changes

- Version 1 (2026-09-27): the ten principles and how a suggestion is made.
- Version 2 (2026-09-27): the tripod switch ("I have a tripod"); the "No tripod needed"
  alternative may stand closer than 1.5 m to the other picks; without a tripod, breathing
  height may be relaxed for furniture tops down to an intake of 0.40 m; when nothing can be
  suggested, the rule that removed the last candidates is named.
- Version 3 (2026-09-28): the current door and window states are read; an open or partly
  open window counts like a door (not suggested closer than 1.0 m, preferred 2.0 m), a
  closed window stays a weakness below 1.0 m; "Why here?" names the door or window and its
  state.
- Version 4 (2026-09-28): principle 11, which way the sampler faces, with its numbers in the
  table; the facing is kept when the suggestion is used and recorded as suggested, or as
  changed by the user when it was turned.
- Version 5 (2026-09-28): an AerosolSense never stands on a tripod (principle 9); its floor
  spot is a last resort, said below breathing height.
- Version 6 (2026-09-29): toward the return (principle 3) is the strongest reason and counts
  by degree (all from 1.0 to 2.0 m, falling to a quarter at 5.0 m, half within 1.0 m, a
  quarter within 0.5 m, at most half on the supply side). New weights: toward the return 25,
  out of the supply stream 20, breathing height 20, near people 15, doors and windows 8,
  walls and corners 7, other sources 3, central 2. The sentence names the return first, and
  "Why here?" gives the distance to the return and to the supply. The rules that remove
  spots are unchanged. Asked for by a TestFlight tester; sure: medium.
