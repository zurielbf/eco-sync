# AGENTS.md — EcoSync

## Mission
EcoSync is an experimental, read-only-first iOS companion application for private, personal use with a factory Ford EcoSport 2018 Impulse head unit. The owner verified the initial Ford AppLink / SmartDeviceLink (SDL) connection with the factory unit. EcoSync uses Apple Maps routes and foreground or active background Core Location guidance. The iPhone experience uses native tabs, a full-screen MapKit surface, the shared Apple Music player and persistent local diagnostics. MEDIA is the production Ford registration profile. Record which features have been demonstrated on the owner's hardware.

EcoSync is installed locally with development signing. App Store publication, TestFlight, commercial distribution, and monetization are outside the project scope.

## Known hardware (user-verified, December 2026)
- Vehicle: Ford EcoSport Impulse 2018, 1.5 L three-cylinder Dragon, manual transmission.
- Original radio reports **SYNC 3 version 2.3.18095**.
- Small **non-touchscreen** display with physical buttons and rotary OK control, plus USB ports and Bluetooth.
- Target physical device: **iPhone 18 Pro**. Previous audio playback and browsing over USB and Bluetooth were observed on an iPhone 17.
- The owner verified EcoSync in the native SYNC Mobile Apps menu using SDL iOS SDK **7.6.1** and development ID `1234`. The head unit displayed **EcoSync — Conectado**. On RPC **4.2**, the owner verified rendering of all four text fields and dynamic updates for simulated navigation and media. The head unit clipped lines earlier than advertised. Selecting Bluetooth audio appeared to move EcoSync to HMI BACKGROUND while it remained registered. Build 7 physical logs confirm successful MEDIA registration, HMI FULL, SDL AUDIBLE and iOS USBAudio. Speaker output, Ford source selection and coexistence remain separate observations.
- Music playback and USB connectivity are **not** proof that SDL registration works.
- No CarPlay, graphics projection, arbitrary head-unit UI, vehicle data access or application approval has been verified.

## Engineering principles
1. Be evidence-driven. Separate **verified**, **implemented**, **emulated**, **device-tested**, and **blocked/unverified** capabilities in all reports.
2. Do not invent Apple entitlements, Ford app approvals, protocol compatibility, SDK methods, head-unit capabilities or test results. Look up exact APIs from the locally available SDK and official documentation.
3. Preserve the OEM head unit and vehicle configuration. **No ECU/APIM flashing, CAN injection, diagnostic writes, module coding, hidden-menu changes, jailbreak, or firmware alterations** as part of this project.
4. Do not attempt to bypass Apple MFi / iAP, code signing, accessory protocol permissions, Ford authorization, or AppLink review requirements.
5. Use Apple Maps, Core Location and Apple Music as the only runtime sources. Keep deterministic fixtures exclusively in test targets. The SDL TCP emulator and parked graphics probes belong under Developer Tools. Apple Music uses the native Music queue with user authorization. Record metadata availability, iOS audio route, SDL audio state and the selected Ford source as separate observations. Keep route geometry and raw location in memory for the active route or preview. Store only bookmark names, search labels and optional Maps place references privately for favorites and recent destinations. Treat OBD2 as outside this milestone.
6. Avoid collecting or publishing VIN, device identifiers, location, health, contacts or raw diagnostic logs. Mask sensitive information in samples and screenshots.
7. Use a real physical iPhone for iAP/USB validation. A simulator/emulator success must never be described as actual Ford hardware validation.
8. Keep changes focused, reversible and testable. Prefer the smallest feature that disproves an assumption early.

## Stack & architecture
- Native **Swift** and **SwiftUI** for the iOS diagnostic/status UI.
- SmartDeviceLink iOS SDK for SDL integration; use an existing downloaded SDK if accessible, otherwise use an officially supported versioned dependency and pin it. Do not vendor a full SDK into this repository without a concrete reason.
- Prefill physical SDL mode with the editable unofficial development ID `1234`. Pass the selected ID through the normal SDK flow and report the actual registration result. Manufacturer and platform requirements still apply.
- Use Apple ExternalAccessory only where documented and authorized; configure required Info.plist protocol strings from verified SDK/official guidance, not guesses.
- Keep SDL transport/session handling behind an abstraction; SwiftUI views must not directly control connection lifecycle.
- Prefer a lean structure: App entry point, Connection/SDL service, observable state, diagnostics/logging and tests. Do not introduce backends, accounts, analytics, cloud services, OBD2 packages or paid dependencies for milestone 1.
- Use public MapKit and Core Location for live routing and progress. Render maps only with Apple MapKit on the iPhone, and retain the verified text layout on SYNC.
- Inject navigation and now-playing providers into the driving screen presenter. Use the head unit’s negotiated text fields, current template, and SDL permissions. Keep both sections on one screen, throttle updates, and preserve native Ford audio and button handling.
- Dependency injection for mock/fake transports; cancellation and reconnect states must be explicit.
- Minimum iOS version and Xcode/Swift versions should be selected based on the installed tooling and SDK compatibility, then recorded in README.

