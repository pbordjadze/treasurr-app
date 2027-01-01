# Treasurr and Paul's TV

Two iOS apps for one personal media server, built from one Xcode project:

- **Treasurr** (`Treasurr/`): the owner's control room. Requests, activity, live TV, and watch and server stats.
- **Paul's TV** (`Family/`): for family and friends. Find something, ask for it, see when it's ready.

Both talk only to a private gateway, which holds every credential. The apps contain no server address and no
secrets: they get both from a pairing code or an invite. Without a gateway they can't do anything.

## Layout

```
project.yml      XcodeGen spec (the .xcodeproj is generated, not committed)
Treasurr/        the Treasurr app
Family/          the Paul's TV app
Shared/          views and helpers both apps use
TreasurrKit/     models, API client, screen models; tests with invented fixtures
scripts/         draws the app icons
```

SwiftUI, Swift Charts and Swift 6 concurrency, iOS 18 and later, no third-party dependencies.

```sh
swift test --package-path TreasurrKit              # also runs on Linux
brew install xcodegen && xcodegen generate         # then open Treasurr.xcodeproj
```

This is a personal project, shared as is.
