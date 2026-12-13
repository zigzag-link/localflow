<p align="center">
  <img src="docs/img/icon.png" width="80" height="80" alt="LocalFlow icon">
</p>

<h1 align="center">LocalFlow</h1>

<p align="center">
  <b>Your Files. Your Devices. No Internet.</b><br>
  Send files between your iPhone and your PC over your own Wi-Fi.
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="https://zigzag-link.github.io/localflow/">Website</a> ·
  <a href="README.ar.md">العربية</a>
</p>

<p align="center">
  <img src="docs/img/en-og.jpg" width="800" alt="LocalFlow on a Windows PC and on an iPhone: a video on its way from the phone to the computer">
</p>

LocalFlow is a free Windows app for moving files, folders and messages between your computer and your phones and other computers on the same Wi-Fi or LAN. Nothing is uploaded anywhere: transfers go straight from device to device.

It works with an iPhone through the browser (no app to install), with other computers running LocalFlow, and with any device running [LocalSend](https://localsend.org) (Android, iOS, macOS, Linux, Windows).

> LocalFlow is an independent project. It implements the published LocalSend protocol so the two apps can talk to each other. It is not affiliated with or endorsed by the LocalSend project.

## Install

### Microsoft Store

Free, for Windows 10 and 11. In the Store it is called **LocalFlow Share**: search for that name, or use the button below.

<a href="https://apps.microsoft.com/detail/9MV8ZTPVMM2L"><img src="https://get.microsoft.com/images/en-us%20dark.svg" width="200" alt="Download from the Microsoft Store"></a>

Microsoft signs the Store copy, so Windows installs it without a SmartScreen warning.

### From GitHub

Download the `LocalFlow-Setup-….exe` file under **Assets** in the [latest release](https://github.com/zigzag-link/localflow/releases/latest) and run it. This copy tells you itself when a new version is out. The installer is not code-signed, so Windows SmartScreen may warn you: click **More info**, then **Run anyway**.

On first run, allow LocalFlow on **private networks** when Windows Firewall asks.

## Connect an iPhone in three steps

1. Put the iPhone and the PC on the same Wi-Fi, then scan the code in LocalFlow with the iPhone camera.
2. Tap **Connect** on the page that opens.
3. Approve the request on the PC.

The iPhone uses its browser, so there is nothing to install on it. Then send files in either direction.

<table>
  <tr>
    <th>1</th>
    <th>2</th>
    <th>3</th>
  </tr>
  <tr>
    <td valign="top"><img src="docs/img/en-code.webp" width="300" alt="LocalFlow on the PC: the QR code and the 6-digit pairing code"></td>
    <td valign="top"><img src="docs/img/en-connect.webp" width="160" alt="The page on the iPhone, with the pairing code and the Connect button"></td>
    <td valign="top"><img src="docs/img/en-approve.webp" width="300" alt="LocalFlow on the PC: the connection request from the iPhone, with Deny and Approve"></td>
  </tr>
</table>

### Other devices

- **Another Windows PC with LocalFlow:** pair the two with a 6-digit code.
- **Android, Mac, Linux, iPhone or Windows with the LocalSend app:** they appear under Nearby devices. No pairing needed.
- **Any device with a browser:** open a share link on it. No app needed.

Your devices must be on the same network. Some guest and public networks stop devices from reaching each other.

## Features

- **iPhone without an app:** scan the QR code on the Home screen with the iPhone Camera, approve the request, and send or receive files from Safari. Files queued on the PC wait for the phone to download them.
- **Computer to computer:** LocalFlow computers find each other on the network and pair with a 6-digit code.
- **Chat:** text, files and images with paired devices.
- **LocalSend compatible (protocol v2.2):**
  - Shows up in LocalSend on other devices and finds them (multicast discovery, network scan, or add by IP).
  - Send and receive files, folders and text messages.
  - Receive PIN, quick save (favorites only or everyone), favorites, SHA-256 checksums.
  - Partial accept: tick which files to receive.
- **Share via link:** create a link and QR code for selected files; any browser on the network can download them. Optional PIN, and you approve each browser.
- **8 languages,** in the app and on the phone page: English, Arabic, Spanish, French, German, Italian, Japanese and Korean.
- Resume for interrupted transfers, transfer history, light and dark themes, network and firewall diagnostics.

## Security model

- LocalFlow devices are paired with a one-time code and get their own token.
- LocalSend devices are not authenticated (that is how the protocol works), so LocalFlow always asks before receiving from them. "Accept automatically from trusted devices" never applies to LocalSend senders; only LocalSend's own quick-save setting skips the prompt.
- Received file names are sanitized so they cannot escape the download folder.
- The only internet access is the update check against this repository's GitHub Releases. Clear the update address in Settings to turn it off.
- Traffic to LocalSend devices uses HTTPS with a self-signed certificate. The iPhone page and share links use plain HTTP inside your local network. Use LocalFlow on networks you trust.
- What LocalFlow stores and shares is described in the [privacy policy](PRIVACY.md).

## For developers

### Build from source

Requires Node.js 20 or newer.

```sh
npm install
npm start          # run the app
npm test           # run the tests
npm run dist       # build the Windows installer into dist/
npm run dist:store # build the Microsoft Store package (.msix) into dist/
```

The app identity in `build.appx` in `package.json` comes from Partner Center (Product management > Product identity) and must match it exactly, and `displayName` must be a name reserved there: plain "LocalFlow" was taken. Microsoft signs the package, so no certificate is needed. Windows only sees the first three numbers of the version: `1.4.5-beta.10` and `1.4.5` are both `1.4.5.0` there. The Store updates this build, so the update settings are hidden in it.

Ports: `53318` (LocalFlow, HTTP) and `53317` (LocalSend, HTTPS + UDP multicast on `224.0.0.167`).

### Project layout

| Path | What it is |
| --- | --- |
| `src/main.js` | Electron main process: window, tray, IPC |
| `src/engine.js` | Core engine: HTTP server, pairing, transfers, chat, settings |
| `src/localsend.js` | LocalSend protocol: discovery, send and receive |
| `src/share.js` | Share via link (browser download page) |
| `src/diagnostics.js` | Network and firewall checks |
| `src/updater.js` | Update checks (GitHub Releases by default) |
| `renderer/` | Desktop UI (`app.js`, translations in `i18n.js`) |
| `phone/` | The page served to the iPhone |
| `site/` | Texts of the web page in 8 languages; `node site/build.js` writes the page to `docs/` |
| `docs/` | The web page as built, with its style and pictures |
| `test/` | Tests (`node test/<name>.test.js`; the window: `npx electron test/window.test.js`) |

## License

[MIT](LICENSE). iPhone is a trademark of Apple Inc.
