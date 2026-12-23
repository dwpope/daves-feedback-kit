# DavesFeedbackKit

DavesFeedbackKit lets a TestFlight app show up in Dave's Feedback. It keeps a shared pass, the latest note and the installed build in the Keychain, so the app and Dave's Feedback can see the same things.

It also gives testers a welcome card the first time they open the app, and a three-finger screen for feedback. The package has two parts: `DavesFeedbackShared` (the shared Keychain storage, also used by Dave's Feedback) and `DavesFeedbackKit` (the welcome card and three-finger screen).

## The three-finger screen

A three-finger touch shrinks the app's screen into a framed picture with two buttons, Comment and Idea. Tapping the picture starts a comment pinned to that spot; Comment does the same without a pin; Idea sends a wish to Dave, and it reaches him as a comment marked Idea. The picture is always sent, and "Sent, thanks" shows after Send.

Another three-finger tap, or ✕, grows the picture back into the app. If something is typed, it asks before discarding it.

Kit 1.1 needs the Dave's Feedback service with database migration 0010; without it, ideas arrive as plain comments.

## The welcome card

The card is only as tall as its content and shows at most one thing to try.

## Add it to an app

Run `daves-feedback app add` for the project. It prints a checklist and a site id. Then add one line to the root view:

```swift
.davesFeedback(app: "<site id from daves-feedback app add>")
```

## Setup steps

The `app add` checklist also lists these three setup steps:

1. Add this package to the app (Up to Next Major from 1.0.0).
2. In Keychain Sharing, add the group `com.dwpope.shared`, listed after the app's own group.
3. Add a URL type with the URL scheme `app add` prints (it starts with `dfb-`).

## Releasing a kit version

Tag the commit `X.Y.Z` (no "v", for example `1.0.1`) and push the tag. Apps that depend on the kit with Up to Next Major pick it up the next time they update packages.
