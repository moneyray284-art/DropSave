# DropSave

Sideloadable iOS **SwiftUI** media downloader + **iOS Share Sheet** extension, powered by your own self-hosted `yt-dlp` + `ffmpeg` backend.

## Features

- **Share Sheet & Paste:** Send links directly from TikTok, Instagram, X, Reddit, etc. via `dropsave://download?url=...`
- **Preview & Quality Picker:** Fetches title, thumbnail, duration, and lets you choose **Best MP4**, **720p MP4**, or **Audio (M4A)**
- **Live Download Progress & Offline Library:** Built-in `AVPlayer` playback, **Save to Photos**, and Share/Files export
- **Bring Your Own Server:** Server URL and API key are configurable right inside Settings

## Building the `.ipa` (Windows-friendly)

1. Push this repo to GitHub.
2. **Actions → Build DropSave IPA** runs `xcodegen` + `xcodebuild` on `macos-latest` and outputs `DropSave.ipa`.
3. Download `DropSave.ipa` from the workflow artifacts and sideload it with **SideStore**, **AltStore**, **Feather**, **TrollStore**, or **LiveContainer**.
4. Open **DropSave → Settings**, enter your server URL (e.g. `https://dl.aiorayisguilty.me`) and `DROPSAVE_API_KEY`, then tap **Test Server Connection**.
