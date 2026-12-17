# PhotographAir: a guide for testers

PhotographAir helps you document a room where you'll sample the air, and pick the best spot for the sampler. You scan
the room, mark its vents, doors and windows, place samplers, and (if you have one) take a CO2 reading. Everything is
saved on the iPad, and, if you agree, sent to the research lab.

## What you need

| | |
|---|---|
| An iPad Pro or an iPhone Pro model with the LiDAR scanner | Scanning needs LiDAR. On other devices the app opens to a screen that says so. |
| iPadOS or iOS 18 or newer | |
| An Aranet4 CO2 sensor (optional) | Only for CO2 readings. Everything else works without one. |
| Permission to be in the room | Scan only rooms you're allowed to, and tell the people there before you scan or take pictures. |

## Your first room, step by step

1. **Answer the sharing question.** The first time the app opens it asks whether to send your rooms to the lab. Either
   answer is fine, and you can change it later in Settings, under Sync.
2. **Make a project** on the Projects screen, for example the building's name.
3. **Add a room** and tap **Scan Room**. Walk slowly along the walls with the camera pointed at them, and turn the
   lights on. The app tells you when it has enough.
4. **Vents.** While you scan, the app outlines some of the vents it sees: tap an outline to keep it. It won't find
   every vent, so add the rest with **Add**, then **Vent**, in Review in 3D. The airflow picture sketches
   possible paths if the vents are running. A scan cannot tell you how well the air mixes.
5. **Place the sampler.** In Review in 3D, **Suggest a Spot** shows where the app would put it, and you can move it.
6. **CO2 (optional).** On the room's CO2 page, **Start a Reading** with the Aranet4 in the room. The app works out
   how fast CO2 was diluted during that reading. The background is estimated. The outdoor share is unknown.
   A rough result from falling CO2 still appears automatically. Only a result from rising CO2 asks you to opt in.
7. **Review pictures.** If you agreed to send, a card on the room's screen opens **Review Pictures**. The scan-finished
   screen and the project screen also say how many pictures wait, with **Review Pictures** right under the line, and
   Settings shows "12 pictures wait for your check" until you do. The iPad suggests which pictures to keep here.
   Tap a picture in the grid to switch its mark. Open its larger preview if you need a closer look.
   **Done** approves any pictures marked for upload to LabKey and keeps the others on your iPad. New pictures from a later scan need their own check.

## Keeping your rooms safe

- With sending off, the iPad holds the only copy. **Export** on the project screen makes a ZIP you can save or send.
- Deleting the app deletes its rooms.
- Stay on the newest build. Don't install an earlier build from the TestFlight app, since an older build can put things placed in Review in 3D in the wrong spot.

## Moving from the old app to the new one

Until build 85 the app came from a different Apple account (also named "PhotographAir"). From build 86 it
comes from the University of Wisconsin-Madison. They're two separate apps on your iPad, and rooms don't move between
them.

| Step | |
|---|---|
| 1 | Before you switch, open the old app and either send every room to the lab or **Export** every project you want to keep. |
| 2 | Keep the old app on the iPad until you've done that. |
| 3 | Install the new app from the TestFlight invitation and start fresh there. |
| 4 | A TestFlight build stops opening 90 days after it was uploaded. The old app's last build (84, uploaded 2026-11-07) stops opening around **5 February 2027**, so finish step 1 before then. |

The lab sees the new app as a new iPad, with a new iPad ID.

## Questions, problems and feedback

- In TestFlight: take a screenshot in the app and tap Share Beta Feedback, or use the TestFlight app's Send Beta
  Feedback.
- Email PhotographAir support at aerosolsenseprivacy@gmail.com.
- To ask the lab to delete what your iPad sent, copy the iPad ID from Settings, under Diagnostics, and send it to the address
  above.

## Where to test

PhotographAir is meant for use in the United States.
