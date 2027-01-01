# LocalFlow for iPhone: design

Date: 2026-12-31. Status: approved. Implementation plan: `ios/docs/2026-12-31-ios-app.md`.

Evidence marks used below: **[code]** read in this repository at the commit tagged `v1.5.1`; **[doc]** read on an Apple or GitHub page today (URL given); **[report]** seen only as a forum search summary or a third-party page; **[untested]** not confirmed by anything, has a test in the plan.

## 1. Intent

Sending about 1000 photos from an iPhone to the PC should not feel heavy. Today the iPhone uses the web page `phone/phone.html` in Safari. Safari prepares every picked item one after another and gives the page nothing until all are ready (WebKit behaviour; the page cannot change it). A native app receives the list of picked items at once and loads each item itself, so it can upload the first photo while later ones are still being prepared.

### 1.1 What the owner wants, in one picture (2026-12-31)

A phone full of photos. Open LocalFlow, choose all of them, send them to the laptop over Wi-Fi, and then delete them from the phone by hand, because the laptop has them. So **speed and exactness**, and exactness first: whatever the app calls sent is about to be deleted. This overrides older text below where they differ:

1. **The photo library itself, not only the picker.** "All photos", "Not sent yet" and choosing by hand. It needs the library permission, asked at the first use. The picker stays for people who refuse it. Reason besides the use itself: on the owner's phone the picker prepared about 100 of 600 photos in 10 minutes (lab T5).
2. **Nothing of a photo is left behind.** Live Photos go with their video, edited photos with the original as well. "Live Photos are sent as still photos" is no longer acceptable as a default.
3. **What is on the phone goes first; what is only in iCloud goes last** and is counted on its own.
4. **A send continues after the app was closed**, because library identifiers survive, unlike the picker's items. "Choose them again" remains for the picker only.
5. **The end of a send is a statement that can be relied on:** how many of how many are on the computer, and a list of any that are not. The app remembers what was sent, for "Not sent yet". It never deletes anything and never says "safe to delete" while one file is unaccounted for.
6. **PC side:** a checksum per file (PC 1.5.1 checks the exact size only), and the photo's own date on the saved file. These join the PC release of section 9.

Sending to a Mac needs a LocalFlow for Mac, which does not exist.

## 2. Goals and non-goals

Goals, version 1:

1. Native Swift/SwiftUI app, Arabic (right to left) and English, free, on the App Store after a TestFlight period.
2. Finds the PC on the Wi-Fi network by itself, or by scanning the QR code the PC already shows. Pair once.
3. "Send photos" and "Send files" with progress and Stop. After a dropped connection the send continues, and a file that already arrived is not sent a second time.
4. Sending continues with the screen locked as far as iOS allows (section 7.4 says exactly how far).
5. Receiving from the PC: photos and videos go to Photos, other files to a folder visible in the Files app; a list of received files; an audio player inside the app.
6. Share extension: "LocalFlow" in the share sheet of any app.
7. Works against PC version 1.5.1 as published. The phone web page keeps working unchanged.

Non-goals, version 1:

- Chat (version 2). The endpoints exist (`src/engine.js:585-592`, `896-922`); the app does not call them.
- iPad layout, Mac, Apple Watch, widgets, Live Activities of our own.
- The six other languages of the PC app.
- Phone to phone, LocalSend protocol, "Share via link" (`src/share.js`).
- Receiving while the app is closed. The PC has no way to wake the phone without an internet push service, and the project uses none.
- Adding audio to Apple's Music app (iOS does not allow it).
- Resuming a half-finished download from the PC (a failed download starts again).
- Full Photos library access. The app uses the system picker (no permission prompt) and add-only saving.
- The moving part of Live Photos. They go as still photos, and Settings says so.
- An estimate of the time left. Approvals, preparation and the lock screen make it wrong too often.

## 3. Constraints

