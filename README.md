# MMacro for macOS

A native Swift / SwiftUI port of [MMacro](https://github.com/ManasAarohi1/MMacro) **1.6.0**, the Sol's RNG macro.
There is no Python in it.

- **Fishing**: auto fishing with smart selling, Flarg shop auto-buy, Auto Fischl Shop, your own AutoHotkey walks.
- **Merchants**: detection and collection, a buy list per merchant with presets, pings per merchant.
- **Items and auras**: Auto SC + BR, auto pop, Biome Selector, Auto Equip Aura, Abyssal Hunter for walks.
- **Quests and crafting**: Auto Quest Board, Auto Daily Quests, Auto Obby Blessing, Memory Match, Chalice, cauldron crafting.
- **Eden**, clips of rare auras, Background mode, profiles, Dashboard and Stats.
- **Discord**: webhooks, pings per biome, a summary every few minutes, and your own Discord bot.

**Not in the Mac version: Multi Macro (alt accounts).** Roblox for macOS refuses a second client
(`LSMultipleInstancesProhibited`), so alts can't run beside your main account. The upstream pages that manage alts,
their RAM and CPU limits and their windows are left out for that reason.

- **Universal**: one app for Apple silicon (arm64) and Intel (x86_64).
- **Runs on macOS 14 Sonoma and later.**
- **Liquid Glass** on macOS 26 Tahoe and later (cards, the sidebar pill, buttons, the notice over Roblox).
  On macOS 14 and 15 the same UI uses frosted materials instead.

## Build (Xcode 27)

1. Open `MMacro.xcodeproj`.
2. Optional: in *Signing & Capabilities*, pick your Team. Without one the app is signed to run locally,
   which works, but macOS may ask for the permissions again after each rebuild.
3. To run it: press **Run** (⌘R).
4. For a universal app you can keep or share: **Product › Archive**, then *Distribute App › Custom › Copy App*.
   Or build the Release configuration. Release builds both arm64 and x86_64 (`ONLY_ACTIVE_ARCH = NO`);
   Debug builds only your Mac's architecture so it builds faster.

The Debug configuration is compiled with `-O` too: the macro reads the screen pixel by pixel, which is too
slow unoptimised.

## Permissions

The first time it runs, MMacro asks for these. Turn them on in *System Settings › Privacy & Security*:

| Permission | Why |
|---|---|
| **Accessibility** | Pressing keys, clicking, focusing and sizing the Roblox window |
| **Screen & System Audio Recording** | Seeing the game (buttons, the fishing bar, Eden, OCR, clips) |
| Input Monitoring (only if macOS asks) | Reading the fn+F1 / fn+F2 hotkeys and your recorder's clip key |

The window shows a card with shortcuts to these settings until both of the first two are on.

## Using it

- **fn+F1** starts and **fn+F2** stops (plain F1/F2 if your keyboard sends function keys).
  ⌘↩ and ⌘. do the same while the MMacro window is in front.
- Play Roblox **in a window**, not fullscreen. MMacro resizes it to 1920×1080 (or 1366×768 on a smaller
  screen), where every button's position is known exactly. In fullscreen, button positions are scaled from
  the nearest known size and clicks may miss.
- Settings, `logs.txt`, `history.jsonl`, `fishing_paths.json`, screenshots and clips are in
  `~/Library/Application Support/MMacro` (Credits › *Open folder*).

## New since 1.4.0

| Feature | Where |
|---|---|
| Auto Fischl Shop: once a day, buys everything except what you tick | Items and Potions |
| Auto Daily Quests: claims, and does the ones it can (may use Lucky and Speed Potions) | Items and Potions |
| Auto Obby Blessing: walks the obby on a timer, in the biomes you pick (1 to 3 minutes a walk) | Items and Potions |
| Abyssal Hunter: equips it for long walks, then puts your aura back | Auto Fishing |
| Pings per biome and per merchant: message, @everyone, chosen people or roles, or off | Discord and Server |
| Run summary every few minutes | Discord and Server |
| Discord bot | Discord and Server |
| Report a Bug | Sidebar |

Also from upstream: the merchant's item is picked by reading its name, a purchase that shows an error is retried with a
smaller amount, the rolled-aura *Equip* / *Delete* buttons are never clicked by accident, a frozen or kicked Roblox is
noticed sooner, and button positions, label looks, the aura list and walk routes are the 1.6.0 ones.

### Discord bot

1. Make an app in the [Discord Developer Portal](https://discord.com/developers/applications) and copy its bot token.
2. Turn on *Discord Bot* in MMacro and paste the token there. It is kept in MMacro's settings on this Mac, never in a
   profile or a bug report.
3. Install the app to your account or server, then send `/help`.

Only the bot's owner can use it, plus the user IDs you add. `/pc` can restart or shut down the Mac after 60 seconds;
the first time, macOS asks to let MMacro control *System Events*.

### Report a Bug

Makes a zip with your words, the version, logs and settings, with links, tokens and IDs taken out, and shows it in Finder.
Nothing is sent: the Windows version posts it to the developer's own server, this one leaves that to you.

## Background mode

Lets you use your Mac while the macro runs. On Windows, MMacro runs Roblox in a second Windows session; macOS
has nothing like that (one Roblox client, and a second Mac user session gets no keyboard or mouse), so the Mac
version works differently:

- MMacro watches **Roblox's window alone** (ScreenCaptureKit), so it sees the game even behind your other
  windows: biomes, the fishing bite, buttons and clips.
- When it has to press or click, it waits for a **pause in your typing** (at most 4 s), brings Roblox forward,
  acts, then gives focus back to the app you were using and puts your pointer back.

Keep Roblox in a window (not full screen) on the same desktop as your apps, and don't minimise it.
Fishing brings Roblox forward most often (every cast and every fish it reels); Idle and Eden very rarely.

## Fishing walk paths

*Auto fishing › Walk paths* imports `.ahk` scripts (plain AutoHotkey `Send {w Down}` / `Sleep` lines, or a
FishSol script) as the walk to the fishing spot and the walk to Flarg's shop. Mark the sell point with
`; SELL`, split routes with `; PATH name`, `; SHOP` and `; FISH` lines, as on Windows. Mouse and camera lines are not
replayed. *Use built-in* goes back to MMacro's own walks.

## What changed from the Windows version

Everything is Swift. The data files became Swift sources (`Data/GUIPointsData.swift`,
`Data/LabelsData.swift`, `Data/AurasData.swift`). The pictures (`eden.png`, `contract.png`, the credits
avatars) live in the asset catalog, and `icon.ico` became the app icon.

| Windows (Python) | macOS (Swift) |
|---|---|
| `SendInput` keys and mouse, `pynput`, `mousekey` | Quartz events (`CGEvent`) |
| GDI `BitBlt` screen grabs | ScreenCaptureKit stream, one pixel per point |
| RapidOCR | Apple Vision text recognition |
| OpenCV `matchTemplate` (Eden, contract, labels) | Normalised cross-correlation on Accelerate's FFT |
| OpenCV video writer (`.avi`, `.mp4`) | AVFoundation H.264 `.mp4` |
| Tk window | SwiftUI |
| `%LOCALAPPDATA%\Roblox\logs` | `~/Library/Logs/Roblox` |
| `%LOCALAPPDATA%\Roblox\rbx-storage.db` | Looked for in `~/Library/Roblox` and the other Roblox folders in `~/Library` |
| Win32 window and focus calls, registry | `CGWindowList`, Accessibility (`AXUIElement`), `NSWorkspace` |
| Keep-awake `SetThreadExecutionState` | IOKit power assertion |
| Self-updater | Checks GitHub and notes a newer upstream version on the Credits tab |
| "Roblox runs as administrator" check | Not needed on a Mac |

Behaviour that's different by design:

- If a key can't be sent because Roblox isn't in front, it's skipped and logged. The Windows version
  stopped and restarted the whole run.
- The recorder clip key uses Mac modifiers: `Cmd`, `Ctrl`, `Shift`, `Option` (e.g. `Cmd+Shift+R`).
- Closing the window stops a running macro, then quits.
- Fixed labels (Equip/Unequip, "Cannot Fish") are still matched by their look first, with OCR as the
  fallback. The Biome Selector's text is always read with Vision OCR, which the Windows version used
  whenever its look-based read was unsure.

## Files

- `App/` – the app, the run loop (`Macro.swift`), settings (`Prefs.swift`), long walks
  (`MacroTrips.swift`), Discord webhooks, the Discord bot, bug reports
- `Core/` – the Roblox window, input, screen capture, Background mode, the client log, button geometry, OCR and
  matching
- `Features/` – fishing and its imported walk paths, Fischl's shop, Daily Quests, Eden, merchant, merchant cache, equip, potions, Biome
  Selector, crafting, Memory Match, Quest Board, Grail, stats, clipper, labels
- `UI/` – SwiftUI window and sidebar, the pages, Stats, Calibrator, notices, Liquid Glass styling
- `Data/` – button positions, label masks, walk routes and the built-in aura list

## License

GPL-3.0, same as the original MMacro by Manas.
