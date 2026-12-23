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

## Sign in with Apple

Without this, guests join in Dave's Feedback first and the app uses the pass it shares. With it, they join in the app itself with Apple's own button, and don't need Dave's Feedback:

```swift
.davesFeedback(app: "<site id>", signInWithApple: true)
```

It needs three things:

1. The Sign in with Apple capability on the app's target. Turn the setting on only once the app has it, because without it Apple's button always fails.
2. Kit 1.3.0 or later, and the Dave's Feedback service with migration 0012.
3. An app privacy text that mentions names. Dave sees the guest's name and what they send. The kit asks Apple for the name only, never the email address.

The sign-in stays in the app's own Keychain, not in the shared group. Anyone already signed in through Dave's Feedback carries on as before and never sees the button, unless Dave hasn't opened the app to them. "Signed in as …", under Comment and Idea, has Sign out and Delete my account.

## Setup steps

The `app add` checklist also lists these three setup steps:

1. Add this package to the app (Up to Next Major from 1.0.0; from 1.3.0 for Sign in with Apple).
2. In Keychain Sharing, add the group `com.dwpope.shared`, listed after the app's own group.
3. Add a URL type with the URL scheme `app add` prints (it starts with `dfb-`).

## Releasing a kit version

Tag the commit `X.Y.Z` (no "v", for example `1.0.1`) and push the tag. Apps that depend on the kit with Up to Next Major pick it up the next time they update packages.
