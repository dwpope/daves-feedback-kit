# DavesFeedbackKit

DavesFeedbackKit lets a TestFlight app show up in Dave's Feedback. It keeps a shared pass, the latest note and the installed build in the Keychain, so the app and Dave's Feedback can see the same things.

It also gives testers a welcome card the first time they open the app, and a three-finger screen for feedback. The package has two parts: `DavesFeedbackShared` (the shared Keychain storage, also used by Dave's Feedback) and `DavesFeedbackKit` (the welcome card and three-finger screen).

## The three-finger screen

A three-finger touch shrinks the app's screen into a framed picture with two buttons, Comment and Ideas. Tapping the picture starts a comment pinned to that spot, and "Tap the picture to comment" says so; Comment does the same without a pin. The picture is always sent, and "Sent, thanks" shows after Send.

Another three-finger tap, or ✕, grows the picture back into the app. If something is typed, it asks before discarding it.

Ideas lists the app's backlog: what guests can vote for (or take their vote back from), what Dave is working on, and what's done. It shows no names. "Suggest something" sends a wish to Dave, which reaches him as a comment marked Idea; only he adds it to the list. An idea Dave sends with his own sign-in goes straight on it. With nothing in the backlog, Ideas goes straight to suggesting.

The list needs kit 1.4.0 and a Dave's Feedback service that lets the kit read a backlog and vote, so deploy the service first. With an older service the list says it couldn't load, and suggesting still works. An app that moves to 1.4.0 must say in its privacy text that votes are sent to Dave.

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
3. An app privacy text that mentions names. Dave sees the guest's name, their votes and what they send. The kit asks Apple for the name only, never the email address.

The sign-in stays in the app's own Keychain, not in the shared group. Anyone already signed in through Dave's Feedback carries on as before and never sees the button, unless Dave hasn't opened the app to them. "Signed in as …", under Comment and Ideas, has Sign out and Delete my account.

## Setup steps

The `app add` checklist also lists these three setup steps:

1. Add this package to the app (Up to Next Major from 1.0.0; from 1.3.0 for Sign in with Apple).
2. In Keychain Sharing, add the group `com.dwpope.shared`, listed after the app's own group.
3. Add a URL type with the URL scheme `app add` prints (it starts with `dfb-`).

## Releasing a kit version

Tag the commit `X.Y.Z` (no "v", for example `1.0.1`) and push the tag. Apps that depend on the kit with Up to Next Major pick it up the next time they update packages.
