# Sync: the app sends everything straight into the lab's LabKey folder

Task 81, 2026-10-15. The owner: "prepare the direct path if we can do it entirely by writing. Basically I wanna avoid
authed backend services whenever possible, and I don't want auth." So there is no relay and nothing to run anywhere:
the iPad writes into the lab's project folder on its LabKey server (`LabKeyClient.defaultBaseURL` and
`defaultFolderPath`; below they're written `<lab server>` and `<lab folder>`) with one service account that can only add. Everything the app does is an append; the lab's saved queries show the current state.
The design is in `docs/superpowers/specs/2026-10-13-labkey-relay-design.md`, section "The direct path". Where this
document and the code disagree, the code is right and this document has to be corrected.

The rules live in the package, `Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore/Sync/`; the engine that runs
them on the iPad is `IndoorAirMapper/Sync/`.

## The person's answer comes first (`ConsentRule`, `SyncSendGate`)

Nothing goes to the lab before a person agreed to the current version of docs/PRIVACY-POLICY.md. The app shows the
consent screen (`ConsentView`) instead of its other screens until the answer is in; an existing install sees it once on
its next launch and stops sending until then. A build without a key doesn't ask, since it can't send. "Continue without
sending" gives the whole app with sending off. Settings, Sync has the switch "Send to the lab" and About has the policy.
On an iPhone the consent text still says "this iPad's model and ID": the policy defines "iPad" as the iPad or
iPhone the app runs on, so the approved, versioned consent text stays as it is (the controller's ruling on audit PRES-13).

| Piece | What it does |
|---|---|
| `ConsentRule.currentPolicyVersion` | Raise it when the policy changes: everyone is asked again, and nobody sends until they answer. Change the number in the policy too (a test holds them equal). |
| `ConsentStore` | The answer (version, choice, date) in `UserDefaults`, key `consent.record`. The answer stays there; a yes to the current policy also goes to the lab as a small record of its own (`ConsentLabRecord`, below), a no never does. An unreadable answer counts as none. |
| `SyncPolicy.hold` | `.noConsent`, right after `.notSetUp`. Every way in (`run`, the end of a session's logs, the big file handoff, the processing task) already asks this hold. `syncNow`'s force doesn't get past it. |
| `SyncSendGate` | The last step: `LabKeyClient.run`, which every PUT, POST and token request passes, throws `notAllowed` when the gate is shut, and no request leaves. The tests count the requests. |
| `answerConsent(.declined)` | Shuts the gate, cancels the run under way and the waits, and cancels the uploads the system holds (`SyncBackgroundUploads.cancelAll`); a launch that hasn't agreed cancels them too. A file the lab already answered for stays there. |
| `SyncBackgroundSchedule.catchUp` | Takes back the request to iOS without consent. |

The one exception is the DEBUG check against the lab (`-syncTestAgainstLab`, below): it has its own store and a gate
that is always open, and it never ships.

After agreeing, the iPad sends everything it holds that the records don't, except what was recorded while sending was
off: that stays on the iPad unless the person sends that room from its screen (below).

### The lab's record of each yes (task b99, `ConsentLabRecord`)

The legal review of 2026-11-14 (N8): with the answer on the iPad only, the lab can't show who agreed and when. So a yes
to the current policy goes to the lab as one small JSON file, with the same PUT (`If-None-Match: *`) and the same done
bookkeeping as the other files, right after the Devices row (`SyncRunOrder`), so even a short run delivers it.

| What | Rule |
|---|---|
| Where | `devices/<deviceID>/consent/consent-v<policyVersion>-<answeredAt as yyyyMMdd'T'HHmmss'Z', UTC>.json`, for example `devices/<id>/consent/consent-v2-20261115T093005Z.json` |
| What it holds | six facts, sorted keys: `deviceID`, `policyVersion`, `choice` ("agreed"), `answeredAt` (ISO 8601 UTC, to the second), `appVersion`, `appBuild`. Nothing else: no name, no device name |
| When it is due | the answer is a yes to the current policy (`ConsentRule.allowsSending`) and the consent folder's `sync-record.json` doesn't list its name. No answer, a no, or a yes to an older policy is never due |
| Once | the answer (created, or already there) goes into `sync-record.json` in Application Support/Sync/consent, where the file itself is written first. A refusal or no answer leaves it due; the next try sends the same bytes under the same name, so a send that landed is answered "already there" |
| History | a new answer (a new policy version, or off and then on again) has a new date, so a new name; the lab keeps every yes. The no in between is not sent |
| An answer from before this build | a stored yes to the current policy goes on the next run as it was recorded, with its own date |
| A no | never sent: nothing is due, and the run itself is held (`SyncPolicy.hold` `.noConsent`, the gate) |
| A refusal of the lab | written in the flight recorder (`consent record refused: ...`), the run goes on and tries again with the policy's waits; a refused key or a lost link stops the run, as for any file |

The rules (the name, the place, the contents, when it is due, the send) are in the package; the engine calls
`ConsentLabRecord.sendIfDue` after the Devices row. A UI test keeps the record for its launch only. The check against
the lab has no answer, so it sends no record.

### The lab's term map (task b102, `OntologyLabRecord`)

The owner, 2026-11-15: matching to the lab's ontology matters, and LabKey isn't the ontology. So the lists and their
columns stay as they are, and the term map rides beside them: `OntologyTerms.json`, the same file every export ZIP
carries (docs/EXPORT-FORMAT.md), made by `Tools/ontology-terms.py` from the lab's `lungfish.owl.ttl`. For each list
column, export field and saved word it names the term of the ontology (IRI and label), or null for app bookkeeping.

| What | Rule |
|---|---|
| Where | `devices/<deviceID>/ontology/ontology-terms-v<ontology version>-<first 12 of the map's SHA-256>.json`, for example `devices/<id>/ontology/ontology-terms-v4.18.0-1a2b3c4d5e6f.json` |
| What it holds | the file as the app ships it (`IndoorAirMapper/Resources/OntologyTerms.json`), byte for byte |
| When it is due | with a yes to the current policy (`ConsentRule.allowsSending`), as every file, and when the ontology folder's `sync-record.json` doesn't list its name |
| Once | once per device per map: the answer (created, or already there) goes into `sync-record.json` in Application Support/Sync/ontology. A refusal or no answer leaves it due; the next try sends the same bytes under the same name |
| A new map | a new ontology version, or a corrected map under the same version (fix round: the ontology's version did not move through the PR's last ten commits), has new bytes, so a new name the add-only key can add; the lab keeps every map, and old rows read with the map of their time |
| The order | right after the record of the person's yes (`SyncRunOrder`), so even a short run delivers it |
| Refused before any PUT of the run went (task b101) | it waits like the record of the yes (`SyncRunPuts.waits(.ontology)`) and goes again at the end of the run once a PUT went; when none went, the run ends as "the key was not accepted" |
| A map that can't be read | nothing goes (it can't happen with the shipped file; a test reads it) and the flight recorder says `ontology terms not sent: ...`; a refusal of the lab says `ontology terms refused: ...` |

A package test fails when `SyncRows` writes a column, or the app saves a word for a choice, that the map has no entry
for: add it to the table in `Tools/ontology-terms.py` (a term, or None on purpose) and run the script again.

## Recorded while sending was off (task b85a, `SyncOffMarks`)

The owner, 2026-11-06: "Make sure if someone decides to send to the lab later that any data they recorded while they are
not sending to the lab is not sent."

"Off" is the person's no: Send to the lab is off (`ConsentChoice.declined`) in a build with a key. Pause sync isn't off
(what's recorded while paused goes later), and a build without a key never asked, so nothing it records is marked.

The unit is the room, and the mark sticks. A room that is made, or has anything saved into it, while sending is off gets
a small hidden file in its own folder, `.stays-on-this-ipad.json`. From then on nothing of it goes: no files, no rows, no
pictures, no CO2 readings, also what is added to it after sending is on again. A project made while off stays on the iPad
with all its rooms. A project whose own details (project.json) are saved while off (that includes making or deleting one
of its rooms, which rewrites project.json) keeps them: project.json and its ProjectVersions rows never go again, the lab
keeps what it already has, and the project's rooms go or stay one by one. A room that goes in such a project carries the
project's id in its folder and its RoomVersions row, as every room does; the lab needs no new project row for it.

| What marks | When | Where |
|---|---|---|
| The store's writes while off (rooms, annotations, geometry, airflow, scans and models, photos, training pictures, vent thumbnails, project.json) | before and after the write, so a write that began while off is marked even if sending is turned on before it ends | `ForwardingProjectStore` with the engine's `SyncOffSwitch` |
| Everything written while off past the store (the CO2 readings and sessions, the scan pictures, the answered vent pictures) | when sending is turned on again: every room with a file dated in the off time is marked, and every project whose project.json is (made in it: all of it) | `SyncOffSweep.markRecordedWhileOff`, before the gate opens |
| A CO2 reading that ran through the off time (fix round 1) | on the same walk: a room with a session in `co2-sessions.json` that started before the walk and wasn't stopped before the "no" is marked, even though the reading wrote nothing into the room then (its minutes sit in the sensor until the stop). So no minute of such a reading ever goes, not even the ones measured while sending was on: the room is the unit. A sessions file that can't be read marks its room too | `SyncOffMarks.co2RanThrough` |
| A delete of vent thumbnails while off | like every other store write | `ForwardingProjectStore.deleteCandidateThumbnails` |
| An existing install | on the first launch of this build, only when the answer is no right then: every project and room | `SyncOffSweep.markForExistingInstall` |

The iPad's own bookkeeping (`sync-record.json`, `people-check.json`, the mark) doesn't count as recording.

| Where a mark is checked | What happens |
|---|---|
| `SyncPlan.make` (the work list) | a marked room isn't read at all; a project made while off is left out with its rooms; a project with held details has no project.json in its list |
| `SyncEngine.perform` (the walk) | the room or project is looked at again before its files and skipped when it has a mark now |
| `SyncEngine.send` (each file) and the rows | `SyncOffMarks.keepsBack` looks at the folders above the file right before it goes; the room's and the project's rows look at the marks again |
| The big file handoff | `keepsBack` before a file is handed to the system |

The decisions are one pure rule in the package, `SyncOffState`, kept with the answer in the defaults (written before the
answer):

| Decision | Rule |
|---|---|
| The first launch of this build | decided once, from the answer saved at that launch, in a build with a key; "no" then owes the walk that marks everything (`sync.offMigrationOwedSince`) until it has written every mark, even if the person says yes before it succeeds |
| Turning sending on after a "no" | owes the walk from the earliest "no" not walked yet (`sync.offSweepSince`) |
| A walk done | only when every mark and the log cut were written; a "no" while it ran keeps it owed |
| A walk failed (the store can't be read, the log record can't be written) | still owed: the gate stays shut, and it tries again when the app comes to the front or on the next launch |
| The gate | open only for a "yes" to this policy, with no walk owed and none running |

The walk has no end date: a file written in the second or two after the "yes", before the walk reaches its room, marks
the room too. That only sends less. A file copied in with an old date (`importArtifact` keeps the source's date) is not
seen by the walk; the store's own mark covers it, since that copy goes through the store.

Logs: on the same walk, every log file written to in the off time counts as sent up to its size then
(`LogSendRecord.cutOff`), so its lines of the off time never go (nor unsent lines before them in the same file, which
only sends less). Such a file never goes whole again, only what is written after the cut, as a piece, and its AppLogs
row counts the warnings of that piece only. The walked off times are also kept in the defaults (`sync.offLogWindows`,
the newest 20): when the log record is lost or can't be read, a file written to in one of them goes not at all.

No id of a room that stays (or of a project made while off) goes in a log line: every log file or piece is sent with
those ids replaced by "held" (`SyncLogs.redact`, the ids from `SyncOffSweep.heldIDs`). When the rooms that stay can't
be listed, no log goes that run. The app's own lines about the marks carry no ids at all.

The flight recorder notes each mark ("a room recorded while sending was off: it stays on this iPad", the walks'
counts) and each run's count of what it kept back ("kept on the iPad, recorded while sending was off: rooms=2 ..."),
without ids.

### The room's question (task b86a, `SyncOffChoice`)

The owner, 2026-11-06, on build 82: "replace this with 'This room was not uploaded to the lab. Would you like to upload
it?' or something and then a button to do so or not." So b85a's line on a marked room's screen is now a question,
asked once per room while sending is on, where the Review pictures card would be: "This room hasn't been sent to the lab.
Send it now?" over the buttons Send to the Lab and Keep on This iPad (`AppMessage.roomNotSentQuestion`, shouldKnow). A
room the lab already has an earlier version of (its send record lists a file) asks "This room's changes haven't gone to
the lab. Send them now?" instead. When the room's project is held too (its details, or made while off), "Its project's
details go too: the name, date, site, and notes." sits under the question: those are the fields of
project.json and its ProjectVersions row. The answer is the person's consent for that room alone.

Fix round 1 of the review:

| Case | What happens |
|---|---|
| The turn-on walk is owed or running (`SyncEngine.offWalkPending`) | Nothing asks and the menu row waits (`SyncOffChoice.asksOnScreen`, `offersMenuRow` take `walkPending`), and the engine refuses an answer then: the walk would mark a room let go before it ran again, and the answer would be lost |
| The answer can't be written (a full disk, a folder that can't be listed) | Nothing changes and nothing goes; the screen says "Your answer couldn't be saved, so this room stays on this iPad for now. Try again." (`AppMessage.roomAnswerNotSaved`, shouldKnow) under the question, or under the menu row; the flight recorder notes it |
| The ids in project.json | When a project is let go with one room, its project.json lists the ids of all its rooms, also of rooms that stay. Accepted: an id carries no data of the room, and project.json already listed the ids of rooms recorded into while off whenever it went while sending was on (b85a) |

| State (`SyncOffRoomState`, the export's `labChoice`) | Where it lives | What goes |
|---|---|---|
| `notRecordedWhileOff` | no mark, no record | everything, as before |
| `notAskedYet` | the mark without an answer (every b85a mark reads so), or the room stays with a project made while off | nothing; the question shows |
| `keptOnThisIPad` | the mark with `choice` `keptOnThisIPad` and `answeredAt` | nothing, for good; no question; the row "Send This Room to the Lab" with the room's other actions asks again in an alert |
| `sentToTheLab` | no mark; `.sent-after-sending-was-off.json` (hidden, never sent) keeps the old mark with `choice` `sentToTheLab` and `answeredAt` | the room as any room recorded while on, its pictures only after Review pictures (the card shows as for any room) |

Send to the Lab, in this order so a stop halfway only sends less: when the project was made while off, each of its
other rooms without a mark of its own gets one (cause `withItsProject`), so none of them goes; the room's record is
written and its mark removed; then the project's mark (details or made while off) gets the same, so project.json and the
ProjectVersions row go with the room. Then a run starts. Keep on This iPad writes the answer into the mark (a room that
stayed only with its project gets a mark of its own). A room sent by choice that is recorded into in a later off time
gets a new mark and asks again. While sending is off nothing asks: everything stays then.

The flight recorder (`AppLog` "sync") notes each answer without ids: "a room recorded while sending was off: the person
chose Send to the Lab, project details go too=no, other rooms of its project kept=0", or "... the person chose Keep on
This iPad". The policy's version didn't change: each room goes only on its own answer.

## What the person sees

Settings has a section "Sync", under About. The owner, 2026-10-27: the status isn't an option, so it is a line with a
mark on the screen's background (a green check when everything is sent, an arrow while sending, a clock while waiting,
a pause sign when paused), with the last sent time in small type under it. Only the two switches are rows. There is
no Sync now: the iPad sends on its own.

| Part | What it does |
|---|---|
| The status line | "Everything sent", "12 pictures wait for your check" (task b114: in place of "Everything sent" while pictures wait for a check in a room that sends, with a clock), "Sending, 42 files left", "Waiting for Wi-Fi", "Waiting for power, 42 files left", "Waiting for a connection, 42 files left", "Waiting for Low Data Mode to end, 42 files left", "42 files left, trying again soon", "The lab didn't take the last send, so the iPad will try again." (task 87: the last run ended with a refusal of the lab, a list or a file), "LabKey connection is temporarily unavailable." (task 150: LabKey refused the key itself, rejected or revoked: any 401, or a 403 the client gives to the key in a run where nothing was taken; once the lab has taken a file from this iPad, a 403 on files alone is the key's role and shows the line above, while refused rows or a refused token still show this one; `SyncRunReport.keyRefused(stoppedBy:labTookBefore:)`. Rooms, readings and review go on, what waits stays waiting, the usual retry waits apply, and the next run that gets through clears it. The status code stays in the flight recorder, never on the screen), "Paused". In a build without a key: "Sync is not set up in this build", and nothing else in the section. |
| Under it | "Last sent 27 Oct 2026 at 5:30 PM", or "Nothing sent yet". |
| Use cellular | off. On, the iPad sends over cellular too. |
| Send to the lab | the person's answer (above). Off: the status says "Not sending to the lab", the other two switches go away, and the room screen shows no Review pictures card. |
| Pause sync | off. On, no new batch starts until it is off again. A batch under way goes on to its end, and big files already handed to the system go on (only "Send to the lab" stops those). |

The footer is `SyncText.footer` ("Rooms and pictures upload to LabKey over Wi-Fi while the app is open ... To stop
everything, turn off Send to the lab."); the package's tests read it from there.

### Pictures with people stay on the iPad (`SyncPeopleFilter`, `PictureReview`, 2026-10-27)

The owner: "any photos with any people in them are not uploaded". A picture of a room (a photo, a scan picture, an
answered picture) goes to the lab only once a person has looked at it on the room's Review pictures screen and left it
as "Will upload to LabKey" (with sending off the grid says "Allowed to share", and the line over it says the approval
uploads to LabKey too if the room goes to the lab later). Until then it waits on the iPad; a picture marked "Stays on this iPad" never leaves it. Neither the file,
its sidecar nor its Pictures row is sent. The room's own files, the model, the map and the CO2 readings go as before.

The room screen shows a card, "Review pictures before uploading to LabKey", while any picture waits. Its screen shows the
waiting pictures in a grid, scan pictures turned upright. Before the person looks, a people detector on the iPad
marks the ones it thinks show people as "Stays on this iPad" (since task 107 every other picture starts marked to upload,
also one it couldn't read; see "Every picture starts marked to upload" below). A tap changes a mark; Done records the
marks. The check alone isn't enough, so the person decides.

#### Every picture starts marked to upload (task 107, the owner's decision of 2026-11-25)

The owner: "the default for a picture is uploaded to LabKey, and only if the model flags it is it marked to not be uploaded."
The owner decides this. It replaces the rule of tasks 88 to 102 that a picture without an answer of the checks stays on this
iPad until the person allows it.

| Picture | Starts marked |
|---|---|
| Both checks found nothing | to upload |
| A check hasn't answered yet (still checking, or the people model isn't there) | to upload |
| No check could read it | to upload |
| The people check found a person, or the text check found writing | to stay on this iPad |

The one rule is `PictureReview.defaultMark` (the book's `checksFlagged`); `cachedMarks`, the screen's own check
(`firstMarks`), the grid's mark for a tile without one (`markWithoutAnAnswer`, now "send") and Done all use it. What
stays as it was:

- A person's own tap, Select All and Deselect All win over any default (`chosenByThePerson`).
- Nothing uploads before the person taps Done in Review Pictures, and only with sending on: the look ahead and the screen
  write only what the checks found, and only Done writes decisions (`SyncPeopleFilter` lets a picture go only with one).
- A late flag holds a picture nobody tapped. On the grid it shows the lock (`marksWithNewAnswers`). After Done, a picture
  saved for upload before its checks answered is still looked at by the look ahead (`needsALook`, since its decision
  doesn't stand yet: `decisionStands`), and a flag found before it uploads switches it to stay on this iPad
  (`SyncPeopleBook.add`, and the same when an older book is read); `lets` and the sync's last look before each file
  (`SyncFile.stillApprovedForUpload`) hold any "send" a check flagged that nobody tapped. A picture that already went
  stays at the lab.
- The places that open Review Pictures still say "Checking 12 pictures" while the checks run (`hasItsAnswer` counts the
  pictures the checks are done with), and the screen's notice after 5 seconds still names the pictures without an answer.

When the people check can't answer, the screen's own check now still runs the text check, so writing can hold the picture.
Done no longer leaves pictures waiting: the flight recorder's line counts the ones saved for upload before both checks
answered instead ("picture marks saved: stays=1 send=40 chosenByThePerson=0 sentBeforeTheirChecks=2").

Texts, before and after:

| Where | Before | After |
|---|---|---|
| Review Pictures, the notice after 5 seconds | "The iPad didn't finish checking some pictures for people or text, so they stay on this iPad. Tap one to allow it after you look." | uploads on: "The iPad didn't finish checking some pictures for people or text, so they're marked for upload to LabKey. Tap any that show someone or their information to keep them on this iPad." Uploads off: "... so they're allowed to share. Tap any ..." |
| The room card, the project screen's line, Share Pictures for Research | "The iPad couldn't check 3 pictures, so they stay on this iPad unless you allow them." | "The iPad couldn't check 3 pictures, so look at them closely before you tap Done." |

Since task 84 (build 96) the detector is RF-DETR Nano with its standard COCO weights (Roboflow, Apache 2.0,
`SyncRFDETRPeopleCheck`, `PicturePersonRule`): each picture decoded smoothly at 1,024 pixels, looked at as it is, turned
a quarter both ways and upside down; a person at a confidence of 0.5 or more in any look holds it, and an answer that
can't be trusted means the picture stays. Measured with this exact code (ledger 2026-11-24): on 1,000 Open Images
photos with a human-verified person it caught 981; it held back 82 of 2,294 home pictures (most with a real person in a
mirror, feet at the edge or a poster of a person) and 1 of 172 of the owner's room pictures. Until build 95 it was Apple's
Vision (`SyncVisionPeopleCheck`: faces, bodies, hands and person segmentation), which caught 955 of the 1,000 and held back
291 home pictures and 34 of the owner's, none with a person: its person segmentation marked plain walls as people.

Since 2026-10-31 a picture with readable text is held back too (`SyncVisionTextCheck`, `PictureTextRule`): on the iPad
only, and since task 88 (code audit H3) the same four looks as the people check (`PictureLooks`: as it is, a quarter both
ways, upside down; until then three, so text in an upside down scan picture was missed). A zero count from the three looks
is dropped for a picture still waiting and for an older "send" (review C; `textCheckLooks` in `people-check.json`), so
it is read again before it goes. A "stays" keeps its count. One word box of at least 3 letters or digits, at a confidence of 0.3 or more, is enough; a request
that can't run means the picture stays. The screen asks the person to look for papers, screens, whiteboards, badges and
anything else with someone's information, and doesn't say why a picture was marked. The words are never stored, logged,
sent or exported: `people-check.json` keeps a count of word boxes per picture (`textBoxCounts`), and no more. A picture
already decided on before this check isn't looked at again. A verdict of "no people" from before it isn't enough to let a
picture go: it still gets the text check.

Measured on the Mac on the 1,081 lab pictures, with the rule fixed first: 66 held, 38 of them not already held by the people
check, none with more than 2 word boxes. On a made-up page, text at about 1.3% of the picture's height was found and text at
about 1.1% or less was not, at any setting, so small text gets through and the person's look has to catch it.

Since task b110 (2026-11-18; the owner: "If you can do that beforehand, that would be very helpful") the iPad looks
ahead: the same two checks run on new pictures in the background (`PicturePrecheckRule`, `PictureReview.lookAhead`, the
app's `PicturePrecheck`), so Review Pictures opens with its marks on. A pass starts when the app opens or comes back
(a return within 10 seconds of a pass's start is the same moment, so a launch runs one pass), and when a camera screen
closes (the scan and placing save their pictures while the camera runs); only a camera screen closing during a pass asks
for another. The pass runs at the lowest priority; its Vision requests run at `.utility`, as on Review Pictures (at the lowest priority they never finished on a busy simulator). Before each room and before each picture,
before any file is read, it stops while a camera screen shows, in Low Power Mode, or while the iPad is hot; the next
moment starts it again. It lists only the picture folders (never the world map, the model or the room's other files) and
keeps each picture's hash by its size and change date for the launch, so a room with nothing new costs one listing. A
picture no check could read is skipped for the rest of the launch, and an answer is dropped if the file changed during
its look. It writes only what the checks found (`verdicts`, `textBoxCounts`), never a decision, so it can't let a
picture go: every picture still waits for a person's look and Done. Review Pictures still looks at any picture the look
ahead didn't get to, as before. The screen, Done and the look ahead each change `people-check.json` one at a time
(`SyncPeopleBook.update`), so none drops what another wrote, and the checks' answers never replace a book that can't be
read (Done's own way with such a book is below).

The verdicts of the check and the person's decisions are kept by the picture's SHA-256 in `people-check.json` in the room
folder, which never goes to the lab. A changed picture waits for a look again.

Task 94 (code audit SYNC-10): the book says which people check gave its answers (`peopleCheckModel`: 1 Apple's Vision
until build 95, 2 RF-DETR from build 96). A book without the number reads as 1, and its "no people" and "shows people"
answers are dropped for a picture still waiting and for a "send" nobody tapped, so today's check looks at them again. A
"stays" and a person's own tap keep their answers.

Task 94 (SYNC-17, and the review's finding 1): a book Done can't decode (damaged, or written by a newer build) no longer
locks the room's review. Done copies it aside as `people-check.unreadable-<time>.json` (never sent, never read again) and
starts a new book with every "stays" of the old one and its tap, read by its keys or, when the file is damaged, by each
`"<hash>": "stays"` still in it. A "send" in the old book is decided again. A book whose file can't be read just now (the
file itself, not its contents) is never set aside: Done says the marks couldn't be saved, as before. A "stays" is never
undone by a mark: only the person's own tap on that picture at Done changes it. Pictures sent before 2026-10-27 are already
on the lab; the app can't delete them there.

Nothing nags on a timer. The person taps nothing special: the iPad sends on its own when it can.

### The reminder to check pictures (`PictureCheckReminder`, task b114, 2026-11-20)

The owner scanned a room, Settings said "Everything sent", and the vent pictures never reached the lab: they waited on
the room's Review Pictures card, which the owner forgot. The owner: "I forgot to check pictures. Can you please implement
this as a feature such that there is a reminder or smth so people don't forget to check picture?"

The reminder rides on moments the person is already in, never on a clock and never as a notification (the owner, about
reminders: "Just poking randomly every 30 minutes seems annoying"). Each is one calm line (`shouldKnow`) on the screen's
background with **Review Pictures** as a blue text action right under it.

| Where | What it says | Review Pictures |
|---|---|---|
| The scan-finished screen, above its buttons | "36 pictures from this room wait for your check before upload to LabKey." | closes the scan as Done does, and the room screen opens Review Pictures at once (a request nobody picks up within 30 seconds runs out) |
| The project screen, under the project's summary | "36 pictures from Living Room wait for your check before upload to LabKey.", or "Pictures from Living Room and 2 other rooms wait ..." | opens the named room's Review Pictures over the project screen; after Done the line moves on to the next room or goes |
| Settings, Sync | "36 pictures wait for your check" in place of "Everything sent", with a clock | none: the check lives where the person works |
| The room screen | the card, as before | as before |

Only while this iPad sends to the lab (the person said yes and the build has a key), and never for a room that stays on
the iPad (`SyncOffMarks.roomStays`). The count is the number Review Pictures shows (the same bytes count once):
`PictureReview.waitingCount` lists only the picture folders and hashes a picture only when it is new or changed, with the
hash cache the look ahead uses (`PicturesWaiting` in the app, counted when the project screen or Settings shows and when
the scan-finished screen opens). It reminds only: nothing lets a picture go without a person's look and Done.

### Review Pictures opens ready (`PictureCheckReadiness`, task 88, 2026-11-24)

The owner, on build 96 from TestFlight after a fresh install: "before you click review pictures the tool should be
READY!" The people model took 90 seconds to load, the scan's 37 pictures were checked only after the scan closed, and
Review Pictures opened before its checks were done.

So every place that opens Review Pictures waits until every picture it would show has its answer, then opens at once
with every mark on. A picture has its answer (`PicturePrecheckRule.hasItsAnswer`) when a person decided, a check found
a person or text, or both checks found nothing: exactly the pictures the screen marks at once (`cachedMarks`).

| Place | While the iPad checks | When it can't check |
|---|---|---|
| The room screen's card | "Checking 12 pictures" with a small spinner over the Review Pictures button, which opens (task 102) | "The iPad couldn't check 3 pictures, so look at them closely before you tap Done." over a usable button (task 107) |
| The project screen's line | the same line beside its Review Pictures button, which opens | the same |
| Share Pictures for Research, a room's row | the line in place of the count, and the row opens | the count, usable |
| The scan-finished screen | its Review Pictures closes the scan as before; the room screen opens the check at once | the room screen opens it at once |

The lines are `AppMessage.picturesBeingChecked` (information) and `.picturesNotChecked` (should know), on the screen's
background, never a row of their own, and there is no button for the checks: they run by themselves.

`PictureCheckReadiness.state` decides: nothing without an answer is ready; a people model the iPad gave up on for this
launch says so (task 107: every picture without an answer is marked to upload); while a pass of the look ahead runs (or the
people model loads, or failed and will be tried again) and a picture still has no answer, the place says "Checking"; a picture no check could read this
launch (the file itself) says "couldn't check" (Review Pictures marks it at once, with no second try; task 107: to upload).
When no pass runs, nothing would finish the count, so the place shows nothing and the screen looks at what is left as it
always has.

#### Checking, never "couldn't check", until Review Pictures opens (task 102, build 97)

The owner on build 97: "it says the iPad couldn't check 56 pictures. But I haven't opened them yet. It should check, not do a
timeout until it's open, and then if it doesn't load in 5 seconds then timeout and fail." Their flight log: the people
model's load started at launch, the scan started 22 seconds later, and 9 seconds into the scan "people check model
unavailable: the practice prediction gave no usable answer". The practice input was an `MLMultiArray(shape:dataType:)`
that was never filled; Apple's header for that initializer says "The contents of the object are left uninitialized; the
client must initialize it." The leftover memory gave person scores that weren't numbers, the load counted as failed, a
failed load was final for the launch, and every picture of every pass counted as one no check could read. Now:

| What | How |
|---|---|
| The practice prediction of both models runs on a plain mid grey picture | `RFDETRVentModel.fillPracticeInput`, the same fill a real picture gets; an unusable answer says why in numbers ("4 of 300 person scores were not finite (4 not a number, 0 infinite)", `PicturePersonRule.unusableAnswer`) |
| A failed load is tried again | when the camera stops and when a pass starts, three loads by themselves, and every time Review Pictures opens, which always gets its own try (`PicturePrecheckRule.triesThePeopleModelAgain`, `BackgroundLoad.tryAgain`). Back at the front after 5 minutes or more away, the count starts again (`startsAFreshRoundOfLoads`, `BackgroundLoad.resetAttempts`), so one bad minute doesn't last the days the iPad keeps the app alive |
| No practice beside the camera | a load that hasn't begun reading the model file waits while a camera screen shows, and every load's practice prediction waits too (`CameraOffGate`, told by `RootView`). A model file already being read when a scan starts finishes beside the camera; only its practice waits (review of task 102) |
| A check that waits for the model is not a picture no check could read | the people check throws `PeopleCheckNotReady`; the look ahead keeps no answer and looks again (`LookAheadResult.waitingForTheModel`), and only a file that can't be read counts in `failed` |
| The places say "couldn't check" for the model only once the iPad gave up | `PicturePrecheckRule.peopleModelGaveUp`: Review Pictures' own try failed too, so never before anyone opened Review Pictures. A load the iPad starts by itself after that try (the camera stopping, a pass) starts a new round, so "couldn't check" speaks only of the latest Review Pictures try (`reviewPicturesTried`, second review of task 102). While it loads or will be tried again, they say "Checking", and the 120 seconds a pass waits for the model no longer make anything "couldn't check" |
| The 5 seconds start only when Review Pictures opens | the places open while the pictures are being checked; after 5 seconds the screen shows what has no answer (task 107: marked to upload), with its notice, and the checks go on: a late answer changes a mark nobody tapped, and the notice goes when every picture has its answer, whether the look ahead or the screen's own check gave it (`PictureReview.showsUnfinishedNotice`) |

The checks start as early as they can (`PicturePrecheck`):

- When the people model finishes its first load (`peopleModelLoaded`), a pass checks every waiting picture.
- A pass waits for the model up to 120 seconds before the first room that has a picture to check (since task 94;
  before, before its first picture), so a room with nothing to check isn't held behind it. The wait doesn't count the
  time a camera screen shows (`ModelWaitClock`, review of task 102: a scan of a few minutes used up the wait while the
  practice held at the camera gate), nor the time the app spends in the background (`AwayTime`), and a load tried
  again gets its own wait from the start (second review of task 102). After it the pass's people checks answer at once that the model isn't ready, and
  those pictures are looked at again by the next pass, never counted as ones no check could read. The shortcut ends when
  the camera stops or the model loads, and Review Pictures' own check never takes it (`answersAtOnceThatTheModelIsMissing`):
  it waits for the model, and its 5 seconds free the grid. A pass that ends with such pictures after the model arrived
  starts another.
- When a place that opens Review Pictures shows with a picture still without an answer (`someoneWaits`), it asks for a
  pass, once per showing; that room comes first, and while someone waits only a camera screen holds the pass (Low Power
  Mode and a warm iPad don't, as on the screen itself, which always looked then).
- After a scan the camera stopping starts the pass, as before; the room screen counts down as each picture is done.

#### Select All and Deselect All (task 102, the owner's decision of 2026-11-25)

The owner: "Select all should mark every one as stays on this iPad. Deselect all should remove marks from everything making it
available to upload." And: "No clearing one at a time." A picture marked to stay on this iPad
is the selected one on the grid (the lock and the outline), as a single tap already shows it. One small button sits
beside the line of counts over the grid, as in Photos:

| The button says | When | A tap |
|---|---|---|
| Deselect All | any picture is marked to stay on this iPad (task 107: a picture without an answer is marked to upload) | every picture is marked for upload (or, with uploads off, allowed to share), including the ones the checks marked for a person or writing |
| Select All | no picture is marked to stay | every picture is marked to stay on this iPad |

Both count as the person's own tap on every picture (`PictureReview.GridMarks.setAll`, `PictureReview.allButton`), so
Done saves them in `chosenByThePerson` and a person's Deselect All lets a picture go that the check marked for a person or
writing. That is the owner's decision of 2026-11-25. The checks still mark flagged pictures by themselves when the grid
opens, single taps work as before, and, as for any tap made before a picture's answer (review E), a hold that comes in
after a Deselect All shows the lock again before Done.

#### Six pictures went to the lab by mistake (the picture bug hunt, item 1)

On build 96 Review Pictures turned every picture its checks hadn't finished into "Will upload" after 5 seconds (build 92's
choice), read the look ahead's answers only when it opened, and Done wrote every tile's mark as the person's decision,
defaults included; `SyncPeopleBook.lets` trusted any "send". Tonight 6 pictures that had to stay went to the lab (2 with
part of a person, 4 with text). Then (task 88; task 107 changed the first and third rows, see "Every picture starts marked to
upload" above):

| What | How |
|---|---|
| A picture without an answer of the checks never becomes "send" | it shows as staying (`PictureReview.markWithoutAnAnswer`), with "The iPad didn't finish checking some pictures for people or text, so they stay on this iPad. Tap one to allow it after you look." The 5 seconds count from the listing, and the screen's own check always runs; task 102: the notice also shows when the screen's own check ended sooner with pictures still without an answer (`PictureReview.withoutAnAnswer`) |
| Answers that come while the screen is open are picked up | the look ahead's (`PictureReview.marksWithNewAnswers`, on each picture it checks) and the screen's own, after the 5 seconds too; a picture the person tapped keeps their mark |
| Done records only a finished check's mark or the person's own tap | `PictureReview.done`, from the newest book; a picture with neither stays undecided and waits. The flight recorder gets one line with counts only: "picture marks saved: stays=2 send=39 chosenByThePerson=3 leftWaiting=0" |
| The checks hold a picture even under "send" | `lets` needs "send" and either both checks found nothing or the picture is in `chosenByThePerson` (the person's own tap on a tile or the preview's buttons, kept in `people-check.json`). A "send" the checks haven't confirmed gets its look from the look ahead (`needsALook`), then goes if both find nothing and stays if one finds something |
| The screen's own check keeps each answer as it finds it | so a Done while it still checks sees it |

Until task 107 a people check that couldn't answer kept the picture whatever the text check said, so the screen skipped the
text check for it; now the text check runs. `people-check.json` from build 96 and before has no `chosenByThePerson`, so it can't tell a tap from a default: every
older "send" is treated as nobody's tap. The owner's choice for those ("Ask again"): reading a `people-check.json` of build 96
or before (no `chosenByThePerson`), a "send" the checks don't back up (a person or text found, or a check missing) becomes
undecided, so the picture shows again on Review Pictures with its check marks on and the person decides once more. A
"send" both checks back up stands, a "stays" is never undone, and the change is saved with the book's next write. A
picture that already went stays at the lab: the app can't delete there. Pictures an early test room sent before this rule, and their Pictures rows, are already at the lab
and need deleting there by hand: the app's key can't delete.

The first load is faster too: the people model runs on the iPad's graphics chip (`PersonDetectorModel.computeUnits`,
`.cpuAndGPU`), not the Neural Engine. Measured on the Mac with a fresh copy of the model for each load (buildq
8yeov72af): the Neural Engine's first load took 46 to 51 seconds alone and 110 to 127 seconds while the vent model loaded
too; the graphics chip took 1 to 8 seconds, and the vent model beside it 55 and 76 seconds (45 to 57 beside the Neural
Engine load). Loading the two one after the other gained nothing for the people check (ready after 98 seconds behind the
vent model). A prediction takes 27 to 34 ms against 17, about a tenth of a second more for a picture's four looks. On
the 4,768 public test photos of task 84 (buildq 8yewoxes8) the app's own check gave the same answer on 4,763: 980 of the
1,000 people photos caught (981 before), 81 of 2,294 home pictures held (82); the five that changed scored within 0.02
of the 0.5 cutoff, two each way. The iPad's own first load can't be measured from here: the flight recorder's line
"people check model loaded ms=... units=gpu" says it on the next install.

Since the scan bug hunt bug 3 (the camera stalled during "Processing room scan" while a model loaded), the people model's
load starts only with no camera screen showing (`PicturePrecheckRule.startsThePeopleModelLoad`): at launch when
`ARSessionManager.activeRoomID` is nil (the same sign the sync and the look ahead use for "a camera screen shows"), else
the moment it turns nil (`RootView`). A pass waits for the load without starting it. A load that started before a scan
can't be stopped halfway, but on the graphics chip it takes seconds, not 90. Task 102: it holds between its steps while
a camera screen shows (`CameraOffGate`): a load waits before it starts reading the model file (a load tried again after
a scan began), and every load waits before its practice prediction; the flight recorder says "people check model waits
for the camera to stop before the practice prediction". A model file already being read when the scan starts is read
to the end beside the camera (on the owner's iPad, build 97, the launch load took about 30 seconds and the scan started after
22); only its practice waits. Holding the launch load back until no scan is likely was not done: no moment at launch says
that reliably.

### No feature prints of candidate pictures (task 88, code audit PIPE-2)

hvac-candidates.json and hvac-answers.json go to the lab with every `featurePrint` left out (`SyncManifest.leavingBytes`, with
the keys of `SyncManifest.keysKeptOnTheIPad`, bytes of their own named by their hash, as annotations.json): those are
Vision's numbers of candidate pictures, which never pass the picture check since they never leave the iPad, and the export
leaves them out too. Vision's labels stay (the owner's call, the audit said).
An answered vent picture's sidecar (`answered-pictures/*.json`) carries the same print in its facts, so it goes without
it too (review 2 of task 101, `SyncManifest.answeredSidecarKeysKeptOnTheIPad`). Its name at the lab comes from its
picture's hash, not its own bytes, so the stripped sidecar keeps the name and nothing is sent again; a sidecar without a
print goes as it is. Sidecars already at the lab keep their print there. A sidecar that isn't JSON stays out
with its picture, as a scan picture's does.

### No steady clock mark of a CO2 reading (review of task 98)

co2-sessions.json goes to the lab, and into the export, with every `startClock` left out (`CO2SessionsFile.keysKeptOnTheIPad`,
the same way as the feature prints): the iPad's start id and its seconds since it started are only for the iPad's own check
that its clock wasn't moved during a reading. The privacy manifest lets only differences of the boot time leave the iPad,
and the two values together could recognise it. `clockMovedSeconds`, a difference, goes.
A sessions file with no mark in it (every one written before task 98, which the lab already holds) goes with its own
bytes, so its name at the lab stays and it is not sent again (`SyncManifest.sentAsTheyAreWithoutKeptKeys`). The vent
files above go re-encoded whatever they hold, as they have since build 97.

Share Pictures for Research (Settings > Diagnostics) puts each file into its zip by the same rule
(`SyncManifest.leavingBytes`, review of task 101): hvac-candidates.json without feature prints, and each scan picture's
sidecar as today's version, without the `frameTimestamp` that sidecars from before task b98 hold (the camera's time since
the iPad started). A sidecar that can't be read stays out with its picture, as the sync leaves it out.

One old time still leaves the iPad, by the sync and in the zip alike (review 2 of task 101). Vent candidates in an
hvac-candidates.json written before task b98 keep `firstSeen` and `lastSeen` as the iPad saved them then: seconds since
the iPad started, and a candidate carried from such a file into a newer one keeps them. Newer candidates count those
times from a moment of each launch. They stay because the lab names a room file by the hash of the bytes that go
(above): taking them out would change the bytes of every candidates file that has a candidate set aside, so the lab would
get each of those files again under a new name, and nothing in the file tells an old time from a new one. Nothing reads
them off the iPad.

## When the iPad sends (`SyncPolicy`)

| Rule | What it means |
|---|---|
| A key in the build | without one the engine does nothing |
| The person agreed | to the current version of the policy (above) |
| Not paused | the Settings switch |
| Wi-Fi, or cellular with the switch on | a 0.6 GB room over a hotspot is a surprise bill |
| Not in Low Data Mode | the system's own sign that the link is poor |
| Battery at 20 percent or more, or on power | a scan day is not cut short by sending |
| No camera screen showing | the scan and placing have the iPad to themselves; it looks again every 30 seconds. Task 88 (code audit SYNC-6): a run already under way stops before its next file or batch when a camera screen opens (`SyncPolicy.holdDuringARun`), and looks again after it |
| Not a phone's hotspot, unless Use Cellular is on | task 88 (code audit SYNC-7): iOS marks a hotspot as expensive though it is Wi-Fi to the iPad; every request, the background uploads too, carries `allowsExpensiveNetworkAccess` from the same switch |

It runs at launch, when a room changed (5 seconds after the last save, so also after a scan), when the app comes to
the front, and when the connection changes. There is no Sync now button any more. After a failure it tries again after 1 minute,
then 5, 15, and every hour, with no limit.

Task 88: it sends while the app is open and for a short while after. The client runs on an ordinary session
(`LabKeyClient.ordinaryConfiguration`: `URLSessionConfiguration.default`, waits for a connection, 60 seconds for an
answer to a request, 10 minutes for a whole file). A background session was tried first (task 81) and failed on the
first request against the real lab ("unknown error"); the ordinary one sent everything. When the app leaves the front
mid-run, the engine asks the system for a little time (`UIApplication.beginBackgroundTask`, bookkept by
`SyncBackgroundTime` in the package) and gives it back when the run stops. When that time runs out the run is
cancelled: the request in flight stops with no answer, every file answered before is in the record, and the next run
(when the app comes to the front) goes on from there. Task 90: and while the iPad charges on Wi-Fi with the app
closed, see "While the iPad charges" below.

### More from the code audit of 2026-11-24 (task 88)

| Finding | What changed |
|---|---|
| H2: two "no" answers in a row lost the start of the off time | `SyncOffState.offSince` keeps when sending first went off (`sync.offSince` with the answer); a second "no" keeps it and a "yes" walks from it. Needed before policy version 4 asks everyone again. An install that already said no twice before this build has lost the first date: nothing can bring it back |
| H15: the app's state was built before a locked iPad's data could be read | `AppEnvironmentHolder` builds it only once the iPad's own ID is known (`ProtectedDataRule`), else on `protectedDataDidBecomeAvailableNotification` or the first screen; a background task finds no engine then and does nothing. Nothing is sent without the iPad's own ID ("unknown-device" never becomes a folder at the lab). Needs one try on an iPad: restart, leave it locked, unlock, open the app |
| SYNC-5, APP-2: a Debug build with the real key sent from test stores | only the live store, the UI tests' stub and the check against the lab use the key (`SyncDebugRule`) |
| APP-3, SYNC-13: the made up demo project went to the lab | it stays on the iPad (`SyncPlan.isTheDemo`); only the check against the lab sends it |
| SYNC-8: one refused file stopped every later room for good | a file the lab refuses (400, 409, 413, 507 and the like) is set aside for the launch with a longer wait each time (15 minutes, an hour, 6 hours, a day, `SyncRefusedFiles`), and the walk goes on |
| SYNC-9: a "duplicate" refusal counted as delivered for every list | only for the lists keyed by a column of their own (Pictures, Devices, Uploads) |

## What is sent, in what order (`SyncPlan`, `SyncManifest`)

Every run walks every project and every room on the iPad (`SyncPlan`), scanned or not, and leaves out what the
records hold. So with empty records (a new install, or the first run of task 88's build, whose new file names are not
in the old records) everything the iPad holds goes, the past scans too. Projects go oldest first; a project's own file
before its rooms; the rooms in the project's order. A project without a room has nothing to send yet (its folder is
found from its rooms').

Per room, in this order, so the facts of a room reach the lab in a minute on any link and the bulk follows:

| Order | What | Kind folder on the server |
|---|---|---|
| 1 | the room's JSON files: room.json, annotations.json, airflow.json, room-geometry.json, hvac-candidates.json, hvac-scan-marks.json, scan-alignment.json, world-map.json, captured-room.json and the rest of the fixed list in `SyncManifest.roomJSONFiles`, co2-sensor-spot.json among them (task 111: the CO2 sensor's spot placed right after the scan, sent with its own bytes, nothing in it kept back), and level-points.json (task 129: the measured points of level surfaces, under 600 kB, and since task 142 the floor and ceiling parts, up to about 200 kB more, sent with its own bytes; a scan writes it at most twice, at its end and when its camera screen closes, so the lab can hold two versions of one scan) (co2-sensor.json, the chosen sensor, stays on the iPad) | `room` |
| 2 | the room's CO2 readings, co2-readings.csv (task 82), when the room has the file, then any co2-sensor-log-before-setup-*.csv (a sensor's whole log before the app changed its interval; a file only, its own kind `sensorLog`, never rows) | `sensor` |
| 3 | the answered vent pictures with their sidecars (task 62) | `answered-pictures` |
| 4 | the person's photos of the room | `photos` |
| 5 | the scan pictures with their sidecars (task 59) | `dataset-frames` |
| 6 | the world map | `worldmap` |
| 7 | the room model, room.usdz | `model` |

And per project, project.json under the project's folder (`project`), sent before its rooms. And per iPad, before every
project: the Devices row, then the record of the person's yes (task b99, above), kind `consent`, under
`devices/<deviceID>/consent/`, its name without a hash part (the date of the answer keeps the versions apart), then
the lab's term map (task b102, above), kind `ontology`, under `devices/<deviceID>/ontology/`, named by the ontology's version and the map's hash.

Files go to `devices/<deviceID>/projects/<projectID>/rooms/<roomID>/<kind folder>/<name>`. Task 88: the name is the
file's own name with the first 12 characters of its SHA-256 before the extension (`SyncManifest.labFileName`), so a
person can read LabKey's file browser:

| On the iPad | In the lab |
|---|---|
| room-geometry.json | room/room-geometry.22b98a45e061.json |
| dataset-frames/frame-0012.jpg | dataset-frames/frame-0012.3f9a01c2b7de.jpg |
| dataset-frames/frame-0012.json (its sidecar) | dataset-frames/frame-0012.3f9a01c2b7de.json (the picture's hash) |
| room.usdz | model/room.<12 of its hash>.usdz |

The hash part keeps a second send of the same bytes on the same name (a refusal there means "already there") and two
versions of a file apart. The extension is in lower case; only the last dot starts it. A sidecar takes its picture's
hash, so the two sit together. Rows that carry a filePath (Pictures, AppLogs) carry the new name. A picture counts only
with its sidecar. Out: `sync-record.json`, half written files, hidden files, the candidate thumbnails and the training
folder (the research export carries those). A file that cannot be read is tried again next run.

Task 94 (SYNC-16): the plan keeps each file's hash by its path, size and change date for the launch
(`PictureHashCache`, `SyncManifest.files(..., hashes:)`), so a run with nothing new hashes nothing again. The staged copy
before each PUT is still hashed again and must match the planned hash, so a file changed since the plan is never sent
under its old hash (at worst it waits for the next launch).

Batches: at most 200 files or 500 MB (`SyncPolicy.batches`). A file bigger than that goes alone, whole; there are no
parts, since the server cannot be asked what it holds. The engine PUTs the files of a batch one by one, appends the rows
after the files, and appends one Uploads row per batch.

## The record (`SendRecord`)

Each room folder (and each project folder) keeps `sync-record.json`: every file the lab holds (its hash, its name on
the server, when, the server's answer), whether its Pictures row is in, per list the hash of the source file whose
version rows were last appended, and how many readings of co2-readings.csv have their CO2Readings row in (task 82). A file in the record is never sent again. The record is written after every answer, so
a closed app or a dropped link costs at most the file in flight, which is sent again whole and answered "already there".
A deleted or unreadable record only means files are sent again.

## The lists and their rows (`SyncRows`)

Rows are appended with `POST /query/<lab folder>/insertRows.api` and the body
`{"schemaName":"lists","queryName":"<list>","rows":[...]}`. Dates are ISO 8601 text in UTC; positions are meters in the
frame of the scan.

Task 133: annotations.json may carry `handPlacedInTheScansFrame`, and a position placed on the room model may carry
`provenance.inTheScansFrame`. A file without the mark, in a room whose scan-alignment.json has `scanFrameOffset`, can hold
positions placed on the model (`roomModelTap`, or `manualEntry` with a suggestion) in room-geometry.json's numbers, from
an older build. The app saves the file moved into the scan's frame and marked at the room's first opening, and the
VentVersions and SamplerVersions rows are built in the scan's frame from any file (`SyncFile.annotationsForRows(alignment:)`),
so a row never carries the model's numbers and the first opening moves no row.

| List | When a row is appended | Columns |
|---|---|---|
| Pictures (key sha256) | one per picture, after its file | sha256, roomID, projectID, deviceID, batchID, kind (scan, answered, photo), filePath, bytes, pose (16 numbers as text, from the sidecar), takenAt, answer ("confirmed supply", "rejected", "addedByHand returnAir") |
| RoomVersions | when room.json changed since the last row | roomID, projectID, name, scanStatus, scannedAt, samplerCount, ventCount, folder, roomFolder, sentAt; task b109, when the room has a location: latitude, longitude, locationAccuracyMeters, locationApproximate, locationTakenAt |
| VentVersions | when annotations.json changed, one per vent | ventID, roomID, type, x, y, z, widthMeters, heightMeters, source (visionAutomatic or manual), markedDuringScan, plateTiltDegrees (Integer, the tilt the scan measured, left out when none; task b111), sentAt |
| SamplerVersions | when annotations.json changed, one per sampler | samplerID, roomID, label, type, x, y, z, sentAt |
| ProjectVersions | when project.json changed | projectID, name, site, investigator, date, notes, sentAt |
| Uploads (key batchID) | one per batch | batchID, deviceID, startedAt, finishedAt, files, bytes, outcome (sent, stopped, rows not appended) |
| Devices (key deviceID) | once per iPad ID (task 94, SYNC-14: `SyncRows.devicesRowDue`, `sync.deviceRowSentFor`), so a backup restored onto another iPad sends a row for it; kept only after the lab took it | deviceID (`identifierForVendor`), name, model, appBuild, enrolledOn |
| AppLogs (key filePath, task 139) | task 87: one per log file, or piece of the live one, sent; task 139: a row the lab didn't take stays owed in log-send-record.json and goes again after the rooms of a later run | deviceID, file (its name on the iPad), filePath (its name on the server), startedAt, bytes (how much of the file the lab holds after this send), warnings (lines with WARNING, error or failed, any case), appBuild (from the file's launch line, else this build), sentAt |
| CO2Readings | task 82: one per reading of co2-readings.csv not sent yet (the record counts the readings looked at: the file is append only). Task 89: only readings of a guided session are rows; readings outside a session (and the "before guided sessions" rows of build 72) are passed over | roomID, sensorID, time, co2, temperature, humidity, pressure, source (live, history), session (text, the session's id in co2-sessions.json), sentAt |

A refusal of an insert for a duplicate key (Pictures, Uploads, Devices, AppLogs) means done.

Task 139 (review 1, M1): each AppLogs row is one piece the lab holds, so its `filePath` is its key. The app sends a row
again only while it is owed (one owed row per `filePath`, cleared once the lab answers), so a repeat happens only when
the lab took a row and its answer was lost (no answer, or the app ended before it wrote the record down). The list made
for task 87 is append only, so such a repeat is a second row with every column the same, `sentAt` included: group by
`filePath` in queries. Once the controller keys the list on `filePath` (a one-time change on the lab's side), the lab
answers a repeat as a duplicate and the app counts it as there. Task 139 (review 1, I1): a row is let go only after the
lab refused it, for the row itself (a 4xx other than 408 and 429), in 5 runs over at least 24 hours; an outage (5xx,
408, 429, no answer) never counts.

Task 88: `folder` is the room's folder in the lab, `devices/<deviceID>/projects/<projectID>/rooms/<roomID>`. The
controller's check of 2026-10-22 found it empty in LabKey although the app sends it (a package test reads it out of the
body the client posts). LabKey may take a column named `folder` for its own Folder (the container), or the list may
lack the column. So the row carries the same text as `roomFolder` too; a list without that column ignores it. If
`folder` stays empty, add a text column `roomFolder` to RoomVersions.

Task b109: the room's location (where the iPad was when the room's last scan started) is in room.json, under
`location`, which the lab gets as every room file, and in the RoomVersions row as five columns. The list had none of
them when the app started sending them; LabKey leaves out a column the list lacks (as this document says of
`roomFolder` above), so the rows go in without them until the owner adds them to RoomVersions: latitude (double),
longitude (double), locationAccuracyMeters (double), locationApproximate (boolean), locationTakenAt (dateTime), all
allowing blanks. A room without a location sends none of the five. Task 90: room.json's `location` also holds
`placeName` once Apple Maps gave the room's street and town (`RoomPlaceNamer`); it adds no column to RoomVersions.
The name is the iPad's own bookkeeping (`updateRoomBookkeeping`): room.json keeps its date and nothing is marked
while sending is off, so a room that already went never looks recorded in the off time.

Task 87: a list that refuses its rows does not stop the run. The refusal is written in the flight recorder
(`list refused list=Pictures status=400 message=<the start of what the server said>`), the other lists and the files
go on, the record keeps the rows as waiting, and the next run (after the policy's waits: 1, 5, 15 minutes, then every
hour) tries them again. A refused key or a lost link still stops the run.

## The token: LabKey wants it on every POST (task 87)

Proved by the controller on 2026-10-22: an `insertRows.api` POST with only the `apikey` header answers 401 "This
request has an invalid security context" (Basic auth the same). LabKey wants its CSRF token on every POST, key or
not. A WebDAV PUT with the key alone is fine (201). So `LabKeyClient`:

| Step | What |
|---|---|
| 1 | Before the first POST: `GET <base>/login/whoami.api` with the `apikey` header. The answer is JSON with `"CSRF": "<token>"` and sets the cookies `JSESSIONID` and `X-LABKEY-CSRF`. |
| 2 | Every POST carries `X-LABKEY-CSRF: <token>` and a `Cookie` header with those cookies. |
| 3 | A POST answered 401 with "security context" in the body: whoami again, once, and the POST again. A second such 401 is a refusal of that list (status 401 and the server's words), not a bad key. |
| 4 | whoami itself answered 401 or 403: "the key was not accepted", the run stops. |

The `Cookie` header is set by hand from the whoami answer (`httpShouldHandleCookies` off on these requests). whoami
goes as a download task (task 87 wrote it for the background session; the ordinary one takes it the same). A PUT
needs no token. Whatever the server says is cut free of the key before it reaches an error or
the flight recorder.

## While the iPad charges (task 90)

The owner, 2026-10-27: "Can the app send in the background while on WiFi?" The 12.9 inch iPad sent 16 rooms and stopped
when it was closed, and its logs (sent last) never went. So:

| Piece | What it does |
|---|---|
| The processing task | `BGProcessingTask` `edu.wisc.pathology.photographair.sync.catchup`, network and external power wanted. Asked for (`SyncBackgroundSchedule.catchUp`) whenever a run ends with work left (files, rows a list refused, logs not sent) and when the app goes to the background; taken back when nothing is left, when sync is paused, or in a build without a key. When iOS launches it, `SyncEngine.runInSystemTask` walks the same plan on the same ordinary session, with every rule of the policy (Wi-Fi, Low Data Mode). Its expiration cancels the run the way the end of the background time does: every file answered is in the record, the one in flight goes again. While it runs, the engine asks for no time of its own (`SyncBackgroundTime.systemTaskStarted`). |
| The refresh task | `BGAppRefreshTask` `edu.wisc.pathology.photographair.sync.refresh`, asked for when the app goes to the background, at the earliest 4 hours later. It only asks for the processing task when the last run left work (kept in UserDefaults, `sync.workLeft`), and asks for the next refresh. |
| Big files | Files over 4 MB (world maps, models) still queued when the app goes to the background go on a background upload session (`SyncHandoff.sessionIdentifier`, `edu.wisc.pathology.photographair.sync.bigfiles`), as the same WebDAV PUT with the key and `If-None-Match: *` (`LabKeyClient.putRequest`; a PUT needs no token). Not when paused. The file is copied to Application Support/SyncHandoff and its checksum is verified before upload, so a concurrent save cannot change the bytes under the hash's name. The book, Application Support/Sync/sync-handoff.json (`SyncHandoffBook`), keeps what went and what the lab answered. The next run's plan writes the answers into the rooms' records and leaves out the files still uploading. A failed upload (no answer, or anything the PUT rules don't call done, a 403 too), or one the system no longer holds at launch (the app closed from the switcher), goes again on the ordinary path, and iOS is asked for the processing task. Rows never go on this session. The app delegate keeps `handleEventsForBackgroundURLSession`'s completion and calls it once the session has delivered every answer. Off in the UI tests and the check against the lab. |
| The order | `SyncRunOrder`: the Devices row, the record of the person's yes (task b99), the lab's term map (task b102), the closed log files, the projects and rooms, the piece of the live log. The record, the map and the closed logs are small, so a short run still delivers them. |
| Info.plist | `BGTaskSchedulerPermittedIdentifiers` with both names, `UIBackgroundModes` `processing` and `fetch` (Config/Info.plist). |

The flight recorder writes one line per background launch, so the controller can see on the iPad whether iOS ran it:

```
background launch task=catchup begins
background launch task=catchup started=2026-10-28T03:12:40Z seconds=184 files sent=120 left=0 outcome=done
background launch task=refresh started=2026-10-28T07:02:11Z seconds=0 files sent=0 left=12 outcome=catch up asked
background launch task=uploads session=edu.wisc.pathology.photographair.sync.bigfiles
background upload answered file=devices/<id>/.../model/room.<hash>.usdz answer=created
```

The outcome is done, held (the policy held it: no Wi-Fi, Low Data Mode), stopped (a refusal or no answer), out of
time (iOS ended the task), not set up, or no engine. A simulator has no scheduler: a request there writes
`background task not asked task=catchup: ...` and the app goes on.

What only the real iPad can prove: that iOS launches the processing task at all (it decides when, usually at night on
power and Wi-Fi, and less for an app the person rarely opens), how long it lets it run, that the refresh task comes, that
the background upload session sends the big files while the app is suspended or closed and wakes the app with their
answers, and that the lab takes a PUT from that session (a background session failed against the lab in task 81, on
the POST; the PUT has no token or cookie). Read the `background launch` and `background upload` lines in the flight
recorder (Settings, Diagnostics) after a night on the charger.

## The app's logs (task 87)

The owner: "there were definitely some issues; sending that to LabKey might work". Every flight recorder file
(Application Support/Diagnostics/flight-*.log) and every self-test log (Documents/selftest/*.log) goes to the lab, kind
`log`, in each run (task 90: the closed files right after the Devices row and the record of the yes, before the rooms; the piece of the live one at the end):

| File | When | Name on the server |
|---|---|---|
| a closed file (an earlier launch, an earlier self test) | once, whole | `devices/<deviceID>/logs/<file name>` |
| the live one (this launch's flight recorder, a self test that wrote during this launch) | when it has grown by 64 KB since the last piece, and when the app goes to the background (the end of a session) | `devices/<deviceID>/logs/<stem>.<start>-<end>.log`, the bytes from start to end |

The next launch sends the live file of the launch before whole, under its own name, so the lab ends up with every file
whole; the pieces are the early view. `log-send-record.json` in Diagnostics remembers what the lab holds of each file
(and forgets the files the flight recorder removed). One AppLogs row per PUT. The controller makes the list AppLogs
(text for deviceID, file, filePath, appBuild; dateTime for startedAt, sentAt; integer for bytes, warnings). The logs
hold what they held before: fixed text, numbers, states, identifiers. The key is never in them: the engine never sees
it, and the client cuts it out of the server's words.

## The check against the real lab (task 87)

The part the simulator rule was missing: the suite never touches the network, so a DEBUG launch argument does.

1. The controller makes a simulator build with the key (the `Scripts/build-photographair.sh` way: the key through a
   temporary xcconfig, never on the command line).
2. It launches the app with `-syncTestAgainstLab` and reads standard output.
3. The app makes, in a store of its own (a temporary folder), two projects with three rooms in all
   (`SyncCheckSeed`): the demo project, and "Sync check" with "Check room with pictures" (a photo, and a scan
   picture with its sidecar) and "Check room, small" (its own files only). It takes the device id
   `simulator-check-<yyyy-MM-dd>` and runs one sync on the same ordinary session the iPad uses: the Devices row, the
   project and room files and rows, the Pictures rows, the logs. Nothing holds it (no Wi-Fi rule, no camera rule) and
   it does not try again.
4. It prints, and writes into the flight recorder, one line per list and per kind of file:

```
SYNC CHECK start device=simulator-check-2026-10-22
SYNC CHECK list=Devices status=created count=1
SYNC CHECK list=RoomVersions status=refused count=1 code=400 message=...
SYNC CHECK list=AppLogs status=created count=3
SYNC CHECK kind=room status=created count=12
SYNC CHECK kind=logs status=created count=3
SYNC CHECK kind=photos status=created count=1
SYNC CHECK kind=dataset-frames status=created count=2
SYNC CHECK finished outcome=sent
```

The statuses are created, alreadyThere, refused (with code and message), keyNotAccepted (with code), noAnswer and
none (nothing went). A build without a key prints `SYNC CHECK no key in this build`. The controller then reads LabKey.

## The key, at build time

The app reads the key from `Bundle.main`, Info.plist entry `LabKeyAPIKey`, which `Config/Info.plist` fills from the
build setting `LABKEY_API_KEY` (Xcode merges that one file with the generated Info.plist). An ordinary build leaves the
setting empty: sync is off and Settings says "Sync is not set up in this build".

`Scripts/build-photographair.sh` reads the key from the Mac's Keychain, account `app`, service
`photographair-app-api-key`, and hands it to xcodebuild through a temporary xcconfig that is removed when the script
ends (xcodebuild echoes settings given on its command line, so the key never goes there). Without the Keychain item the
script prints one line, "No key in the Keychain (photographair-app-api-key): building with sync off.", and builds all the
same. The owner adds the item once the lab has the account:

```bash
security add-generic-password -a app -s photographair-app-api-key -w
```

A device build by hand takes the same road:

```bash
xcodebuild -project IndoorAirMapper.xcodeproj -scheme IndoorAirMapper -destination 'generic/platform=iOS' \
  -xcconfig <a temporary xcconfig with: LABKEY_API_KEY = $(security find-generic-password -a app -s photographair-app-api-key -w)> build
```

The key is never in a file of the repository, never printed, never logged, never part of an error. Anyone with the
build can read it out of the app, and all it can do is add.

### Redirects (task 94, code audit SYNC-12)

The ordinary session refuses every redirect (`LabKeyClient`'s `willPerformHTTPRedirection`), since a redirect could
carry the key elsewhere. The background upload session that takes big files (world maps, models) when the app leaves the
front can't refuse one: iOS follows it without asking the app, with the `apikey` header still on the request. So the lab's
server, and anything in front of it, must never answer a PUT with a redirect. TLS keeps strangers out; the rule is about
the lab's own setup. docs/STORE-RELEASE-AUDIT.md row 18 lists the redirect contract as open until the lab confirms it.

## What the account can do

Note, 2026-10-31: a test that day showed the key stored for the app can list files and read rows. The owner moves the
account to the Submitter role (add only); the policy doesn't describe the account's role. Task b101 made the app
work under both: a PUT refused with 403 is judged as in "A refused PUT under each role" below. Before the role changes,
run the check by hand in "Before the role changes" below.

Insert only (the Submitter role): write, never read, never change, never delete. The app never reads back (it trusts the
201), never updates, never deletes. The WebDAV PUT carries `If-None-Match: *`, so an existing name is refused, never
replaced; 201, 200 and 204 are "created", 412 is "already there", 401 is "the key was not accepted" (the
run stops and tries again later; for a POST see "The token" above), 403 on a PUT is judged as below, anything else is a
refusal with the start of what the server said.

## A refused PUT under each role (task b101, `PutRun`)

A file the lab already holds is sent again every few days on a real iPad: the PUT in flight when a run was cut, a
background upload whose answer was lost, a lost `sync-record.json`. A key that may add but not replace gets 403 for it.
Today's key may look (`PROPFIND`, depth 0), so the look tells "already there" from "refused". The Submitter key may not
look: its look is 403 too. Before b101 that turned every such file into "the key was not accepted", and every later run
stopped at the same file. The app keeps each unconfirmed delivery pending (`PutRun` in the package):

| PUT answered | The look answered | PUTs of this run taken so far | What it counts as |
|---|---|---|---|
| 401 | not asked | any | the key was not accepted: a wrong or expired key, never "already there" |
| 403 | 207 or 200 (today's key) | any | already there |
| 403 | 404 (today's key) | any | the key was not accepted |
| 403 | anything else (500, 503, a redirect): server trouble, not a refused look | any | the key was not accepted, as before b101: the run stops and tries again later |
| 403 | 401 or 403 (Submitter) | any | delivery unconfirmed, stays pending |
| 403 on a PUT without `If-None-Match: *` | 401 or 403 | any | the key was not accepted (the app never sends one) |

"Taken" is a PUT the lab answered 200, 201, 204 or 412: the key got past the lab's door in this run. A 409 (a missing
folder) or a 405 (a refused method) leaves its file pending. A look that found the file confirms that file only.

| Step | What happens |
|---|---|
| A file is set aside | The run goes on with the next file (or the next log, after the record of the yes). Its record is not written, so nothing is marked done; the flight recorder gets "a refused file waits: its delivery couldn't be confirmed kind=photo" (fixed words and the kind, never the path) |
| The end of the run, something was taken | The files set aside go again (`SyncSetAside`): the record of the yes, the logs (planned again), each room or project file. A second 403 stays pending unless the look confirms the exact file. Before each file the engine looks again as the walk does: a hold (Wi-Fi gone, battery low) stops the rest and the run ends as held; a file handed to the background upload session meanwhile, or kept back on the iPad, is skipped. A Pictures row of a picture that went this way follows on the next run. A room's version rows (from room.json or annotations.json) go with the walk even when that file itself waits; the file follows at the end of the run or the next run |
| The end of the run, nothing taken | Every PUT was refused, so the run ends as "the key was not accepted", as before b101: the flight recorder says "every file of this run was refused and none went, so the key was not accepted", the run stops, and it tries again with the policy's waits |

Only this run counts, never an earlier one, and each run starts afresh. The run and its end live in the package
(`SyncRunPuts.run`, fix round of b101): it starts the client's run (`LabKeyClient.startRun`), hands the engine's walk the
run's PUTs, and when the walk got to its end (not held, not stopped) always does the end of the run, so the engine can't
leave it out. The end of session send of the logs is a run of its own the same way. The bad case is a key that really lost its right to add: the role changes on the same
account, with the same key and the same build, so every PUT is 403 from the start. If an earlier run's PUTs counted, the
app would mark every file done that never reached the lab. With this run only, nothing is taken, every file is set aside,
nothing is marked, and the run ends as "the key was not accepted" (`SyncRunPutsTests`, the worst case end to end, and
`LabKeyClientTests`, the bad case). Only the status line looks at earlier runs: on an iPad that sent a file before, that
bad case shows "The lab didn't take the last send" when only files are left, since a key that may add but not replace
looks the same then. The submission endpoint needs to acknowledge a conditional duplicate with 412 when the account cannot verify the exact path.

What the other reads do under Submitter (not tried yet, see the check below):

| Request | What I expect | Sure? |
|---|---|---|
| `GET login/whoami.api` (the token for every POST) | 200 with a token: it sits at the server root, not in the folder, and LabKey answers it for any signed-in user, even a guest. If it were refused, every row would stop as "the key was not accepted" | a guess, not tried |
| `insertRows.api` with a key the lab holds | the server's words for a duplicate ("duplicate", "already exists", "unique"), which the app counts as done. Submitter has insert, so the same answer as today. Not a read | a guess, not tried |
| The background upload of a big file | the same PUT; a 403 there makes the file go again on the ordinary path, where the rule above judges it | from the code |

## Where it is written down

The flight recorder (Settings, Diagnostics) gets one line per run, per batch (`batch <id> files=12 bytes=34000000
outcome=sent`), per refusal (status and the server's words, never the key; a refused list names the list), one when the Devices row
went in, and one when logs were sent. The end of each run names the lists that refused.

## What the controller does on the server before the first real send

1. The LabKey admin makes the service account and gives it the Submitter role on the folder.
2. With the owner's folder admin key, make the lists with the columns above: Pictures keyed by sha256 (new, the
   existing list has an auto key), RoomVersions, VentVersions, SamplerVersions, ProjectVersions (auto key),
   Uploads keyed by batchID, Devices keyed by deviceID, CO2Readings (auto key, task 82). Column types: text for ids,
   names, pose, kind, filePath, answer, outcome, source, sensorID, session (task 89, on CO2Readings); integer for bytes, files, samplerCount, ventCount,
   co2; double for x, y, z, widthMeters, heightMeters, temperature, humidity, pressure, latitude, longitude,
   locationAccuracyMeters (task b109, on RoomVersions); dateTime for takenAt,
   scannedAt, sentAt, startedAt, finishedAt, date, enrolledOn, time, locationTakenAt; boolean for markedDuringScan,
   locationApproximate. Every column but
   the keys and `sentAt` should allow blanks.
3. The saved queries Rooms, Vents, Samplers, Projects that show the newest version of each thing.
4. Make sure the account's key can PUT under `/_webdav/<lab folder>/@files/devices/` (the check
   below).
5. Put the key in the Keychain item above and make a build with `Scripts/build-photographair.sh`.

## Before the role changes: the check by hand from the Mac (task b101)

The owner or the controller runs this once with the Submitter key, from the Mac, before the role changes for the app's
account (a helper never does). It adds one small test file three new folders deep under `devices/` (`role-check-<time>/a/b/`), as deep as the
app's own new folders (`devices/<id>/projects/<p>/rooms/<r>/photos/`), so the check also shows the server makes them. The key goes from the Keychain
straight into a header file that curl reads, so it is never on a command line or on the screen. Paste one step at a
time into zsh:

```bash
key_header() { printf 'apikey: %s\n' "$(security find-generic-password -a app -s photographair-app-api-key -w)"; }
BASE=https://<lab server>
FILES=$BASE/_webdav/<lab folder>/@files
NAME=devices/role-check-$(date -u +%Y%m%dT%H%M%SZ)/a/b/role-check.txt
printf 'role check\n' > /tmp/role-check.txt

# 1. PUT a new test name. Expect 201.
curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H @<(key_header) -H 'If-None-Match: *' \
  -H 'Content-Type: application/octet-stream' --data-binary @/tmp/role-check.txt "$FILES/$NAME"

# 2. PUT the same name again. Expect 412 or 403.
curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H @<(key_header) -H 'If-None-Match: *' \
  -H 'Content-Type: application/octet-stream' --data-binary @/tmp/role-check.txt "$FILES/$NAME"

# 3. PROPFIND it. Expect 403 or 401 under Submitter (207 with today's key).
curl -s -o /dev/null -w '%{http_code}\n' -X PROPFIND -H @<(key_header) -H 'Depth: 0' "$FILES/$NAME"

# 4. GET whoami. Expect 200 and "token".
curl -s -H @<(key_header) "$BASE/login/whoami.api" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("token" if d.get("CSRF") else "no token")'
```

What the answers mean for the app:

| Answer | What the app does | Go ahead? |
|---|---|---|
| 1 is 201 | the key can add files and the server makes the folders | yes |
| 1 is 401 or 403 | the key can't add files: every run would end as "the key was not accepted", nothing marked | no: fix the role or the file area's own permissions first |
| 2 is 412 | already there at once, counted as taken | yes |
| 2 is 403, 3 is 403 or 401 | delivery cannot be confirmed by the app | no, configure conditional duplicate responses before enabling public sync |
| 2 is 403, 3 is 207 | the look still works: already there | yes |
| 2 is 403, 3 is 404 | the server hides the file instead of refusing the look, so every repeat would end as "the key was not accepted" | no: tell the controller, the rule needs a change first |
| 2 is 201 or 204 | the server replaced the file despite `If-None-Match: *` | no: tell the controller (nothing should ever be replaced) |
| 1 or 2 is 409, 405 or anything not listed here | the app keeps the file pending | no: stop, tell the controller |
| 4 is 200 and "token" | rows go as today | yes |
| 4 is 401 or 403, or "no token" | no row would go: every run would stop at the Devices row or the first row | no: tell the controller |

Remove `/tmp/role-check.txt` afterwards (`rm /tmp/role-check.txt`). The test file stays in the lab's file area (the
key can't delete); the folder admin may remove the `devices/role-check-<time>/` folder by hand.

## What stays as it is

Scanning, detection, the room screens and the export change nothing. The research share zip of Settings stays, for a
tester with a build without a key. It holds only pictures a person let go on Review pictures (`SyncPeopleBook.lets`),
whatever the answer about sending. Someone who said no or turned sending off gets no card on the room screen, so the
sheet lists the rooms where looking could put a picture in the file, and each row opens Review pictures. Those marks
are kept, so an approved picture uploads to LabKey if they later turn sending on, unless its room was recorded into
while sending was off: then it never goes. With no picture to share, no
file is made and the sheet says so. Pictures are never deleted from the iPad by the sync.
