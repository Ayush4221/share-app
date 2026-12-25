# Product

<!-- impeccable:product-schema 1 -->

## Platform

android

## Users
Two people standing next to each other: one with an Android phone (first a Galaxy S21 FE, now tested on a vivo V2030), one with an iPhone or a Mac. They want large photos, videos and files moved across now, at full quality. The Android owner has the app. The other person has only a browser and has never seen the page before.

## Product Purpose
Moves files directly between an Android phone and an iPhone or Mac over Wi-Fi or the iPhone's own hotspot. Success: a file arrives intact, quickly, and both people understood what to do without help. The goal is 1 GB in 30 seconds; it is a target, not a measured result.

## Positioning
The iPhone installs nothing: it opens a page served by the Android phone itself. No account and no cloud storage.

## Operating Context
- Phone app (Flutter): not connected, code shown, number shown, connected, receiving, sending, paused, done, no network, error, list of files.
- Web page served to the other device: connect, type the number, ready, sending, done, files on offer, disconnected.
- Used in daylight and at night, often one-handed, with both screens looked at in turn.

## Capabilities and Constraints
- Every connection is new. The code works once. The phone shows a 4-digit number that has to be typed on the other device. It is never sent there. Three wrong tries end the request, and the phone's owner can decline.
- One device at a time. Files travel both ways. Interrupted files continue.
- Approval decides who connects. It does not encrypt the files.
- Android keeps receiving in the background. Safari's page must stay open.
- The page must work offline from one small HTML file: no external fonts, scripts or images.
- The QR code must stay scannable.

## Brand Commitments
Name: Hotspot Drop. The owner asked for a look that is unique, animated with convincing physics, and not recognisably AI-made, and for the redesign to use the stageshow, impeccable and dimensional-drawing skills.

## Evidence on Hand
One real transfer: a 42 MB PDF from Safari on a Mac over shared Wi-Fi. No speed claim may be shown other than the live measurement.

## Product Principles
1. The next action is always obvious on both screens.
2. Show what is really happening: live speed, real files, real state.
3. Nobody gets in without a clear yes.
4. Motion explains where a file is going.

## Accessibility & Inclusion
Large text sizes, screen reader labels and the system's reduced-motion setting must keep working.
