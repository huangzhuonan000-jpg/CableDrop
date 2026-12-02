# Contributing to CableDrop

Build with Xcode 26 or later, including the iOS platform. For a personal installation, follow the [English setup guide](README.en.md) or the [中文安装指南](README.md). For development and CI, build without a certificate.

```sh
cd mac
swift build
swift test
cd ..
xcodebuild -project ios/CableDrop.xcodeproj -scheme CableDrop \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

Install ffmpeg and ffprobe (`brew install ffmpeg`) to run the real codec and remux tests. The remaining tests run without them. Tests under `mac/Tests` exercise the same receiver code compiled into the iPhone app. They generate media and synthetic signing data in temporary directories. To try the Mac bundle without signing in, run `scripts/build-mac.command --adhoc`. To run the phone UI, open the Xcode project, choose an iPhone **simulator** and press Run.

Open a pull request describing the user-visible change and how you tested it. Keep English and Simplified Chinese strings and guides in sync. Use demo media for screenshots and remove identifying metadata. Keep signing files, device records and build output on your own Mac.
