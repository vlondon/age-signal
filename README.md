# AgeSignal

Asks iOS for the person's age bracket where a law makes your app ask, and does nothing everywhere else.
One Swift file, no dependencies, built on Apple's [Declared Age Range](https://developer.apple.com/documentation/declaredagerange).

```swift
import AgeSignal

@main
struct MyApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .task {
                    await AgeSignal.shared.resolve()
                    if !AgeSignal.shared.isChild { startAnalytics() }
                }
        }
    }
}
```

## What it does

- **Asks only where it must.** The system says whether the request is required for this person
  (`requiredRegulatoryFeatures`, iOS 26.4 and later). If it is not, or the system is older, there is no question, nothing is
  stored and the app behaves as before.
- **Asks once.** At the first launch with no stored answer: a fresh install, or the first launch after the update that added this.
  A stored answer is refreshed after a year, without holding up the app.
- **Does not block the launch.** The check whether a request is required gets three seconds. After an error it tries again at the
  next launch, then once a week.
- **Keeps the answer on the device**, in `UserDefaults`. Do not send it to a server or to an SDK.
- **Never guesses.** A refusal or a range that does not fit is `unknown`. A later refusal does not erase an answer you already have.

| `AgeSignal.shared.bracket` | Meaning |
|---|---|
| `.under13` | the same as `isChild` |
| `.from13to15`, `.from16to17` | a teenager |
| `.adult` | 18 or older |
| `.unknown` | not asked, refused, or no clear answer |

What your app changes for each bracket is up to you.

## Add it

1. In Xcode: File > Add Package Dependencies, `https://github.com/vlondon/age-signal`. Or copy
   [`AgeSignal.swift`](Sources/AgeSignal/AgeSignal.swift) into your project.
2. Add the **Declared Age Range** capability to the app target (entitlement `com.apple.developer.declared-age-range`) and to
   its App ID.
3. Call `resolve()` at every launch and start third-party analytics only after it returns.

You need Xcode 26.4 or later to build. The app itself can run on iOS 13 and later.

App extensions cannot show the question. Resolve it in the app and pass the result to them through your App Group.
`AgeSignal.storedBracket(in:)` reads the stored answer without waiting, from any thread.

## Try it

Debug builds take a made-up answer from the environment variable `AGE_SIGNAL`: `under13`, `from13to15`, `from16to17`, `adult` or
`declined`. Set it in the scheme (Run > Arguments). Release builds ignore it.

For your own tests, pass a type that conforms to `AgeSignalService`:

```swift
let signal = AgeSignal(service: MyFakeService(), defaults: testDefaults)
```

`swift test` runs the tests of this package.

## With a coding agent

[AGENTS.md](AGENTS.md) has the steps to add this to an app and the mistakes to avoid. Point your agent to it.

## Not legal advice

This is a small piece of code, not a promise that your app follows a law. Which laws apply to you and what you must do for a child
is a question for a lawyer. Apple's own overview: [Age assurance](https://developer.apple.com/support/age-assurance).

## License

[MIT](LICENSE)