- No Mac. Builds, tests, signing and uploads run on GitHub Actions macOS runners. Standard runners are free for public repositories [doc: https://docs.github.com/en/billing/concepts/product-billing/github-actions]; at most 5 macOS jobs at once and 6 hours a job [doc: https://docs.github.com/en/actions/reference/limits].
- Real-device testing is done by the owner through TestFlight. The riskiest assumptions go on the device first (plan milestone 1).
- Secrets (App Store Connect API key) are created and entered by the owner only. Claude never sees them.
- Any push, PC release, TestFlight upload or App Store submission needs the owner's explicit OK.
- No paid service beyond the Apple Developer account. No third-party Swift package. Build tools: XcodeGen (project file from text, because nobody can open Xcode) and fastlane only if the fallback signing path is needed (it is preinstalled on the runners).
- Public texts: no speed claims, no "secure" or "encrypted" wording, no comparisons; wherever LocalSend is mentioned, say LocalFlow is not affiliated with it.
- The repository is public: no personal names, emails or private details in any file.
- Uploads to App Store Connect must be built with Xcode 26 and the iOS 26 SDK today [doc: https://developer.apple.com/news/upcoming-requirements/], and with the iOS 27 SDK from April 2027 [doc: https://developer.apple.com/app-store/submitting/]. The app is built with Xcode 27 from the start.

## 4. Approaches considered

| Approach | For | Against | Verdict |
|---|---|---|---|
| Native Swift/SwiftUI | Direct use of the photo picker item by item, background transfers, share extension, Photos saving; no runtime to ship | New codebase; no Mac, so every build is a CI round trip | **Chosen** |
| React Native / Expo | One language with the PC app | The parts that matter here (picker item loading, background URLSession, share extension, local network permission) are native modules anyway; adds a large dependency tree and a second build system to debug blind on CI | Rejected |
| Wrapping the page (WKWebView) | Smallest effort | A file input inside WKWebView runs the same serial preparation as Safari, so the reason for the app is not met; App Review guideline 4.2 rejects repackaged web pages | Rejected |

## 5. Architecture

```
ios/
  project.yml                XcodeGen: targets LocalFlow (app), LocalFlowShare (extension), tests
  LocalFlowCore/             Swift package, no UI. Unit-tested with `swift test` on the macOS runner.
    Sources/LocalFlowCore/
      Wire.swift             JSON types of the PC protocol
      PCClient.swift         one method per endpoint; URLSession injected
      QRLink.swift           parses http://<ip>:<port>/?c=<code>
      SendLedger.swift       persistent record of every file in a send (state machine)
      OfferPlanner.swift     which prepared files go into the next offer
      UploadDecider.swift    what to do after each upload result (resume, retry, done, re-offer)
      AddressFinder.swift    last address, Bonjour result, subnet sweep: order and matching
      DiagnosticLog.swift    local log without names, token or addresses
      Names.swift            file names: unique inside an offer, extension handling
      DemoPC.swift           in-memory stand-in for the PC (App Review demo, UI previews, CI screenshots)
    Tests/LocalFlowCoreTests/
      pc-harness.js          starts the real src/engine.js with plain Node for contract tests
  App/                       SwiftUI app
    Pairing/  Send/  Receive/  Settings/  Lab/ (milestone 1 only, removed before release)
    Platform/                PhotoPickerLoader, BackgroundUploader, Discovery (NWBrowser), Keychain,
                             PhotoSaver, AudioPlayer
    Resources/               Localizable.xcstrings (en, ar), PrivacyInfo.xcprivacy, Assets
  ShareExtension/
.github/workflows/ios-ci.yml         build + tests on every push that touches ios/**
.github/workflows/ios-testflight.yml archive, sign, upload; runs on a push to `ios/testflight`
```

Rules that shape it:

- Everything that can be decided without iOS APIs lives in `LocalFlowCore` and is tested there, including against the real `src/engine.js` (it runs under plain Node with `discovery: false` and needs no `node_modules`; checked today). The same contract tests run against the `v1.5.1` tag and against the working tree, so compatibility with the published PC version is a test, not a promise.
- The app targets are thin: they connect the picker, the URL sessions and the views to the Core.
- One "PC link" protocol with two implementations: the real client and `DemoPC`.
- State that must survive a relaunch (pairing, ledger) is stored in the App Group container so the share extension reads the same data. The token is in the Keychain.

Identifiers (to confirm with the owner): bundle `com.zigzag.localflow`, extension `com.zigzag.localflow.share`, App Group `group.app.localflow.ios`. Minimum iOS 18.0 (covers iPhone XR/XS and later; Apple's last published figure is iOS 26 on 79% of all iPhones, June 2026 [doc: https://developer.apple.com/support/app-store/]).

## 6. Screens

Revised after the interface review of 2026-12-31. English and Arabic; the layout mirrors through SwiftUI's own right-to-left support, using leading/trailing only.

### 6.1 Structure and look

- **Not paired:** the Connect screen is the whole app.
- **Paired:** a system `TabView` with two tabs, **Send** and **Receive**. Settings is a gear button in the navigation bar that opens a sheet. Large titles on both tabs.
- **Tint:** the PC app's burgundy, as an asset colour: `#662032` light, `#dba1af` dark (`phone/phone.html:16-17`). It marks what can be tapped and the progress bar, nothing else. On a filled button in dark mode the fill is `#b04664` with white text, as on the page. No gradients, glows or tinted icon tiles; the web page's gradients are not carried over.
- **Everything else is system:** semantic colours, SF Symbols, text styles, inset grouped `List`, sheets, confirmation dialogs. Lists are rows, not cards.
- **The bright spot** is the sent count during a send: largest text on the screen, tabular digits.
- **Numbers** go through the system formatters, so digits follow the phone's setting and one screen never mixes two digit systems. File names, addresses and the 6-digit code stay left to right, isolated inside Arabic text.

### 6.2 Connect

```
 Connect to your computer
 On your Windows PC, open LocalFlow. Both must be on the same Wi-Fi.

 [ Scan the QR code ]                     filled, primary
 ─ Computers on this Wi-Fi ─────────────
  DESKTOP-ONE                          ›
  [ Find computers ] / Looking… / No computer found + what to check
 ───────────────────────────────────────
 Enter the address
 Get LocalFlow for Windows                share or copy the link: it must be opened on the PC
 Try without a computer
```

- Scanning needs no typing (the code is in the QR). Tapping a computer asks for the 6-digit code shown on the PC, then waits for approval there.
- **Permission at the moment of use.** The first tap on "Find computers", or the first scanned code, shows one line of explanation and then triggers the local network prompt. The camera prompt comes only from "Scan the QR code". Nothing is asked at launch.
- The search shows a result or "No computer found" within 10 seconds, with the QR button still on screen. Never an endless spinner.
- After pairing, one screen shows how to be asked less: on the computer, Settings, "Accept files automatically from trusted devices". "Not now" is as easy to tap as "Done". The app cannot read or change that setting.

### 6.3 Send

Idle:

```
 Send                                 (gear)
 To DESKTOP-ONE
 Last sent: 1,000 files, today 14:20      real, from the ledger; absent before the first send

 [ Send photos ]                          filled, bottom of the screen
 [ Send files ]                           bordered
```

Sending:

```
 To DESKTOP-ONE
 212 of 1,000 sent
 ▓▓▓▓▓▓░░░░░░░░░░░░░░
 Getting the rest ready                   small line; no second counter
 [ Stop ]
 ─ Not sent (2) ───────────── Try again ─
  IMG_0098.MOV   Could not be opened
 ─ Now ─────────────────────────────────
  IMG_0412.HEIC            62%
```

- The buttons at the bottom become "Add photos" and "Add files". Stop sits with the progress, away from them, so a tap meant for one does not hit the other.
- Stop asks nothing, because nothing is lost: the screen then says how many were sent and offers "Send the rest".
- Files that failed come above the running ones and say why.
- The list shows the files now being sent and the failed ones, not a thousand waiting rows.

### 6.4 Receive

```
 Receive                              (gear)
 Files arrive while LocalFlow is open.
  holiday.mov      Saved to Photos
  report.pdf       Files › LocalFlow          tap opens it; swipe or hold: Share
  song.mp3         ▶  tap plays; a player bar stays above the tabs
  big.zip          43%
  clip.mkv         Not saved: iPhone storage is full      Try again
```

Empty: "Nothing yet. On the computer, open Send and choose this iPhone." Not reachable is a different state with its own text, never shown as empty.

### 6.5 Settings (sheet) and share sheet

Settings: name of this iPhone, connected computer, Disconnect (asks once, because pairing again needs the PC), photo format (section 7.3), "Live Photos are sent as still photos", Share diagnostics, privacy policy, version. LocalSend is named nowhere in the app.

Share sheet: "Send 3 files to DESKTOP-ONE", progress, "Sent". Not paired: "Open LocalFlow and connect to your computer first." with a Done button.

### 6.6 Exact wording

Where the phone page already says the same thing, its Arabic is used. Counts use the six Arabic plural forms of the String Catalog.

| State | English | Arabic |
|---|---|---|
| Progress | 212 of 1,000 sent | تم إرسال 212 من 1000 |
| Preparing | Getting the rest ready | جارٍ تجهيز الباقي |
| Slow item | Some files are taking longer. They may be downloading from iCloud. | بعض الملفات تأخذ وقتًا أطول. قد تكون قيد التنزيل من iCloud. |
| Approval | Accept the files on DESKTOP-ONE to continue | اقبل الملفات على الكمبيوتر DESKTOP-ONE للمتابعة |
| Approval expired | No answer from the computer. [Ask again] | لم يردّ الكمبيوتر. [اطلب مرة أخرى] |
| Declined | The computer declined the files. [Ask again] | رفض الكمبيوتر الملفات. [اطلب مرة أخرى] |
| Stopped | Stopped. 212 of 1,000 sent. [Send the rest] | تم الإيقاف. أُرسل 212 من 1000. [أرسل الباقي] |
| Lock works (after the lab) | You can lock your iPhone. Files that are ready keep going; the rest continue when you open LocalFlow. | يمكنك قفل الآيفون. الملفات الجاهزة يستمر إرسالها، والباقي يكمل عند فتح LocalFlow. |
| Lock does not work | Keep LocalFlow open until it finishes. | أبقِ LocalFlow مفتوحًا حتى ينتهي. |
| Reopened after it was closed | 388 photos were not ready when LocalFlow closed. [Choose them again] | 388 صورة لم تكن جاهزة عندما أُغلق LocalFlow. [اخترها مرة أخرى] |
| No computer | No computer found. Check that LocalFlow is open on your PC and both are on the same Wi-Fi. | لم يُعثر على كمبيوتر. تأكد أن LocalFlow مفتوح على الكمبيوتر وأن الجهازين على نفس شبكة Wi-Fi. |
| Permission refused | LocalFlow can't look for your computer. Turn on Local Network for LocalFlow in Settings. [Open Settings] | لا يستطيع LocalFlow البحث عن الكمبيوتر. فعّل «الشبكة المحلية» لتطبيق LocalFlow من الإعدادات. [افتح الإعدادات] |
| No Wi-Fi | Waiting for Wi-Fi | بانتظار شبكة Wi-Fi |
| Demo | Try without a computer | جرّب بدون كمبيوتر |

### 6.7 Access: every screen, before a task is done

- Text styles only. At the largest accessibility size nothing clips; side-by-side buttons stack; progress and Stop stay reachable.
- VoiceOver: every control named; the progress is one element ("212 of 1,000 sent") announced at most every 10 seconds; approval, stopped and finished are announced at once.
- Targets at least 44 pt; contrast 4.5:1 for text in light and dark; no state shown by colour alone; Reduce Motion honoured.
- Haptic only when a send finishes or stops for a reason that needs the person.

## 7. Protocol mapping

The PC server is `src/engine.js`, port 53318 by default, the next free port up to +10 when taken (`:15`, `:232-244`). All references are to `src/engine.js` unless another file is named. The phone page `phone/phone.html` is the reference client.

### 7.1 Finding the PC

| What | PC behaviour | App |
|---|---|---|
| Identity | `GET /api/hello` → `{app:'localflow', id, name, version}`, no auth (`:540-542`) | Used to confirm any candidate address and to read the version |
| Bonjour | Service type `localflow` over TCP, name `LocalFlow-<id>`, TXT `id`, `name`, `v` (`:925-932`) | `NWBrowser` for `_localflow._tcp` with TXT records. Info.plist: `NSBonjourServices`, `NSLocalNetworkUsageDescription`. No multicast entitlement is needed for browsing one named type [doc: https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy] |
| QR | `http://<ip>:<port>/?c=<code>` (`src/main.js:86`) | In-app scanner reads host, port and code. Scanning with the Camera app still opens the web page, as today |
| Manual | The PC shows its address | Address field |

**Can discovery work with 1.5.1 as is? Browsing yes; resolving probably not.** The Bonjour library publishes the SRV target and the A record under the bare Windows host name with no `.local` (`bonjour-service` 1.4.4 `service.js`: `this.host = config.host || os.hostname()`) [code]. Names outside `.local` are not required to be looked up by multicast DNS (RFC 6762 section 3), and another project reports exactly this failure with an Apple client and fixes it by passing a `.local` host [report: https://github.com/FrigadeHQ/yogurt/pull/470]. So against 1.5.1 the app expects to see the PC in the list (name and id from TXT) but may fail to get its address from Bonjour [untested: lab test T2].

Therefore the address is found in this order, and each candidate is confirmed with `/api/hello` and the expected `id`:

1. Last address that worked.
2. Bonjour: connect to the browse result and read the remote address.
3. Sweep, no longer than the 10 seconds of section 6.2 in total, own /24 only, no broadcast: `/api/hello` on port 53318 for every address of the phone's own /24 Wi-Fi subnet (private ranges only), about 30 at a time with a short timeout; if nothing answers, once more on 53319 to 53321 (the PC moves up when 53318 is taken, `:232-244`). Works with any PC version; costs a few seconds.
4. QR or manual address.

PC-side fix for a later PC release (section 9): publish with a `.local` host name so step 2 works and step 3 is rarely needed.

### 7.2 Pairing and auth

| Step | PC | Reference client |
|---|---|---|
| Request | `POST /api/pair/request` body `{code, name}` → `{requestId}`; 403 wrong or expired code; 429 after 5 wrong tries for 60 s (`:616-638`). Code is 6 digits, changes every 5 minutes and after each approval (`:18`, `:278-282`, `:406`) | `phone.html:337-347` |
| Wait | `GET /api/pair/status?id=` → `pending` / `approved` (+ `token`, `deviceId`, PC `name`, PC `id`) / `denied` / `expired` after 2 minutes (`:545-551`, `:633`) | poll every 700 ms, `phone.html:348-355` |
| Auth | Header `x-lf-token` (or `?token=`), compared in constant time; 401 when unknown (`:426-432`, `:553-554`) | The app sends the header only, never the query form |
| Check | `GET /api/me` → `{ok, name, you}` (`:556`) | on launch; 401 means removed on the PC → back to the connect screen |

Pairing always needs the code and an approval click on the PC. "Finds the PC by itself" means no address typing, not no code.
The PC shows the phone as online while it has heard from it in the last 30 s (`:1121`); the app polls `/api/outbox` every 3 s while it is in front, like the page (`phone.html:915`).

### 7.3 Sending (phone → PC)

| Step | PC | Notes for the app |
|---|---|---|
| Offer | `POST /api/offer` `{files:[{name,size}]}` → `{offerId, status}`; up to 5000 files; 507 when the disk is too small (`:640-660`) | **Every file's exact size must be in the offer.** |
| Approval | Status is `accepted` at once only when the PC setting "auto-accept from trusted devices" is on; otherwise `pending` and the PC shows a prompt; `expired` after 2 minutes; `denied` (`:652-655`). `GET /api/offer/status?id=` (`:558-562`) | poll every 700 ms |
| Upload | `POST /api/upload?offer=&name=&offset=&n=` with the raw bytes and a `Content-Length`. The PC accepts it only if the offer has an unfinished file with this name and `size == offset + Content-Length` (`:662-670`). Success: 200 `{saved}` (`:747`) | `n` is the file's row number in the offer |
| Resume | A cut upload keeps its `.part` for 10 minutes (`:20`, `:723-730`). `GET /api/upload/status?offer=&name=` → `{received, canceled}` (`:571-580`); then upload with `offset=received`. Wrong offset → 409 `{received}` (`:671-674`). Upload from 0 again inside the same offer overwrites the part (`:676`, `:695`, `:711`) | |
| Stop | `POST /api/offer/cancel` `{id}` → `{ok, saved:[n,…]}`: the rows that did arrive, as the strings the phone sent in `n` (`:563-570`, `:437-442`, `:699`). It also ends every unfinished upload of the offer and deletes its part | The app marks those rows sent. This reply is the only exact receipt 1.5.1 gives |
| Canceled on the PC | upload answers 400 with `canceled:true`, status answers `canceled:true` (`:670`, `:579`) | the file is not retried |
| Offer lifetime | Deleted 6 hours after creation; all offers are lost when the PC app restarts (`:656`) | upload answers 403 → make a new offer for what is not sent |

**Why the app sends in several offers.** The picker gives a file's size only after the file is loaded, and the PC needs sizes in the offer. So the app cannot offer 1000 files up front and still start early. It offers what is ready: the first offer goes out as soon as the first files are prepared (after at most 2 seconds or 20 files); each later offer contains everything prepared since, and goes out when the previous offer's uploads are about to run dry. One exception keeps the prompts down: when the measured preparation rate says everything will be ready within 8 seconds, the app waits and makes a single offer. Otherwise preparation is still quicker than upload, so 1000 photos become about 3 to 5 offers. This is the same thing the page already does for files picked during a send (`phone.html:491-539`).

**When the PC asks (first offer answered `pending`), the app makes two offers instead of several:** the first files, then everything else once it is prepared. Uploading may pause between them; a prompt nobody sees stops the whole send, which is worse. The lab's preparation rate (T5) can switch this back to groups if preparing 1000 photos takes minutes.

Consequence against 1.5.1: with "auto-accept from trusted devices" off (the default, `:194`), the PC asks once per offer, so a large send asks twice, and a prompt left unanswered for 2 minutes expires. The app shows the PC setting right after pairing (section 6.2). A PC-side change removes the extra prompts (section 9).

**How "no duplicates" really works.** The PC has no content check. What exists:

- Inside one offer, a file that was saved cannot be saved again: its row is done, and a second upload gets 400 (`:668-670`).
- Across offers there is no protection except one case: a new offer's upload from 0 takes over a half-received file of the same name and size from the same phone (`:676-691`). Anything else lands as `name (1).ext` (`:49-70`).

So the app is the one that prevents duplicates:

1. A persistent ledger holds every file of a send with its offer id, row `n` and state. A file is `sent` only on a 200 or on its row being named in a cancel reply (on a newer PC also on `done: true`, section 9). Never by inference.
2. Inside one offer the app never lists two files with the same name; the second gets ` (2)` in its name. The status endpoint looks files up by name alone (`:574`).
3. After an upload whose answer was lost, the app asks `/api/upload/status`. `received > 0` → resume or restart that file. `received == 0` → upload from 0 once more: 200 means saved. A 400 without `canceled` can mean two things that 1.5.1 does not tell apart: the row is already saved, or the PC still holds the row for a dead connection with nothing written yet (`:668`, `:692-698`). The file stays `ambiguous`.
4. Settling: when an offer has no upload running and only ambiguous files left (also on Stop and when the app returns to the foreground), the app cancels that offer. The reply names the rows that are really saved → `sent`; the rest were dropped by the PC and go into a new offer under their own names. This costs one more prompt on a PC that asks.
5. A new offer is made only for files that are not `sent`. If the PC app restarted while a file was ambiguous, the receipt is gone (cancel answers 404): that one file is sent again and can arrive twice as `name (1)`. This is the remaining gap on 1.5.1.

Known PC weakness the app must tolerate: the server has no idle timeout on an upload (`:229`), so when the phone walks out of Wi-Fi range mid-file the PC may keep that row "in use" and answer 400 to the retry. Rules 3 and 4 cover it without guessing: the file stays ambiguous and is settled by the cancel receipt. PC-side fix in section 9.

Uploads run 4 at a time like the page (`phone.html:565`).

**What cannot be continued after a relaunch.** The picker's item providers live only as long as the app process. Prepared files are on disk and continue; items that were still waiting to be prepared are lost to the app when iOS or the user ends it. The picker is therefore created with `PHPickerConfiguration(photoLibrary: .shared())`, which gives each result an `assetIdentifier` without a library permission [untested: lab T5 records it], and the ledger stores it. After a relaunch the app says how many were not ready and opens the picker with exactly those preselected. Items without an identifier are only counted.

**Slow items do not block the rest.** An item that takes more than 15 seconds to load (usually an iCloud download) leaves the 4 preparation places and goes on in a separate lane of at most 4.

**Photo format.** Default: as stored, which is quickest to prepare. Settings offers "Most compatible", the picker's own `.compatible` mode (JPEG and H.264). A help line says that some Windows PCs need an add-on to open HEIC photos and HEVC videos. The default is the owner's decision (section 13).

### 7.4 Locked screen: what iOS really allows

Facts:

- A background `URLSession` keeps transferring after the app is suspended, uploads must come from a file, and the app is relaunched when they finish. Force-quitting from the app switcher cancels them [doc: https://developer.apple.com/documentation/foundation/urlsessionconfiguration/background(withidentifier:)].
- Apple advises against thousands of tasks and delays relaunches more each time until the user opens the app again [doc: https://developer.apple.com/documentation/foundation/downloading-files-in-the-background].
- Developers report background sessions running slowly even in the foreground [report: https://developer.apple.com/forums/thread/732728].
- Nothing from Apple says whether a background session may reach a local-network address while the phone is locked [untested: lab test T3]. A local-network operation started in the background before the permission was answered is denied silently, so the permission is always triggered in the foreground first [doc: TN3179].
- Files uploaded while locked must not use the strictest file protection [report: https://developer.apple.com/forums/thread/24744]; the app writes them with "until first unlock" protection.
- iOS 26 has `BGContinuedProcessingTask` for work the user started, shown by the system with progress; network use is allowed; reports say it is not always dependable [doc: https://developer.apple.com/documentation/backgroundtasks/bgcontinuedprocessingtask] [report: https://developer.apple.com/forums/thread/801126].

Design:

- While the app is in front: an ordinary session, 4 uploads at a time, full control over resume.
- When the app goes to the background: it asks for the short grace period, stops starting new foreground uploads, and hands every prepared and offered file that is not sent to the background session as file uploads from offset 0 (at most 300 tasks at a time; more are added when iOS wakes the app). In-flight foreground uploads get the grace period to finish. Those that do not are cut and queued with `earliestBeginDate` 5 seconds later: until the PC has noticed the cut, the row is still in use and an immediate retry gets a 400 (`:668`, `:695`).
- iOS treats background-session tasks that were created while the app is in the background as discretionary and may put them off. So the hand-over on leaving is the weak form, and queueing ahead while the app is in front is the strong one. The lab compares both (T3a, T3b) before either is built.
- Only prepared files can go while locked. Preparation needs the app running, so the app prepares as far ahead as it can while it is in front, and continues during the grace period.
- New offers cannot be approved while the phone is locked unless auto-accept is on, so only files in already accepted offers go.
- When the user returns, the app reads the results, fixes the ledger with rule 3, and continues in the foreground.
- If lab test T3 fails (no local-network reach from the background session), the fallback is `BGContinuedProcessingTask` on iOS 26 and later, and on older systems an honest message: "Keep LocalFlow open until it finishes."

The app never promises more than "continues with the screen locked when iOS allows it".

### 7.5 Receiving (PC → phone)

| Step | PC | App |
|---|---|---|
| List | `GET /api/outbox` → `{files:[{id,name,size}]}` (`:582-584`). No push; the page polls every 3 s | Poll every 3 s while in front |
| Fetch | `GET /api/download/<id>`; with `?inline=1` or a `Range` header the PC does not count it as delivered (`:775-808`, `:798`) | Download with `?inline=1` to a temp file |
| Confirm | `POST /api/outbox/ack` `{id}` removes it from the PC list and records it as sent (`:593-602`) | Sent only after the file is saved on the phone |
| Thumbnails, ZIP | `?thumb=1` (`:782-791`), `/api/outbox/zip` (`:811-832`) | Not used |

Saving: `.jpg .jpeg .png .gif .webp .heic .heif .mp4 .mov .m4v` go to Photos with add-only permission (`NSPhotoLibraryAddUsageDescription`); if Photos refuses the file or the permission is denied, it goes to Files instead. Everything else goes to `Documents/` of the app, shown in the Files app through `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace`. Audio (`.mp3 .m4a .aac .wav .aif .aiff .flac .caf`) is kept there and plays in the app, also with the screen locked (`audio` background mode, used for audio only).

The received list is the app's own record (name, size, time, where it went). The PC's history (`:329-350`) has no endpoint for the phone and the app does not need one.

### 7.6 Not used in version 1

Chat endpoints and the event stream (`:585-592`, `:896-922`), `src/share.js`, `src/localsend.js`.

## 8. What works against PC 1.5.1 as is

| Feature | 1.5.1 as is | Better with the PC change |
|---|---|---|
| Pair by QR, by manual address | Yes | |
| See the PC in the list | Yes (expected) | |
| Get its address from Bonjour | Probably no; the sweep covers it | Yes |
| Send photos/files, progress, Stop | Yes | |
| Start uploading before all photos are prepared | Yes. With auto-accept on, in several offers and no prompts; otherwise two offers and two prompts | One prompt |
| Resume a cut file | Yes | |
| No duplicates | Yes, by the cancel receipt (7.3 rule 4); it can cost one extra prompt. One gap: the PC app restarts while a file's answer is unknown → that file may arrive twice | `done` flag: no extra prompt; same gap |
| Phone left Wi-Fi mid-file | That file is settled and sent again in a new offer | Recovers inside the same offer |
| Receive, save, audio | Yes | |
| Share extension | Yes | |

## 9. PC-side changes (optional, one later PC release)

None is needed for version 1 of the app. All are additive; the phone page and old apps are unaffected. They would ship in one PC release (GitHub and Microsoft Store), each a stop point for the owner.

1. Bonjour: publish with host `LocalFlow-<id>.local` so Apple devices can resolve the address.
2. `POST /api/offer/add` `{id, files}`: append files to an accepted offer of the same phone, no new prompt; 507 when space is short.
3. `/api/upload/status` also returns `done: true` when that name is already saved in the offer.
4. Upload idle timeout: an upload with no bytes for 30 s is ended and kept as a resumable part.
5. `/api/hello` adds `caps: ['offer-add','status-done']` so the app knows what it may use.
6. Later, not required: a line in the PC window and README that an iPhone app exists.

## 10. Errors and edge cases

| Case | Behaviour |
|---|---|
| Local network permission denied | Detected from the browser/connection state [doc: TN3179]; screen explains and opens Settings |
| PC not found | "Check that both are on the same Wi-Fi and LocalFlow is open on the computer", with QR and manual entry |
| PC address changed | Finder order of 7.1 runs again; pairing token still valid |
| Removed on the PC (401) | Stop sending, keep the unsent list, show the connect screen |
| Offer declined / expired | Files stay in the list as not sent; Retry makes a new offer |
| PC disk full (507) | Message; nothing sent |
| Photo stored only in iCloud | The picker downloads it (needs internet) in the slow lane; a failure marks that item failed, the rest continue |
| Picked item cannot be loaded | Marked failed with the system's reason; Retry loads again |
| Live Photo | Sent as the still image (version 1) |
| Same name twice | 7.3 rule 2; on the PC a taken name becomes `name (1)` as today |
| Names with `/` | The PC makes folders from them (`:44-47`); the app sends plain names except for "Send files" on a folder, which keeps the relative path |
| File of 0 bytes | Sent like any other (`Content-Length: 0`) |
| Phone storage low | Preparation pauses when free space is under 500 MB; prepared copies are deleted as soon as a file is sent |
| App killed by iOS mid-send | Prepared files continue after one tap on "Send the rest"; unprepared ones need "Choose them again" (7.3) |
| Force-quit by the user | iOS cancels background uploads; same as above |
| Stop | Tell the PC first, then cut everything (like `phone.html:552-562`); rows the PC names as saved become sent |
| Wi-Fi lost | "Waiting for Wi-Fi"; background tasks wait; foreground retries with growing pauses up to 8 tries per file like the page (`phone.html:620-636`) |
| More than 5000 files | Split into several offers anyway |
| Download fails or file gone on the PC (404) | Row shows failed; next poll tries again or drops it when the PC no longer lists it |
| Photos save denied | File goes to Files; a note says why |
| Share extension with no pairing / PC not reachable | Message; files are kept in the shared inbox and offered inside the app next time it opens |
| Share extension memory | Never loads a file into memory; copies file to file [doc: limits are "significantly lower" than an app's, https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionCreation.html] |
| Arabic | Mirrored layout; numbers, sizes and file names keep their direction; six plural forms come from the String Catalog |

**Diagnostics.** The app keeps a local log (at most 2 MB, last 7 days) of states, error codes, counts and timings: no file names, no token, no address, no Wi-Fi name. "Share diagnostics" in Settings shows the text first and sends it only through the share sheet, where the person chooses. Without it, network and lock-screen faults on other people's phones cannot be found. Nothing is sent by itself, so the "no data collected" label stays true.

## 11. App Store requirements

- **Plain http on the LAN.** `NSAllowsLocalNetworking = YES`. Apple's page says both that iOS 17 and later no longer allow IP addresses by default and that this key allows them [doc: https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking] → lab test T1. Fallback: private address ranges in `NSExceptionDomains` with `NSExceptionAllowsInsecureHTTPLoads`, which needs a justification for App Review [doc: https://developer.apple.com/documentation/security/preventing-insecure-network-connections]. `NSAllowsArbitraryLoads` is not used.
- **Local network.** Purpose string and Bonjour type in the app's Info.plist only; the extension shares the app's permission [doc: TN3179].
- **Guideline 4.2.3(i)** (apps should work without requiring another app) and **2.1** (reviewers need what the app needs) are the main review risk for an app that needs a Windows program [doc: https://developer.apple.com/app-store/review/guidelines/] [report: https://developer.apple.com/forums/thread/815919]. Answer: a "Try a demo" mode that runs the whole app against a built-in stand-in for the PC, a demo video, and review notes with the Microsoft Store link of the free PC app.
- **2.3.10**: no other mobile platform's name or imagery; "Windows PC" in words is expected to be fine; no logos.
- **2.5.4**: the only background mode is `audio`, used for the audio player.
- **5.1.1**: privacy policy link in App Store Connect and in the app (the repository's `PRIVACY.md` gets an iPhone section); permission strings say plainly why. Label: no data collected.
- **Privacy manifest**: required because the app uses required-reason APIs: UserDefaults `CA92.1` and `1C8F.1`, file timestamps `C617.1`, disk space `E174.1` [doc: https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api].
- **Export compliance**: `ITSAppUsesNonExemptEncryption = NO`.
- **Name**: the PC app is "LocalFlow Share" in the Microsoft Store. Availability on the App Store shows only when the app record is created. An unrelated iPhone app named "LocalFlow Voice Typing" exists [doc: https://apps.apple.com/us/app/localflow-voice-typing/id6850570684], so bare "LocalFlow" may be refused or confusing. First choice "LocalFlow Share"; the owner checks.
- **TestFlight**: internal testers (up to 100 account members) get builds without the external beta review; builds last 90 days [doc: https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview].

## 12. Risks

| # | Risk | Evidence | Answer |
|---|---|---|---|
| 1 | Signing with no Mac fails in CI | Cloud signing through `xcodebuild` with an API key is not documented by Apple; reports say it needs an Admin key | Milestone 0 proves the whole path with an empty app; fallback is fastlane `match` |
| 2 | Background session cannot reach the LAN when locked, or is slow | No Apple statement; mixed reports | Lab T3, T4; fallback in 7.4 |
| 3 | Plain http to an IP blocked by ATS | Ambiguous doc | Lab T1; fallback keys |
| 4 | Bonjour address not resolvable with 1.5.1 | Code + report | Sweep; PC fix later |
| 5 | Picker does not hand over the list before loading, or 1000 loads are slow | Not confirmed in docs today | Lab T5 on the owner's own library |
| 6 | App Review rejects a companion-only app | Guideline text + reports | Demo mode, video, notes |
| 7 | App name taken | Similar name exists | Check at record creation; alternatives ready |
| 8 | A second prompt per send on 1.5.1 goes unseen | Code | At most two; the setting shown after pairing; "Ask again"; PC change 2 |
| 9 | Blind development: every Swift change needs a CI run | No Mac | Logic in a package with fast tests; contract tests against the real server; small pushes to one work branch |
| 10 | iOS 18–25 behaviour differs from iOS 27 simulators used in CI | Runner images ship only current simulators | Owner's device and TestFlight testers; state the tested versions in release notes to self |
| 11 | Runner label for Xcode 27 changes | Label is `xcode-27` today [doc: https://github.com/actions/runner-images] | Workflow reads the label from one variable |

## 13. Open questions for the owner

Decided by the owner on 2026-12-31: 1 yes (PC release before the app launch), 2 as stored with "Most compatible" in Settings, 3 all of section 2 with the share extension last; 5 yes, `ios/dev` only.

Decisions before building:

1. **PC change before the App Store launch?** Section 9 items 1 to 5 as one PC release that is out before the app is. Recommended: with it a large send asks once; without it, twice. It means one GitHub release and one Microsoft Store update.
2. **Default photo format:** as stored (recommended) or "Most compatible".
3. **Scope of 1.0:** all of section 2 (as agreed), or the share extension in 1.1. The outside review advised leaving out the share extension, the audio player and folders; the plan keeps them and puts the share extension last, so it can move without touching the rest.

At the start of the work (Task 0.1):

4. iPhone model and iOS version used for testing.
5. May Claude push freely to one work branch, `ios/dev` (never `master`), so CI can run? Each TestFlight upload still needs its own OK.
6. App name if "LocalFlow Share" is not available.
7. Bundle identifiers of section 5: fine, or tied to something existing?
8. Which download link should the app show to people with no PC app yet?

## 14. What to send (agreed 2026-12-31)

The app counted the whole library each time it opened: a long wait with 33,000 photos. Now nothing is counted until the person chooses on the home page:

- **All photos and videos**: looks through the library, then offers to send what was not sent yet.
- **Albums**: one or more, from a list. A photo in two of them goes once. Shared albums are left out.
- **A number**: the newest ones that were not sent yet; the next time it goes on with the ones after them.
- **By hand**: Apple's picker, which needs no permission.

The first three ask for access when tapped, and send every file of a photo. Approaches considered: counting at opening but faster (still a wait nobody asked for), sending while counting (no total, no size, no warning about space), and choosing first (taken).

After a choice the result is looked up again when the app comes back, because people delete by what it says. What was read of a photo is kept in memory by its change date, so only new and edited photos are read again. "All were sent" always names what was looked at: the library, or the chosen albums.

## 15. One build for the next test (1 January 2027)

The owner wants everything below in one TestFlight build, to test once.

| Part | How | Considered and left |
|---|---|---|
| Any file or folder | The system's file picker. Each choice is remembered as a bookmark in the folder of the send, so that a closed app goes on by itself, as it does with the library. Names and sizes are read first, so the whole choice is one question on the computer. A folder stays a folder there. | Copying everything at once (fills the phone); "choose them again" after a relaunch (the picker cannot tick files) |
| What is free | Files are free without limit. A photo or a video counts wherever it was chosen: by the endings the app saves in Photos. A ZIP is a file. | Counting every file ("1000 photos" would not be true any more) |
| Folders by year and month | A setting, off. `2026/12/IMG_1.jpg`, always the Gregorian calendar and 0-9. All files of a photo go to the same folder. A photo without a date, or chosen by hand without access to the library, goes without a folder. | Moving files on the computer |
| Finding the computer | After two checks without an answer, every address of the phone's own private network (at most 254) is asked `/api/hello` on the port it had and on 53318. Only the paired computer's id is taken, and only then is the key sent. Again after a minute. | Bonjour: 1.5.x gives a name iOS may not resolve, and it asks for another entry in Info.plist |
| Share sheet | The extension only copies into `inbox/` of the App Group. Nothing of it shows to the app before all of it is there, so a cancel leaves nothing behind. The app sends it when it is opened, also when the page of an earlier, complete send is still open, and deletes a copy once it is on the computer or the send was given up. After a disconnect the rest stays for the next pairing. The extension is offered for files, images, videos, audio, PDF, Office documents and archives, also when they come as data; not for links and text. | Sending inside the extension (time and memory limits; two senders at once) |
| Language | A choice in Settings that writes `AppleLanguages`, the same key as the iPhone's own setting for an app. It counts from the next start, and the page says so. The share sheet takes it from a file in the App Group. **A risk:** an engineer of Apple calls this key private and warns of App Review (forum thread 771938). If Apple refuses it, the choice becomes a button that opens the app's page in iOS Settings. | Changing the language of a running app: sheets of the system and some texts would stay behind |
| Update notice | Once a day, and on request, the app asks Apple's public lookup for the newest version of its own bundle id. A newer one is named on Home and in Settings, with a link to the App Store. **PRIVACY.md has to say so before the release.** | A server of our own |

**Receive faults.** Fixed: a file saved just before the app died (the place is written down before the file is moved; in Photos it can only be checked with access to the library, else the file comes twice rather than not at all); a computer that forgot the receipt; connections that end without a `URLError`; names of 252 to 255 bytes that are taken; a folder named like a file. Left: a file changed on the computer to another one of exactly the same size while half of it is here. Only the computer can tell, so it waits for a PC release. So does a folder whose name belongs to a file in the receive folder of the computer: the server answers 500 (`uniquePath`), and the send stops as if the computer were away.
