# Design decisions

- **Never discard finalized audio.** Any automatic stop with at least one frame hands the take to the library. Only header-only files are deleted.
- **The engine lifeline is a pipe, not a PID poll.** It covers quit, crash and force quit without a timer, and works the same way as Cancel.
- **Engine output is atomic.** The engine writes to a hidden temporary folder beside the destination and then calls `os.replace`, so a cancel never leaves a partial clip.
- **Local-only.** Recognition requires on-device support, the engine sets offline mode, and the model revision is pinned in `runtime/setup.sh`.
- **Checkout first, then Application Support.** Existing builds record their checkout and keep using its `VoiceData/` and `.runtime/`, so the owner's setup is untouched. Only copies without a checkout use `~/Library/Application Support/VoiceShadows`. An offline recorded checkout still shows "connect the drive"; switching to the per-user library is an explicit button and never moves files.
- **The app never downloads the engine.** It shows the exact `setup.sh --runtime-dir …` command and checks the folder afterward. Downloading 5 GB and installing Python stay a visible, user-run step.
- **One session object for window state.** Menu commands, toolbar and keys share `StudioSession`, so ⌘E, ⌘⌫ and Space act on the selection the user sees.
- **Bare-key playback lives in the window, not the menu.** Space/J/K/L are `onKeyPress` handlers that ignore events while a text view is first responder; a bare-key menu equivalent could swallow typing.
- **Glass only on the floating recording transport.** The record button inside it is `.borderedProminent`, not glass, to avoid glass on glass.

## Cycle 2 UI audit (gap → fix → verified how)

| Area | Gap | Fix | Verified |
| --- | --- | --- | --- |
| Structure | Sidebar voice rows were plain buttons inside a `List(selection:)` of tabs; selection disabled | Sidebar selection covers pages and voices (`StudioSidebar.Item`); context menus mirror actions | Rendered PNG; build |
| Structure | Clips were a `LazyVStack` with no selection or keyboard navigation | Native `List(selection:)` with context menus | Rendered PNG |
| Structure | No inspector for per-item details | Clip details inspector (⌥⌘I) | Rendered PNG |
| Toolbar | Appearance menu and Settings link cluttered the toolbar; no engine state; search fields inside views | Engine status item (leading), Import, contextual Export/Details or Generate; `.searchable` in the toolbar | Rendered PNG (toolbar not captured offscreen); menu dump |
| Windows | Fixed 900×610 minimum | 820×560 minimum, 1160×760 default, unified toolbar, subtitle shows the voice; tab restored from defaults | Build; launch trace |
| Menus | Only Import (⌘I) and pages (⌘1–4) | File: New Recording ⌘N, Import ⌘O, Export ⌘E. Edit: Remove ⌘⌫, Find ⌘F. View: pages ⌘1–4, Clip Details ⌥⌘I. Recording: Record ⌘R, Check Mic ⌥⌘R. Speech: Generate ⌘↩, Cancel ⌘., Play/Pause. Help: Set Up Voice Engine | `LaunchTrace.dumpMenus` in the running app: no duplicate key equivalents |
| Keyboard | No Space/J/K/L | `onKeyPress` handlers, ignored while typing | Build only; needs a person to try |
| Settings | One small form | `TabView`: General, Audio, Voice Engine; grouped forms, footers, `LabeledContent` | Build; Voice Engine pane rendered as the setup sheet |
| Visual | Decorative indigo gradient on the passage, fixed 17/16/28 pt fonts, indigo tint | Text background with separator stroke, text styles (reading passage keeps the user's chosen size), accent color, 8-pt spacing, 12-pt corners | Rendered PNG light and dark |
| Visual | Recording deck on the plain background | Floating transport with `glassEffect` on macOS 26, `.bar` + separator before | Code; offscreen render cannot draw glass |
| States | Engine shown as a tiny sidebar button | `EngineState` (checking/ready/busy/failed/needs setup) with symbol, title, detail and fix | `engineStatesAlwaysPairTextWithTheirSymbol` |
| States | Raw error text, no next step | Banner actions: Try Again, Set Up Engine, Show in Finder, Open Privacy Settings | `generationFailuresSayWhatToDoNext`, export test |
| Progress | Bar plus message only | Percent, elapsed time, Cancel (⌘.) | `generationCaptionShowsPercentAndElapsedTime` |
| Destructive | `Alert` for voice removal | `confirmationDialog` stating what moves to the Trash, for voices and clips | Build |
| Onboarding | No guidance without an engine | One-time Set Up Voice Engine sheet; just-in-time mic and speech permissions with buttons to the exact Privacy panes | Rendered PNG of the sheet |
| Accessibility | Meter and waveform had no values; icons not hidden | Meter label/value, waveform value, hidden decorative symbols, labeled icon buttons, status never by color alone | `levelMeterDescribesItselfForVoiceOver`; VoiceOver pass still needed |
| Motion | Animations ignored Reduce Motion | Drop overlay and Advanced scroll respect it | Code |

## 1.7 · 2026-12-15

Use manual UTF-8 export and a quit reminder. A late render should leave newer text in view. [Review](../docs/1.7-REVIEW.md)

## Unreleased · Warm engine and draft autosave

- Keep the one-shot path behind a setting instead of removing it. It is the low-memory choice and keeps the CLI and model smoke behavior identical.
- Cancel in process and keep the model; fall back to killing the worker after two seconds. Replaying load-time RNG draws keeps seeds reproducible, verified byte for byte.
- Load the model on the first Generate only. Prewarming when Create Speech opened was built and then removed: it held 3.2–4.6 GB on Macs that also run other local models even when nobody pressed Generate.
- Autosave the draft instead of asking at quit. The quit question stays only when the draft could not be written or a later draft from another copy exists.
