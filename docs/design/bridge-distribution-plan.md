# Bridge distribution — plan

26 December 2026 · Proposal. Nothing here is built yet.

House Remote cannot be sold until a customer can get the bridge running without us. Today nobody outside this house can: the Docker image has never been published, and three of the app's features depend on things only our own bridge has. This plan covers how to package the bridge, what must change in the app and bridge before submission, and in what order.

## Where things stand

- The bridge is the `djehring/roon-web-stack` fork: one Node 22 process (Fastify API, Angular web UI, Bonjour advertiser). Its runtime dependencies are all plain JavaScript, so it can be repackaged without native build steps.
- The CD workflow builds a multi-arch image on a GitHub Release, but there has never been a release. `gh run list --workflow cd.yml` is empty, the repository has no releases, and Docker Hub `djehring/roon-web-stack` exists with zero tags. `doc/deploy.md` describes an image nobody can pull.
- Our own bridge runs from a source checkout under a macOS LaunchAgent, with `ROON_CORE_HOST` hard-coded because the agent gets no multicast.
- Onboarding assumes a bridge already exists. The "finding" step's subtitle reads "Bonjour advertises _roon-web-stack._tcp on the HTTP port. Simulator: type host:port."

## Where customers could run it

The best evidence found is a Roon community poll from August–September 2025 ([Poll: More about your roon systems and use cases](https://community.roonlabs.com/t/poll-more-about-your-roon-systems-and-use-cases/305197)). It is a self-selected forum sample, so treat the shares as rough.

| Primary Roon Server platform | Votes (148) | Share | Can host the bridge today? |
| --- | --- | --- | --- |
| ROCK on NUC | 50 | 34% | No. Locked-down appliance; needs a second device |
| macOS | 30 | 20% | Only from source. Docker Desktop breaks multicast |
| Windows | 22 | 15% | Only from source. Same Docker Desktop problem |
| Linux PC | 20 | 14% | Yes, once the image is published |
| NAS | 9 | 6% | Yes, once the image is published |
| Other | 17 | 11% | Includes Nucleus owners, who were sent to a separate poll (16 of its 40 voters own one) |

The same poll's primary client question (147 voters): iPad 63, iPhone 21, Windows PC 19, macOS PC 17, Android 19. More than half already control Roon from an Apple device.

What this says:

- **A Docker image alone serves about a fifth of the market** (Linux plus NAS). It is the cheapest thing to ship and the least sufficient.
- **Mac and Windows hosts are a third of the market and badly served by the existing extension ecosystem.** [Roon Extension Manager](https://github.com/TheAppgineer/roon-extension-manager/wiki/Installation) tells both to set up a Linux virtual machine. A native installer would be easier than anything else on offer.
- **ROCK and Nucleus owners are the largest group, at least a third, and have nowhere to run anything.** The community's standing answer is a Raspberry Pi: [rooExtend](https://community.roonlabs.com/t/rooextend-the-easy-start-with-roon-extensions/167563) ships as a Pi SD-card image with nightly updates, and its author says he has no capacity to support other platforms. These customers either use a Mac or PC they already own, add a Pi, or need the app to work with no bridge at all.

## Recommendation

Ship three packages built from one release pipeline, in this order, and put a "get the server" step in the app that sends each customer to the right one.

1. **Docker image**, published for real, and listed in Roon Extension Manager. Covers Linux, NAS and people who already keep a Pi for extensions.
2. **A desktop server app for macOS and Windows**: menu-bar or tray icon, starts at login, updates itself, shows the pairing code. Covers Mac and Windows hosts, and ROCK or Nucleus owners with a computer that is usually on.
3. **Direct-to-Roon basic mode in the iOS app**, so playback control works with no bridge, and the bridge becomes the upgrade that adds history, AI search, Cinema sharing and Lock Screen updates. This is the only option that fully serves ROCK and Nucleus owners.

Run a TestFlight beta on step 1, launch on the App Store after step 2, and treat step 3 as the first major update unless the beta shows that most testers are stuck without it.

## Before any submission

These block a public release whatever the packaging.

**1. Live Activity push needs a relay, or must be cut.** The bridge signs APNs requests with our private `.p8` key ([live-activities.md](/Users/david/Development/Projects/roon-web-stack/doc/live-activities.md)). That key cannot be given to customers. Either:

- run a small hosted relay that holds the key. Bridges post `{ activity token, payload }`; the relay signs and forwards to Apple. It needs per-token rate limits and a payload size cap, and must not log payloads. Track titles and thumbnails would pass through it, so the privacy policy and App Privacy label must say so. Home Assistant handles local push the same way; or
- ship 1.0 with local updates only, and say that Lock Screen and Watch Smart Stack cards refresh while the phone app is running.

Recommended: the relay. Watch and Lock Screen updates are a headline feature, and the relay is a small serverless function.

**2. App Review needs a way in without Roon.** The demo store is compiled out of Release builds ([DemoStore.swift:4](/Users/david/.t3/worktrees/roon-ios/t3-42f3d0fa-05d734f99990d7db/RoonRemote/DemoStore.swift:4)). Add a "Try the demo" button on the first onboarding screen in Release, on iPhone, iPad and Apple TV. Mention it in the review notes with a short video of the real thing. It also lets a buyer look around before setting anything up.

**3. Bridge and app must stop needing matched versions.** The README says "deploy the matching bridge before installing the app" in three places. App Store updates arrive on their own schedule, so that ordering cannot be kept.

- Every bridge build reports version `1.0.0`: webpack stamps the `package.json` version, which has never changed. Stamp it from the release tag.
- The app already checks per-feature capabilities for Cinema and history. Make that the rule for everything new, and add one check on connect: below a minimum bridge version, show "Update House Remote Server" with instructions instead of failing feature by feature.
- Policy: an app release works with the previous two bridge releases. Bridge releases go out first.
- The bridge checks for a newer release daily and exposes the result, so the app and web UI can show "update available".

**4. Cinema libraries are outside the Docker volume.** Compose mounts only `/usr/src/app/config`. Cinema libraries and shared personal photos are written to `cache/time-capsules` under the working directory, track stories to `cache/track-stories`. Reading the Dockerfile and compose file, pulling a new image would discard them; this has not been tested. Move all state under one data directory, set by one variable, with a per-platform default.

**5. Names.**

- "Roon Bridge" is Roon Labs' own endpoint software. Calling ours a "Roon bridge" in onboarding will confuse exactly the people who buy this. Suggested customer-facing name: **House Remote Server**.
- The extension appears in Roon Settings → Extensions as "roon web stack @hostname", which the customer must recognise and enable. Rename it to match.
- The fork uses the same `extension_id` as upstream nihilux (`roon-web-stack`). Change it before the first public release; changing it later makes every customer re-enable the extension.
- "Roon" is a registered trademark. The app name is fine, but the Watch target's product name is `Roon` and Info.plist offers `Roon` as a Siri alternative app name. Remove both before review, and describe the app as "for Roon" rather than as Roon.

**6. Pricing must survive a failed setup.** A customer who pays up front and cannot get the server running will ask for a refund and leave one star. Make the download free, with the demo, and charge through an in-app purchase after a first successful pairing, ideally with a trial. rooWatch does something similar: a free app and a licence with a seven-day trial.

**7. Tell Roon Labs.** Paid extensions exist (rooExtend), and the API libraries are openly licensed, but no written policy on commercial use or naming turned up in searching. A short note to Roon before launch is cheap, and their community forum is also where the first customers are.

## The packages

### Docker image

Mostly done. Remaining work:

- Cut the first release so CD runs. Publish to GHCR as well as Docker Hub; GHCR needs no extra secret.
- Fix the data directory (item 4), stamp the version (item 3), add a `HEALTHCHECK` on `/api/version`.
- Submit an entry to the [Extension Repository](https://github.com/TheAppgineer/roon-extension-repository) so Extension Manager and rooExtend users get a one-click install. The README documents the entry format but not how to submit, and the wiki was last edited in December 2022. Confirm the project is still accepting entries before counting on it.
- Write copy-paste instructions for Synology Container Manager, QNAP and Unraid; add an Unraid template if beta testers ask.

### Desktop server app (macOS and Windows)

One codebase for both. The bridge is already a Node program, so an Electron shell can run it in-process and gives us signed installers and automatic updates for both platforms from one build. The cost is size (around 100 MB installed) and a heavier idle footprint than a native app.

What it does:

- Menu-bar or tray icon showing: connected to Roon or not, the pairing code, a QR code, "Open settings", "Check for updates", "Quit".
- Starts at login. On a Mac, an optional "keep this Mac awake" setting.
- First run walks through the only unavoidable manual step: Roon → Settings → Extensions → Enable.
- Stores data in the platform's application support directory.

Still to prove: notarisation on macOS, which needs a Developer ID Application certificate (the keychain on the development Mac holds only an Apple Development identity); start at login; code signing on Windows (Azure Trusted Signing or a certificate) so SmartScreen does not block the installer; and the installer adding the Windows Firewall rule.

#### Spike results, 26 December 2026

Both spikes ran on the development Mac (macOS 27, Apple silicon) against the real Roon Server on another machine. Nothing in the bridge checkout was changed.

**Bundling: works.** The bridge builds into one 6.7 MB JavaScript file (1.6 MB gzipped) with all dependencies inlined, and runs from an empty directory.

- Three changes to `webpack.config.js`: remove `externals: [nodeExternals()]`, add `.js` and `.json` to `resolve.extensions`, and add `LimitChunkCountPlugin({ maxChunks: 1 })` so the OpenAI SDK's lazy chunk is not split out.
- The only build warnings are the two optional native add-ons of `ws`, which it runs without.
- esbuild cannot build the bridge as it stands: eight files use `const enum`s declared in `roon-web-model`'s `.d.ts` files, which only the TypeScript compiler can inline. Keep webpack with `ts-loader`.
- Checked on the running bundle: `/api/version`, the web UI and its assets, gzip, HTTPS, the pairing endpoints, Bonjour, and discovery of and registration with Roon Server.
- Not checked: anything after the extension is enabled in Roon (browse, transport, artwork) and the OpenAI routes.

**Multicast inside an app: works, once the customer clicks Allow.** A 70-line AppKit menu-bar shell, a bundled Node 22 binary and the bundle above make a 39 MB zipped app.

- macOS attributes the Node child's network use to the app. It created the Local Network record under the app's bundle ID, and the prompt showed our `NSLocalNetworkUsageDescription` text.
- After Allow, the bridge inside the app discovered Roon Server by itself, with no `ROON_CORE_HOST`, and advertised over Bonjour on both interfaces.
- The grant took about half a minute to reach the already-running process in the one run measured. No restart was needed.

What the shipped app must handle, all seen in the spike:

1. **Node needs our own signing identity.** With the stock Node.js binary inside the app, macOS applied the Mac's existing permission for a tool called `node` and never asked about the app. On a customer's Mac that would mean no prompt, or a silent block if they once declined `node`. Re-signing Node with our identifier, which notarisation requires anyway, gives the expected prompt.
2. **The bridge crashes while access is undecided.** Multicast sends and plain connections to Roon Server both fail with `EHOSTUNREACH`. The log points to the Bonjour responder: it hit that error answering a query, nothing caught it, and the bridge shut down. Any iPhone browsing for bridges would trigger this. The advertiser needs an error handler, and the shell should restart the bridge if it exits.
3. **Seeing Roon is not proof of access.** Roon Server's announcements still arrive while access is blocked. The first-run screen should count access as granted only when a connection to Roon Server succeeds.

4. **The permission may not survive an update.** A rebuilt app with the same, already-allowed bundle ID was asked for permission again, and was blocked until the prompt was answered. The original build, relaunched, had access straight away. So macOS treats a changed binary as a new app rather than failing silently. The spike builds are ad-hoc signed, so macOS can only tell them apart by their exact binary. A Developer ID signature gives every version the same identity, which should carry the permission across updates, but that is untested. A prompt after every update would stop the server on an unattended Mac until someone noticed, so check this with the first two notarised builds, before any customer has one.

The shell, probe and build script are kept in [bridge-distribution-spike](bridge-distribution-spike/).

The LaunchAgent problem that led to pinning `ROON_CORE_HOST` did not reproduce. A control run of the same probe under a temporary LaunchAgent discovered Roon Server first time: `node` at the nvm path now holds its own Local Network permission on this Mac.

Not covered: a Mac that has never run Node, the "Don't Allow" path, Intel Macs, earlier macOS versions, and the Electron shell. The spike used a native shell, so the Electron recommendation above is still untested.

Alternative for the Mac only: a native SwiftUI menu-bar app that launches a bundled Node runtime, updated with Sparkle. Smaller and tidier, but Windows would then need its own shell, which is roughly double the work. Worth it only if Windows is dropped from launch.

### Direct-to-Roon basic mode

The Roon extension protocol is JSON over a WebSocket to Roon Server, plus UDP discovery. Home Assistant talks to Roon this way without Node. The iOS app could register itself as the extension and do transport, volume, grouping, queue, browse and artwork directly.

- Bridge-only features stay bridge-only, because they need something that is always on: recently played, Lock Screen updates while the app is suspended, Cinema sharing between devices, and AI search with a shared key.
- Discovery needs Apple's multicast networking entitlement, which requires a request to Apple. Typing the server address is the fallback.
- This is the large item. The app's store currently consumes the bridge's REST and event-stream model, so it needs a second backend behind the same interface. Size it properly before committing.

### Not planned

- **A Raspberry Pi SD-card image.** The existing deploy outline rules it out and that still seems right for launch: Extension Manager covers people who already own a Pi. Reconsider if the beta shows ROCK and Nucleus owners without a spare computer and direct mode is still far off.
- **Native Linux packages.** Docker covers Linux.
- **A Mac App Store build of the server.** Sandboxing an embedded Node runtime is possible but review is uncertain. Direct download first.

## Getting the customer from the App Store to a running server

1. First screen: "Set up" or "Try the demo".
2. Set up looks for a server by Bonjour. If one answers, go straight to pairing.
3. If none answers after a few seconds: "House Remote needs a small helper on a computer at home." Ask what runs Roon (Mac, Windows PC, NAS or Linux, Nucleus or ROCK, not sure) and show the matching instructions, with a short link, a QR code and a share button so the link can be opened on the computer.
4. Pairing by QR: the server shows a code that opens `houseremote://pair?...` with address and PIN. The typed six-digit PIN stays for Apple TV and as a fallback.
5. The "waiting for Roon" step shows where the Enable button is in Roon, with a picture.

This needs a small website regardless: setup page, downloads, privacy policy and support address. App Store Connect requires the last two.

## Order of work

| Stage | Contents | Result |
| --- | --- | --- |
| 1 | Data directory, version stamping, rename, new `extension_id`, first release, published image | Anyone on Linux or a NAS can install |
| 2 | Release demo mode, setup step, minimum-version screen, website, push relay or cut | TestFlight beta, recruited on the Roon forum. Ask every tester what runs their Roon Server |
| 3 | Desktop server app for macOS, then Windows; QR pairing | App Store launch |
| 4 | Direct-to-Roon basic mode | Works for ROCK and Nucleus owners with nothing else to install |

Later: an AI search service we host, sold as a subscription, so customers do not need their own OpenAI key.

## Decisions needed

1. **Launch scope.** Launch after the desktop app covers Mac and Windows (recommended), or launch with Docker only and add the rest later.
2. **Desktop app technology.** Electron for both platforms (recommended), or native Mac first and Windows later.
3. **Live Activity push.** Hosted relay (recommended) or cut from 1.0.
4. **Pricing.** Free with in-app unlock after pairing (recommended) or paid up front.
5. **Direct mode.** First major update (recommended), or before launch if the beta shows most testers cannot host a server.
6. **Name** for the server. Suggested: House Remote Server.

## Sources

- [Poll: More about your roon systems and use cases](https://community.roonlabs.com/t/poll-more-about-your-roon-systems-and-use-cases/305197) (Roon community, Aug–Sep 2025)
- [Roon Extension Manager: Installation](https://github.com/TheAppgineer/roon-extension-manager/wiki/Installation)
- [Roon Extension Repository](https://github.com/TheAppgineer/roon-extension-repository)
- [rooExtend: the easy start with Roon Extensions](https://community.roonlabs.com/t/rooextend-the-easy-start-with-roon-extensions/167563)
- [rooWatch on the App Store](https://apps.apple.com/us/app/id1591645648) and its [community thread](https://community.roonlabs.com/t/roowatch-smart-control-for-roon-using-apple-watch-and-siri/189359)
- [Extensions on Windows; an alternative approach](https://community.roonlabs.com/t/extensions-on-windows-an-alternative-approach/81652)
