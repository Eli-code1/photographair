# PhotographAir privacy policy

Policy version 2.

Takes effect 15 November 2026.

## The short version

PhotographAir helps a person document indoor air sampling in rooms, for university research. If you agree, the iPad sends rooms, CO2 readings, what you type, the pictures you've checked, the app's logs, and a few facts about the iPad to the research lab. If you don't agree, the app works the same and sends nothing to the lab. You can change your answer at any time in Settings, under Sync.

In this policy, "iPad" means the iPad or iPhone the app runs on.

## Who runs this

PhotographAir is run by the David O'Connor lab at the University of Wisconsin-Madison.

For privacy questions, write to PhotographAir support at aerosolsenseprivacy@gmail.com.

The lab uses what the app sends to study the air in rooms where air samples are taken: how air moves through a room, how much fresh air it gets, and where in the room a sampler is best placed. The pictures and room scans also help the lab make the app better at finding vents.

## Who may use the app

PhotographAir is for adult researchers and study staff, and for adults the study invites to use it.

## Before you scan

Scan only rooms you're allowed to scan, and tell the people in the room before you scan or take pictures. Put papers away and turn screens off or away first, so they stay out of the pictures.

## Your choice

The first time the app opens with sending built in, it asks you. Until you agree, nothing goes to the lab. That also held for any iPad that was already sending before this screen was added: it stopped sending until someone answered.

| Your answer | What happens |
|---|---|
| Agree and send | The iPad sends on its own, as described below. That includes the rooms already on the iPad from before you answered. |
| Continue without sending | Nothing goes to the lab. Scanning, placing, readings and exports all work the same, and rooms stay on the iPad. Anything you record while sending is off stays on the iPad, also after you turn sending on later, unless you choose to send that room from its screen. |

Your answer is kept on the iPad with the policy's version and the date. When you agree, the iPad also sends the lab a small record of it (the policy's version, the date, the iPad ID and the app's version), so the lab can show who agreed and when. A no is never sent, since nothing is sent after a no. If this policy gets a new version, the app asks again, and it doesn't send anything until you answer. If you delete the app, your answer goes with it, and you'd be asked again after installing it.

## What goes to the lab if you agree

| What | What's in it |
|---|---|
| Rooms | The room's name, number, building and floor, whether doors and windows were open, whether the air system was on, about how many people use the room, the activity there, and your notes. |
| Room scans | The room's shape from the scan (walls, doors, windows, furniture), the 3D model, and the iPad's world map of the room, which is built from the camera's pictures of the room. |
| Vents and samplers | Where you placed them, their types, labels, sizes and notes, your answers about the vents the app offered, and the app's own notes on what it found. |
| Pictures | Pictures taken during the scan, pictures of vents you answered about, and photos you took, each with when it was taken and where the camera stood. Only pictures you've checked go; see below. |
| CO2 readings | CO2, temperature, humidity and pressure from your Aranet4 sensor (the one kind of CO2 sensor the app reads, over Bluetooth) with their times, the sensor's name, where the sensor sat, your notes, how many people you said were in the room and when, and the fresh air and risk estimates the app worked out. Readings kept in the file from before guided sessions go along in the file. When the app first sets up a sensor and changes how often it reads, it saves the sensor's whole history from before that (a file named co2-sensor-log-before-setup), and that file goes too. The Aranet4 keeps up to its last 5,040 readings, so this can reach back days or weeks, to places the sensor was before. |
| Projects | The project's name, date and notes, and the site and investigator if you typed them. |
| The app's logs | The app's record of what it did and any problems it had, plus the logs of its self tests. |
| About the iPad | An ID Apple gives this app on this iPad (identifierForVendor), the iPad's name as the system gives it to the app (usually just "iPad"), the iPad's model, and the app's build number. |
| Your yes | The small record of your answer: the policy's version, the date, the iPad ID and the app's version. |
| Sending records | When each batch was sent, how many files and how big, and how it ended. |

What you type goes as you typed it. So a name in the investigator field or in a note reaches the lab, and together with the iPad's ID it can connect the data to a person.

The app's logs are written to hold fixed text, numbers, states and IDs, not what you type. However, an error message from the system can quote a file's name, so we don't promise that a log never holds anything else.

## What stays on the iPad

- Pictures that are waiting to be checked, and pictures marked "Stays on this iPad"
- The check's own results for each picture
- The small pictures of possible vents, and any training pictures you turned on
- Your answer to this policy (a yes also goes as the small record above)
- Everything recorded while sending was off, unless you choose to send that room (see How to stop)

The app asks for no location permission and saves no GPS position, but the rooms, the pictures and the site you type can still show where a room is. It doesn't use the microphone. It has no account, no sign in, no advertising and no analytics service. The only place the app itself sends anything is the lab's server below.

Everything the app works out from pictures and rooms runs on the iPad: the vent search (Apple's rectangle search, the app's own trained vent finder and Apple's MobileCLIP image model), the outline of a vent you place, the check for people and readable text, the vent type suggestions and the sampler placement suggestions (these two can use Apple's on-device model). None of them send anything anywhere. The check for people only finds that a person may be in a picture: it doesn't recognize anyone and keeps no face data, just whether a picture was marked and how many pieces of text it found.

## How pictures are checked

A picture goes to the lab only after you've looked at it. Each room with waiting pictures shows a card on its screen, and that card opens Check pictures.

