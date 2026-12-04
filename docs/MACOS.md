# Bot Fleet for macOS

A Dock app and a menu-bar item. Opening the app, or clicking its Dock icon, brings the
Bot Fleet window forward. The menu bar shows how many bots are waiting on Avi's answer and a short
list. It does not message or wake a bot, and it writes nothing to Fleet.

The window is native SwiftUI, one view with no tabs. It reads `GET /api/v1/state` with
`URLSession` every 20 seconds (Needs you and the accounts strip), and the Session Monitor
sessions feed (`GET /api/sessions`) every 15 seconds while the app is in front. There is no web
view, so a Screen Time web filter that blocks `*.workers.dev` in Safari and WebKit does not affect
it. Fleet needs only the dashboard URL and the read key, never the dashboard password.

Two keys, both in the login Keychain, neither in this repo:

- the Fleet read key (`com.autumnavi.BotFleet` / `read-key`), pasted in setup or Settings;
- the sessions dashboard token, read from Session Monitor's existing generic password with service
  **`cc-sessions`** and sent as `x-vercel-protection-bypass`. The app only reads that item.

The Fleet URL and the **sessions dashboard URL** are not secrets; they are saved in preferences.
The sessions dashboard URL is empty until you fill it in under Settings.

## Install a build

GitHub Actions builds it on a `macos-15` runner (ad-hoc signature, the same idea as Session
Monitor). On a pull request the zip is the **BotFleet-macOS** artifact. On a `v*` tag it is
also attached to the GitHub Release.

1. Download `BotFleet.zip` and double-click to unzip.
2. Move `BotFleet.app` to `/Applications` if you want it to stay.
3. The first launch is blocked by Gatekeeper because the signature is ad-hoc. **Right-click
   the app and choose Open**, then Open again in the dialog. After that it launches normally.
4. The dashboard window opens on its own. The Dock shows the Bot Fleet icon. The menu bar
   still has a Fleet item.
5. Until a URL and read key are saved, that window is the setup screen. The URL is already
   filled in with `https://bot-fleet-monitor.autumnlakemarketing.workers.dev`. `http` is
   accepted only for `127.0.0.1` and `localhost`. The app stores the origin only, so a key
   cannot be tucked into the URL.
6. Paste the read key from `read-key` in the secrets folder (see `docs/DEPLOY.md`). Test
   connection, then Save and open. The key is written to the Keychain and is not shown again.
7. If that server is still the v1 worker, the window says so: `/api/v1/state` returned 404.
   The menu bar starts counting after v2 is deployed. Until then there is no blank page.

## On the Mac: Settings for the Sessions section

1. Open Settings (gear, or ⌘,). Under **Sessions**, paste the Session Monitor dashboard URL (the
   same one Session Monitor 3.3 used; https only). Save.
2. Make sure the login Keychain has a generic password with service **`cc-sessions`** holding the
   dashboard bypass token (Session Monitor already created it). When macOS asks whether Bot Fleet
   may read it, choose **Always Allow**.

Until both are there, the Sessions section says so: "Set the sessions dashboard URL in Settings",
or "No Keychain item named cc-sessions". Needs you and the accounts strip work without them.

## What the window shows

Top to bottom, in one scrolling column:

- **Top bar**: Bot Fleet, Live/Offline with "updated <time>" (when Fleet last answered), Refresh
  (⌘R, also reads the sessions feed) and Settings.