## iPhone design and persistent diagnostics
- ECO-009 uses an original EcoSport side-profile illustration and EcoSync icon. Keep the vehicle hero compact, use navy and electric blue for vehicle and route actions, and reserve rose for Apple Music. Reuse EcoDesign, EcoPressStyle, the destination shortcuts, the maneuver/readout views and album-art rendering.
- Keep the map behind destination search and route information. Use native sheet detents for destinations and route preview, and a compact guidance panel during navigation. Keep map controls and Apple attribution visible.
- Use the native tab accessory on iOS 26.1 and later for the mini player, with a safe-area inset on earlier systems. Keep animation local. Respect Reduce Motion for marquee and prefer wrapping at accessibility sizes.
- Browse the authorized Apple Music library through MusicKit. Browse, filter and open artists without replacing the queue. Only an explicit playback action may replace the existing SystemMusicPlayer queue. Requests and artwork stay within Apple's frameworks, and no library item or play history belongs in diagnostics.
- Keep Ford connection user-initiated. Accessory discovery reports visible protocol matches, which do not identify an authorized target or guarantee SDL registration.
- Use the validated SDL MEDIA registration configuration for normal Ford connections, retries and reconnections. The SDK maps `appHMIType=MEDIA` to `isMediaApplication=true`. Keep the persisted troubleshooting profile and manual non-media registration under Developer Tools. Report the failure and expose retry with the same profile when MEDIA is rejected. Keep Music authorization separate from registration and preserve the shared system playback queue.
- Use the native SwiftUI Inicio, Navegar, Música and Ajustes tabs in Spanish (Mexico). Share typography, spacing, surface, radius and electric-blue accent tokens through EcoDesign. Respect system light/dark appearance, Dynamic Type, accessible controls and Reduce Motion. Keep high-frequency updates local to the affected values.
- Use PersistentLog for disk diagnostics. Keep the bounded connection and navigation histories for the diagnostic panels. Serialize file writes off the main thread, use UTC timestamps and session-local sequence numbers, flush on important errors and background transitions, and keep rolled files subject to the user's storage limit.
- Expose only the user-facing Documents/Logs directory through Files. Keep bookmarks, preferences and staging files in private app storage. Export only through a user-initiated share sheet or document picker.
- Persist structured diagnostics from controlled text and numeric metrics. Exclude raw SDK payloads, credentials, vehicle/accessory identifiers, destination details, track names and precise GPS coordinates. Report capabilities and timing through safe fields. The SDK log target retains documented severity and source metadata with allowlisted diagnostic wording. Sanitize RPC info and never persist echoed text or raw SDK payloads. Restricted iOS system logs and crash reports remain outside the in-app log.

## Ford reliability
- Treat driver-distraction status, HMI context, current permissions and template capabilities as independent signals. Keep the conservative DD_ON display hold until Ford-specific permission is verified. Keep the latest fresh route state and honor the four-second Show interval. Voice guidance remains separate from SDL.
- Run image and glyph probes parked and with DD_OFF. Size calibration images from SetDisplayLayoutResponse. Record visibility independently of RPC success. Use the registration-default layout on the physical Ford for normal driving text. Offer a glyph fallback only for characters physically confirmed on the target Ford in the applicable field, profile, and layout. Preserve native Back and exit.

## Code conventions
- 2-space indentation for Swift, JSON, YAML, Markdown code examples where practical.
- Clear English identifiers and code comments; user-facing copy in **Spanish (Mexico)**.
- Small, single-purpose types; explicit errors and state transitions; avoid forced unwraps and silent catches.
- Use structured, privacy-preserving diagnostics with timestamps, transport, connection/registration state and actionable error descriptions. No secrets in logs.
- Prefer built-in frameworks and maintainable code over speculative abstractions. No placeholder SDK calls that cannot compile.

## Milestone 1: SDL connectivity feasibility (completed by owner test)
1. Inspect this repository, local toolchain and the downloaded SDK. Report exact SDK revision/version and relevant build constraints.
2. Research and document official SDL iOS SDK integration, transport options, emulator setup and the Ford iAP/USB requirements, with source links.
3. Produce a minimal buildable iOS app labeled **EcoSync**, showing a connection state and a bounded debug event history.
4. Implement an **emulator/TCP development mode** separately from **real-car iAP/USB mode**. Do not silently fall back from iAP to TCP and claim hardware connectivity.
5. If an SDL core registers the app, display actual negotiated capabilities and application/session state. Only attempt a minimal safe text/menu interaction when that core confirms support.
6. Make the user-visible diagnostic states accurate: idle, looking for accessory, transport connected, registering, registered, disconnected, blocked/error. Distinguish accessory detection from successful SDL registration.
7. Document a safe, parked-vehicle test procedure for iPhone 18 Pro + OEM SYNC 3 2.3.18095, including same-device pairing/USB checks and app running in foreground.
8. If a transport, entitlement, approval or SDK API prevents the real-vehicle test, explain the exact blocker and available compliant paths. Do not fabricate a workaround.

## Validation & delivery
- Provide tests for the state machine and logging/redaction; mock transport events should cover success, disconnect, retry, denial and unavailable accessory.
- Run builds/tests if Xcode and a suitable runtime are available. If not, report them as **not run** and provide exact reproduction commands.
- Maintain README.md with architecture, setup, SDK pin, known limitations and a checklist distinguishing emulator and real-car results.
- Never alter production vehicle modules, never auto-upload logs, and never expose personal/device details in Git.
- In every task summary include: files changed, commands run, passed/failed/not-run checks, evidence obtained, unresolved issues and the next **single** feasibility test.
- Do not commit, push, open PRs, or deploy unless the user explicitly authorizes that action in the task. Work locally on the current checkout by default.

## References
- https://github.com/smartdevicelink/sdl_ios
- https://smartdevicelink.com/en/guides/iOS/getting-started/example-apps/
- https://smartdevicelink.com/en/guides/iOS/getting-started/integration-basics-ios/
- https://smartdevicelink.com/en/guides/iOS/getting-started/sdk-configuration/
- https://developer.apple.com/documentation/externalaccessory/
- https://smartdevicelink.com/members/ford/

When a reference disagrees with observed behavior or current upstream source, document the discrepancy instead of guessing.
