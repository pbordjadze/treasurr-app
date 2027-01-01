# Treasurr and Paul's TV

Two iOS apps, `Treasurr/` and `Family/` (target `PaulsTV`), sharing `TreasurrKit` and `Shared/`.

**This repository is public. Only code goes in it.** Plans, decisions, backlog, server details and anything about
the people who use the apps are private: they live in `painting-company`, under `treasurr/`. That includes commit
messages, branch names, pull requests and CI output. Comments like "A13" or "D24" are numbers of private decisions.

## Rules

- No secrets, server addresses, host names, account names or real viewing data anywhere. Test fixtures use invented
  people and titles; never paste a real gateway response.
- The apps talk only to the gateway. If a screen needs a shape the gateway doesn't have, change the gateway first.
- The device token lives in the Keychain, on this device only.
- Show cached data first and refresh quietly. Stale data beats a spinner.
- Treasurr: writes and launch go behind Face ID. Paul's TV has none, because it can only ask for things.
- Paul's TV is for people who aren't technical: plain words, large type, one obvious thing per screen. Errors go
  through `APIError.familyMessage`.
- Native first: SwiftUI, Swift Charts, Swift concurrency. Add a dependency only if it clearly earns it.

## Working here

- Code that doesn't need UIKit or SwiftUI goes in `TreasurrKit` with tests. `swift test --package-path TreasurrKit`
  runs on Linux and is the fast check. The views compile only on macOS.
- The project file is generated from `project.yml` by XcodeGen. Add files under `Treasurr/`, `Family/` or `Shared/`.
- A view built from another file that has `@State private var` gets an explicit `init`, so the memberwise
  initializer can't become private.
- CI tests TreasurrKit on Linux and builds both apps on GitHub's macOS runners. Never add a self-hosted runner: a
  stranger's pull request would run on it.
- To put a build on TestFlight: Actions > TestFlight > Run workflow, on `main`, with "Upload" ticked. Only the owner
  gets it. Its secrets are listed at the top of `testflight.yml`.
