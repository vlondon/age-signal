# AgeSignal for agents

One Swift file that asks iOS for the person's age bracket where a law makes the app ask. Full description: [README.md](README.md).

## Adding it to an app

1. Check that the project builds with Xcode 26.4 or later. The app may support older systems, from iOS 13; there the code does nothing.
2. Add the package `https://github.com/vlondon/age-signal`, or copy `Sources/AgeSignal/AgeSignal.swift` into the app target. One of
   the two, not both.
3. Add `com.apple.developer.declared-age-range` = `true` to the entitlements of the **app target only**. The person has to switch on
   "Declared Age Range" for the App ID (Xcode does it with automatic signing). Tell them.
4. Find every place that starts third-party analytics, advertising or attribution. Move the start after the answer:

   ```swift
   await AgeSignal.shared.resolve()
   if !AgeSignal.shared.isChild { startAnalytics() }
   ```

   Call `resolve()` at every launch, from the main actor, once there is a screen. It returns at once when an answer is stored. Do not
   hide the first screen behind it: where the question is required, it waits for the person.
5. App extensions cannot ask. Write the result into the App Group in the app and read it there.
6. Try each answer in a debug build with the environment variable `AGE_SIGNAL` (`under13`, `from13to15`, `from16to17`, `adult`,
   `declined`) and check that analytics stay off for `under13`. Launch without it too: nothing should change.

Do not:

- send the bracket anywhere, log it, or attach it to analytics or purchases;
- treat `unknown` as a child or as an adult without asking the person who owns the app: it means "no answer";
- add your own region check: the system knows where the request is required;
- tell the person that the app now follows a law. What to change for each bracket is their decision, with a lawyer if needed.

## Working on this repository

- `swift test` on a Mac. For the iOS part: `xcodebuild build -scheme AgeSignal -destination 'generic/platform=iOS'`.
- Keep it one file without dependencies that also works when copied into an app.
- Everything about time and the system goes through `AgeSignalService` and `now`, so tests stay fast. New behaviour needs a test.
- No region lists and no legal advice in code or text; link to Apple instead.