- **Needs you**: bots on **both** Grok accounts that are waiting on Avi's answer. A bot counts when
  its last status is `waiting_user`, it is not in Save for later, and Avi has not replied since
  (`lastAviReplyAt` is empty or older than that status). Stuck (error), stale, idle and working bots
  do not count. Each row: the account tag (indigo **Avi's Work**, green **Admin**), the bot name, its
  one-line step (no `[TEST]` prefix), how long it has waited, and **Open chat · Avi's Work** /
  **Open chat · Admin** (`grokbot://app/v1/agent?id=<botId>`; the label names the account because
  the link opens whichever Grok Bot account is signed in). Oldest-waiting first. When nothing
  waits, one grey line says **Nothing needs you**. The rule is computed in the app
  (`macos/App/NeedsYou.swift`, unit-tested), not taken from the server's `attention` list.
  The **✕** on a row dismisses that one `waiting_user` report (kept on this Mac only, keyed by bot id
  and the report's `statusAt`). The bot comes back when it reports `waiting_user` again. Dismissed
  rows leave the menu-bar count, the menu and notifications; "N dismissed · Show again" brings them
  back. Dismissals are pruned once their report is no longer waiting (or after 30 days).
- **Accounts**: unchanged from the Monitor view. Main Claude, Admin Claude, Cursor (Models and
  Other), Codex, Grok · Work and Grok · Admin, each with its usage, a chip and its next reset.
  **Near limit** at 80% or more; **Switch now** at 90% or more, or an exhausted 5-hour window;
  otherwise **OK**. **Use first** sits on Main Claude while it has room, or on Cursor when Main
  Claude needs a switch and Cursor has room; never on Admin Claude or Codex.
  As in Session Monitor 3.3, a green bubble after the name counts the running sessions on that
  account and a violet **🔍 N** counts review-stack reviewers running on it (both from the sessions
  feed; hidden at 0; none on the Grok tiles). Cursor shows **Models** and **Other** as two rows,
  each with its own bar. Until the Admin account pushes Grok usage, **Grok · Admin** is a grey
  "not reported yet" tile with no chip.
- **Sessions**: Session Monitor 3.3 (build 20)'s list. One row per session: status dot, owner bot,
  model · effort · tokens · cost, account chip, the step bar ("step 3/5"), or the review chip
  (**🔍 In review · r2/5**, **Review passed**, **📋 Report ready** with scores), run time, and ✕ to
  dismiss. Click a row to open its card: Right now, the plan (with Next steps), ultracode and
  fan-out lanes, the review stack with each reviewer's score, the PR link and Details. The folds
  **Recent · 7 days** and **Dismissed** (with Restore and an Undo toast) sit underneath.

The menu-bar count, the menu list and notifications use the same Needs you list. Click a bot in
the menu to open its chat. When a bot newly starts waiting on Avi, macOS shows a notification (the
first successful read is a baseline and does not notify). Allow notifications when macOS asks.

When a Fleet read fails, a banner says why (offline, key refused, server error) and the window
keeps the last good data on screen with its time. It tries again every 20 seconds, and right away
after the Mac wakes or when you press Retry or ⌘R. The Sessions section has its own banner (and
backs off up to 5 minutes on errors), and keeps its last good list too.

The window opens at 1440×900. The Window size menu has Wide and short (1920×700) and Tall and
narrow (600×1400); under 900 points wide the accounts become rows and the session rows go compact.
Times are Asia/Hebron.

Save for later is no longer in the app (the Worker route stays, unused by the app). A bot that
was saved stays out of Needs you until its next `waiting_user` report.

Quit from the menu-bar item or the Dock. Clicking the Dock icon again brings the window back.

## Build it yourself

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) on a Mac.

```sh
cd macos
brew install xcodegen
xcodegen generate
xcodebuild -project BotFleet.xcodeproj -scheme BotFleet -configuration Release \
  -derivedDataPath build CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= build
codesign --verify --deep --strict "build/Build/Products/Release/BotFleet.app"
```

The checked-in source is `macos/App` and `macos/project.yml`. The Xcode project is generated
and is not committed. CI does this and uploads `BotFleet.zip` (see
`.github/workflows/macos.yml`).

CI also runs the unit tests (`macos/Tests`: the Needs you rule and the sessions feed) and renders
the window from two **synthetic** fixtures, `macos/ci/sample-state.json` (Fleet) and
`macos/ci/sample-sessions.json` (sessions), uploading the PNGs as the
**BotFleet-macOS-screenshots** artifact. Every picture is stamped SAMPLE DATA. To render one
yourself:

```sh
APP=build/Build/Products/Release/BotFleet.app/Contents/MacOS/BotFleet
"$APP" --snapshot ci/sample-state.json wide.png sessions=ci/sample-sessions.json width=1920 height=700
"$APP" --snapshot ci/sample-state.json narrow.png sessions=ci/sample-sessions.json width=600 height=1400 dark
```

Options: `sessions=<file>`, `width=`, `height=`, `dark`, `state=offline|down|notv2` (Fleet),
`sessions-state=unset|notoken|offline`, `needs=none` (Avi has answered everyone), `open=plan|all|none`
(which session cards start open; default the first running one with a plan), `recent` (open the
Recent · 7 days fold). It reads only the files you pass; no network, no Keychain.
