# DavesFeedbackKit

DavesFeedbackKit lets a TestFlight app show up in Dave's Feedback. It keeps a shared pass, the latest note and the installed build in the Keychain, so the app and Dave's Feedback can see the same things.

It also gives testers a comment box inside the app, and a welcome card the first time they open it. The package has two parts: `DavesFeedbackShared` (the shared Keychain storage, also used by Dave's Feedback) and `DavesFeedbackKit` (the comment box and welcome card).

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