- First the iPad looks for people in each picture (faces, bodies, hands, and parts of a person) and for readable text, and marks the ones it thinks show someone or text, or can't read, as "Stays on this iPad".
- Then you look. A tap changes a mark, and Done records your marks. Only then can the pictures you left as "can go" be sent.
- A picture nobody has looked at waits on the iPad, and a picture that changes waits for another look.

The iPad's look can miss people. In one test on 136 pictures it missed about 8 that showed part of a person, such as a hand or shoe tips. That's why your look decides, and it's also why we can't promise that no picture at the lab shows a person: a person can miss someone too. If you see one, tell the contact above.

Pictures sent before 27 October 2026 went without this check, and they're already at the lab.

The check covers pictures only. The 3D model, the world map and the room's other files aren't looked at this way.

## Where it goes

Everything goes to the research lab's LabKey server at dholk.primate.wisc.edu, in the folder dho/projects/evirus/photographair, over an encrypted web connection (HTTPS). Every iPad uses the same account, and that account can only add to the folder: it can't read, change or delete what's there.

The lab can see the data, and so can researchers outside the university who work with the lab on this research. It's used only for research. The data itself is never made public, never sold, and never given to advertisers or data brokers. Results from it may appear in research presentations, and only with the consent of the site where the rooms are.

The data is kept on the lab's LabKey server, which runs LabKey's enterprise edition.

The lab keeps the data until you ask for it to be deleted.

## When it sends

The iPad sends on its own, with nothing to tap:

- while the app is open, and for a short while after you leave it
- while the iPad charges on Wi-Fi, even with the app closed, whenever the system allows it
- over Wi-Fi, or over cellular if you turn on Use cellular
- when the battery is at 20 percent or more, or the iPad is on power
- never during Low Data Mode, and never while a camera screen is open

## How to stop

Turn off Send to the lab in Settings, under Sync. The iPad stops the send under way and takes back the big uploads it had handed to the system. A file that already reached the lab stays there. Pause sync is there too, for a day you'd rather nothing new started; it doesn't stop a send that's already under way the way this switch does.

If you turn sending on again, the iPad picks up where it left off, but what you recorded while it was off doesn't go on its own. A room you made or changed while sending was off stays on the iPad, and so does everything you add to it later, its pictures and CO2 readings too. Its screen asks you once whether to send it: Send to the Lab sends that room (its pictures still wait until you check them, and if its project was made or changed while sending was off, the project's details go with it), and Keep on This iPad keeps it here for good. You can change your mind later with Send This Room to the Lab on the room's screen. Your answer is for that room only, and the other rooms stay. That includes a room where a CO2 reading was still running while sending was off. A project you made while sending was off stays with all its rooms, and a project whose details you changed while it was off keeps those details on the iPad (its other rooms can still go). The app's log lines from that time stay too, and the app's logs that do go leave out the IDs of the rooms and projects that stay. Pause sync isn't the same: what you record while paused goes later.

Deleting a room, a project or the app removes it from the iPad only. Stopping or deleting never removes anything from the lab, because the app never does that.

## Asking for your data to be deleted

To ask for data already at the lab to be deleted, write to PhotographAir support at aerosolsenseprivacy@gmail.com.

Send the iPad ID with your request, so the lab can find what this iPad sent. It's the iPad ID in Settings, under Sync, and the Copy button there copies it. It usually changes if you delete the app and install it again, so copy it before you delete the app.

The lab deletes what this iPad sent within 30 days of your request. It can't take back copies already shared with researchers who work with the lab, or results already presented or published.

## When you share something yourself

Exports and Share pictures for research (Settings, Research pictures) go wherever you send them, whichever answer you gave above. These aren't sent to the lab by the app. Share pictures for research holds only the pictures you've checked and left as "can go", plus room files with your notes on what you placed and the project and room names. That's the same whichever answer you gave. If you said no or turned sending off, the Share pictures sheet lets you check them, and the room screen doesn't ask. Your marks are kept, so a picture you left as "can go" goes to the lab if you later turn sending on, unless its room was recorded into while sending was off. Then it stays on the iPad, unless you choose to send that room. Exports leave out pictures marked "Stays on this iPad" on Check pictures. Pictures still waiting to be checked do go in an export, along with your own photos, your notes and any training pictures you turned on, so look through an export before you share it.

## On the iPad itself

Everything the app saves is in its own storage on the iPad. Nothing in the app removes it after sending. The iPad's own backups may include it, and those follow your iPad's settings, not this app.

## If you test through TestFlight

TestFlight is Apple's app for trying test builds, and Apple runs it under its own privacy policy, not this one. It gives the university's App Store team, which includes the lab, some facts on its own: the name and email the invitation went to (not if you joined with a public link), when you installed the app and how often you opened it, crash reports, and any feedback and screenshots you send with Send Beta Feedback, together with facts about the iPad at that moment, such as its model, system version, battery, free space, time zone, carrier and connection.

## Changes to this policy

A new version of this policy gets a new version number, and the app asks you again before it sends anything else.

Version 2 says who runs PhotographAir and how to reach them, what the lab uses the data for, that researchers who work with the lab can see it, only for research and never made public, how long it's kept, how to ask for deletion and how soon it happens, and what TestFlight shares. It also says that the CO2 sensor's saved history from before setup goes to the lab too, that a yes goes to the lab as a small record of your answer, and that the iPad ID is in Settings, under Sync. It also names the Aranet4 as the CO2 sensor the app reads, says who may use the app and what to do before you scan, and says that the app runs on an iPhone too.
