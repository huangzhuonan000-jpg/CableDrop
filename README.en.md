# CableDrop

Send videos and photos from your Mac straight into your iPhone’s Photos library — over a USB cable. No Wi-Fi, no cloud. [中文指南](README.md)

[![Download source](https://img.shields.io/badge/Download-Source%20ZIP-0071E3?style=for-the-badge&logo=github)](https://github.com/huangzhuonan000-jpg/CableDrop/archive/refs/heads/main.zip) [![CI](https://github.com/huangzhuonan000-jpg/CableDrop/actions/workflows/ci.yml/badge.svg)](https://github.com/huangzhuonan000-jpg/CableDrop/actions/workflows/ci.yml)

> **Why is there no ready-made installer?** An iPhone app installed outside the App Store must be signed with your own Apple ID. CableDrop ships as source with one-click scripts instead: just double-click, no coding, about 10 minutes.

## Quick start in 3 steps

1. **Prepare:** Install Xcode on your Mac and sign in with your Apple ID (a free account works). Download the source with the button above and unzip it.
2. **Install on iPhone:** Connect and unlock your iPhone, then double-click `setup.command` and `install-iphone.command` in the `scripts` folder. On the phone, trust your developer account in **Settings › General › VPN & Device Management**.
3. **Start sending:** Double-click `build-mac.command`, open **CableDrop.app** in `dist`, and drag a video onto the menu bar icon. It appears in **Photos › Recently Saved** on your iPhone.

Stuck? See the detailed [installation steps](#installation-and-first-transfer) and the [FAQ](#frequently-asked-questions).

## Screenshots

<img src="docs/images/mac-dark-en.png" width="315" alt="Dark Mac panel sending Demo Motion.mp4 to an iPhone, with progress, speed and time remaining"> <img src="docs/images/iphone-en.png" width="200" alt="iPhone simulator waiting for the Mac with two demo files in its recent history">

The menu bar panel is on the left. The iPhone simulator on the right has received both demo files. [Light panel in Chinese](docs/images/mac-light-zh.png) · [Completed receive in Chinese](docs/images/iphone-zh.png)

## Why CableDrop?

A large AirDrop transfer can take a long time or require starting over. Dragging a file into Finder’s File Sharing can give little feedback, and the result lives inside another app. With CableDrop, drag the file on your Mac and open it in Photos on your iPhone.

## Features

- **USB transfer.** An iPhone 16 Pro on a negotiated 10 Gb/s USB 3 link reached about 210 MB/s on one stream, or about 10 seconds for 2 GB. Photos import takes additional time. [Benchmark conditions and comparisons](docs/BENCHMARK.md)
- **Straight into Photos.** CableDrop requests add-only access and never reads your existing photo library.
- **Drag, drop and queue.** Drop one or more files on the menu bar icon. The panel shows progress, current speed, estimated time remaining and recently sent files.
- **Resume and verify.** The phone keeps the bytes it received. It checks the complete file with SHA-256 before importing it. A completion receipt makes retries safe.
- **Lossless remuxing for compatible tracks.** For MKV, WebM and other containers, CableDrop uses ffmpeg to copy compatible streams into MP4 without re-encoding.
- **Use a free Apple ID.** Sign your own build, get an expiry reminder and let the Mac attempt renewal when your phone is plugged in and unlocked.

## How it works

```mermaid
flowchart LR
    A["Mac menu bar or CLI"] --> B["Compute SHA-256"]
    B -->|"usbmuxd · USB cable"| C["Stage and verify on iPhone"]
    C -->|"PhotoKit · add-only"| D["Photos › Recently Saved"]
    C -->|"Byte offset or completion receipt"| A
```

The Mac locates the phone through the system USB service. The two apps exchange a fixed service name and protocol version. The phone reports how many bytes it already has. The Mac sends from that offset and moves the file to Recently Sent after the phone confirms the save. [Protocol details](docs/PROTOCOL.md)

## Requirements

- The Mac app targets macOS 14 or later. **Building from source** also requires a Mac that can run the full Xcode 26 or later, with the iOS platform installed. Choose a version that supports your iPhone’s OS. [Apple’s Xcode compatibility table](https://developer.apple.com/xcode/system-requirements)
- An iPhone running iOS 17 or later, a data-capable USB cable and an Apple ID you can sign into Xcode with. A free Personal Team works.
- ffmpeg and ffprobe are needed only for remuxing. Common MP4, MOV, JPEG and PNG files can be sent immediately.

## Installation and first transfer

1. **Install and open Xcode.** Get Xcode from the Mac App Store. Launch it, finish installing components and include the iOS platform. Open **Xcode › Settings › Accounts (Apple Accounts)** and sign in with your Apple ID. Select your Personal Team and open **Manage Certificates**. If you do not have an **Apple Development** certificate, click the plus button to create one.
2. **Download and unpack the source.** On this project’s GitHub page, click the green **Code › Download ZIP** button. Double-click the ZIP and move the entire extracted folder somewhere you intend to keep, such as Documents. Open the `scripts` folder inside it.
3. **Double-click `setup.command`.** A Terminal window opens and looks for usable local certificates. If it lists several teams, enter a number and press Return. Wait for “Setup complete.” The script writes the team and bundle prefix to your local `Config/Local.xcconfig`.
4. **Connect and unlock the iPhone.** Tap **Trust** if the phone asks whether to trust this computer, then enter the device passcode. Initial pairing can take a moment.
5. **Double-click `install-iphone.command`.** Choose the destination if several iPhones are connected. Keep it unlocked until Terminal reports that installation is complete.
6. **Open CableDrop on the phone.** Tap its Home Screen icon. If iOS reports an untrusted developer, go to **Settings › General › VPN & Device Management**, select your own developer account and follow the trust prompt. If prompted for Developer Mode, enable it under **Settings › Privacy & Security › Developer Mode**, restart, confirm, and open CableDrop again. [Apple’s Developer Mode guide](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)
7. **Double-click `build-mac.command`.** When it finishes, open the `dist` folder inside the source folder and double-click **CableDrop.app**. A phone icon appears in the menu bar. Leave CableDrop open on the iPhone and drop a small image on the icon. Allow add-only Photos access when prompted on the phone. After the save is confirmed, open **Photos › Recently Saved**.

If macOS blocks a downloaded script, verify where you obtained it, then allow that item in **System Settings › Privacy & Security**. If Terminal says the standalone Command Line Tools are selected and cannot find iOS, use **Xcode › Settings › Locations › Command Line Tools** to select the full Xcode installation.

## Everyday use

- **Drop files.** Drop them on the menu bar icon or its open panel. Speed and time remaining appear once data starts moving. After a disconnection, reconnect the same phone and open CableDrop. For a failed file, address the message and click **Retry**.
- **Choose a phone.** With multiple USB iPhones, use the selector in the panel’s device card. When names match, compare the last few characters of the identifiers shown in the menu. CableDrop remembers your choice. Items already assigned to a phone wait for it.
- **Send from other apps or Shortcuts.** In Finder, choose **Open With › CableDrop**. Any app, script or shortcut can also run `open -b <Mac bundle ID> <file>`. Replace the angle-bracket placeholders with actual values and quote paths containing spaces. From the source folder, these two lines look up the built ID. Replace the final argument with your file.

  ```sh
  mac_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' dist/CableDrop.app/Contents/Info.plist)
  open -b "$mac_id" "Demo Motion.mp4"
  ```

- **Use the CLI.** After the Mac build, run `mac/.build/release/cabledrop devices` from the source folder to list wired iPhones. Send a file with `mac/.build/release/cabledrop send "Demo Motion.mp4"`. Add `--device <device ID>` if several phones are attached.
- **Customize IDs or ffmpeg.** You can edit `CABLEDROP_BUNDLE_PREFIX` in `Config/Local.xcconfig`, then rebuild both apps. The source defaults to the placeholder `com.example.cabledrop`. Setup generates `io.github.cabledrop.<lowercase team ID>`. The Mac and phone IDs end in `.mac` and `.ios`. In Mac Settings you can select an ffmpeg executable. Automatic discovery checks PATH, `/opt/homebrew/bin`, `/usr/local/bin` and `~/bin` in that order and locates its companion ffprobe.

## Seven-day renewal

Free Personal Team profiles expire seven days after issue. The phone reports the actual expiry to the Mac. Allow Mac notifications to receive a reminder. In the final 48 hours, with the Mac app running, the selected phone connected and unlocked, and transfers idle, CableDrop asks Xcode to sign and reinstall the same phone app. Keep your Apple ID signed into Xcode and allow Xcode to reach Apple’s signing service. [Apple’s Personal Team documentation](https://developer.apple.com/help/account/basics/about-your-developer-account)

Keep the source folder and its `Config/Local.xcconfig`. After moving the source or copying the Mac app into Applications, use **Settings › iPhone app expiry › Choose source folder** to locate it again. **Renew now** starts a manual attempt. If Apple reuses the current expiry date, the panel says so. You can also rerun the installer on the same phone after expiry. Changing the bundle ID creates a different app and can use another free-account slot.

## Frequently asked questions

| Situation | What to do |
| --- | --- |
| iPhone says “Untrusted Developer” | Open Settings › General › VPN & Device Management, trust your developer account, then open CableDrop. Trusting the computer over USB is a separate prompt. |
| The Developer Mode switch is missing | First connect and pair the phone, then verify that it appears in Xcode’s Devices window. Enable Developer Mode under Settings › Privacy & Security, restart and confirm. |
| The transfer finished but the file is missing | Look in Photos › Recently Saved. On older versions, use Recents or sort the library by recently added. A photo with an old capture date may appear much earlier in a date-sorted library. |
| Transfers seem slow | Check that the phone, cable, Mac port and hub all support USB 3. Check the negotiated speed in the panel. A fast-charging cable may carry only USB 2 data. Try a direct Mac connection. |
| Photos rejects an MKV, WebM or MP4 | If the tools are missing, run `brew install ffmpeg` with Homebrew. If the tracks cannot be copied into MP4, or Photos still rejects the result, transcode the video to H.264 or HEVC before sending. Renaming the extension does not change the codec. |
| Several iPhones are plugged in | Choose a destination in the panel. The installer lists USB iPhones and remembers the last successful installation. For the CLI, use `devices` to find the identifier. |

## Known limitations

Keep the iPhone unlocked and CableDrop in the foreground when possible. iOS may suspend background work. Photos import time depends on the file, codecs and free storage. The phone needs room to stage the complete file. Regular transfers process one file at a time. Parallel streams are a benchmark feature. If a Photos commit is interrupted and its outcome is uncertain, CableDrop pauses duplicate imports of that file. Check Recently Saved first.

## Privacy

Transfers stay local. The Mac connects through the system USB service, and the iPhone listens only on loopback. CableDrop makes no internet connections and has no analytics, tracking or remote logging. It requests add-only Photos access. History and thumbnails come from files sent to the app. The Mac stores its queue, filenames, device selection and expiry dates locally. During installation and renewal, Xcode contacts Apple separately.

## Disclaimer

CableDrop is an independent open-source project for personal use, unaffiliated with Apple. It is distributed as source outside the App Store. Build it with your own developer account and use it on your own devices.

## License

MIT, © 2026 CableDrop contributors. [Full license](LICENSE)
